// Compiled inside the pinned helper's vfs package. Report only counts and
// capacity, never file paths, tokens or raw provider errors. No control port.
package vfs

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"hash/crc32"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/rclone/rclone/backend/drive"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/cache"
	"github.com/rclone/rclone/fs/fshttp"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/fs/list"
	"github.com/rclone/rclone/vfs/vfscache/writeback"
	"golang.org/x/text/unicode/norm"
)

// Finder can supply a decomposed name for a composed provider entry. Keep
// the provider spelling for the write and the cache key. Looking up a fresh
// listing here could mistake a peer's later edit for the baseline we saw.
func (d *Dir) floppyReplacement(leaf string, normalize bool) (string, *File, error) {
	d.mu.RLock()
	defer d.mu.RUnlock()
	node := d.items[leaf]
	if normalize {
		want := norm.NFC.String(leaf)
		for key, candidate := range d.items {
			if key == leaf || norm.NFC.String(key) != want {
				continue
			}
			if node != nil {
				return "", nil, errors.New("multiple destinations have equivalent Unicode names")
			}
			leaf, node = key, candidate
		}
	}
	if node == nil {
		return leaf, nil, nil
	}
	target, ok := node.(*File)
	if !ok {
		return "", nil, errors.New("cannot replace a folder with a file")
	}
	return leaf, target, nil
}

// macOS can satisfy reads entirely from its NFS cache when size and mtime
// haven't changed. Drive timestamps have millisecond precision. Use the
// remaining fraction in Finder's attributes to distinguish revisions, even
// after a directory has been evicted. Never change the provider's timestamp
// or the full fingerprint that validates data in the local cache.
func floppyModTime(ctx context.Context, o fs.Object) time.Time {
	t := o.ModTime(ctx)
	w, ok := o.(fs.ObjectUnWrapper)
	if !ok || t.IsZero() || t.Nanosecond()%int(time.Millisecond) != 0 {
		return t
	}
	unwrapped := w.UnWrap()
	// A DAV replacement may preserve both size and Last-Modified. Use its
	// listed revision to invalidate macOS attributes without another GET.
	if tagged, ok := unwrapped.(interface{ FloppyETag() string }); ok && tagged.FloppyETag() != "" {
		return t.Add(time.Duration(crc32.ChecksumIEEE([]byte(tagged.FloppyETag()))) % time.Millisecond)
	}
	source, ok := unwrapped.(*drive.Object)
	if !ok {
		return t
	}
	sum, err := source.Hash(ctx, hash.MD5) // already in the file listing
	if err != nil || len(sum) < 8 {
		return t
	}
	tag, err := strconv.ParseUint(sum[:8], 16, 32)
	if err != nil {
		return t
	}
	return t.Add(time.Duration(tag) % time.Millisecond)
}

var errFloppyCached = errors.New("directory already refreshed")

type floppyListing struct {
	ready   chan struct{}
	cancel  context.CancelFunc
	entries fs.DirEntries
	err     error
	done    time.Time
	denied  bool
	revoked bool // guarded by d.mu
}

// Every caller enters and leaves with d.mu held. Never hold it over provider
// I/O: refreshing the parent, walking the tree or saving a sibling would then
// wait behind a network retry. One request survives Finder timing out so a
// large paginated folder can finish without restarting at page one.
func (d *Dir) floppyList() (fs.DirEntries, error) {
	ctx := d.vfs.ctx
	wait := 3 * time.Second
	if d.floppyListed {
		wait = 75 * time.Millisecond
	}
	deadline := time.Now().Add(wait)
	for {
		req := d.floppyRequest
		if req == nil {
			// The upstream timer starts at directory discovery, before the
			// first read. Don't evict an in-flight multi-page response.
			d.cleanupTimer.Reset(5 * time.Minute)
			request, cancel := context.WithTimeout(ctx, 2*time.Minute)
			req = &floppyListing{ready: make(chan struct{}), cancel: cancel}
			d.floppyRequest = req
			remote, folder := d.f, d.path
			d.floppyState(false, true)
			request, denied := fshttp.FloppyListing(request)
			go func() {
				defer cancel()
				req.entries, req.err = list.DirSorted(request, remote, false, folder)
				req.denied = req.err != nil && (denied.Load() || errors.Is(req.err, os.ErrPermission) || errors.Is(req.err, fshttp.ErrFloppySignIn))
				req.done = time.Now()
				close(req.ready)
				d.mu.Lock()
				if d.floppyRequest == req {
					d.floppyState(d.floppyListed, false)
					if req.denied {
						d.floppyRevoke(req)
					}
				}
				d.mu.Unlock()
			}()
		}
		d.mu.Unlock()
		select {
		case <-req.ready:
		case <-ctx.Done():
		case <-time.After(time.Until(deadline)):
		}
		d.mu.Lock()
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if d.floppyRequest != req {
			// Another reader installed the result, or a mutation invalidated it.
			if _, stale := d._age(time.Now()); !stale {
				return nil, errFloppyCached
			}
			if time.Now().After(deadline) {
				return nil, context.DeadlineExceeded
			}
			continue
		}
		select {
		case <-req.ready:
			d.floppyCancelList()
			if req.err == nil && time.Since(req.done) > max(time.Duration(d.vfs.Opt.DirCacheTime), 2*time.Second) {
				continue
			}
			if req.denied {
				d.floppyRevoke(req)
				return nil, os.ErrPermission
			}
			if req.err == nil {
				deniedFolders.Delete(d.path)
			}
			return req.entries, req.err
		default:
			return nil, context.DeadlineExceeded
		}
	}
}

// Caller holds d.mu. A late refusal must evict names even after the
// original caller already received a stale listing. Keep local virtual
// saves recoverable. Invalidate outstanding NFS continuation pages.
func (d *Dir) floppyRevoke(req *floppyListing) {
	if req.revoked {
		return
	}
	req.revoked = true
	if id := fshttp.FloppyAccount(d.path); id != "" {
		deniedFolders.Store(d.path, id)
	}
	fshttp.FloppyEpoch.Add(1)
	d.read = time.Time{}
	d.floppyListed = false
	d.floppyChecked = time.Time{}
	d.floppyState(false, false)
	for name, node := range d.items {
		if _, virtual := d.virtual[name]; virtual {
			continue
		}
		if child, ok := node.(*Dir); ok {
			child.walk(func(sub *Dir) {
				sub.floppyCancelList()
				sub.floppyState(false, false)
				sub.read = time.Time{}
				sub.floppyListed = false
				for key := range sub.items {
					if _, virtual := sub.virtual[key]; !virtual {
						delete(sub.items, key)
					}
				}
			})
		}
		delete(d.items, name)
	}
}

// Called under d.mu on eviction, change notification, refresh and mutation.
func (d *Dir) floppyCancelList() {
	if req := d.floppyRequest; req != nil {
		req.cancel()
		d.floppyRequest = nil
		// A sibling edit can cancel the transport without refreshing the
		// listing. Keep its last confirmed age until a successful refresh.
		if old, ok := folderStates.Load(d); ok {
			state := old.(finderListingState)
			if state.stale != 0 && d.floppyListed {
				state.fetching = false
				folderStates.Store(d, state)
			} else {
				folderStates.Delete(d)
			}
		}
	}
}

func (d *Dir) floppyOffline(err error) bool {
	var request *url.Error
	if !d.floppyListed || d.vfs.ctx.Err() != nil || errors.Is(err, context.Canceled) {
		return false
	}
	if !errors.As(err, &request) && !errors.Is(err, context.DeadlineExceeded) {
		// Once access was denied a later transport error must not expose
		// the old listing. Only a new successful read restores the fallback.
		d.floppyListed = false
		d.floppyState(false, false)
		return false
	}
	d.floppyState(true, d.floppyRequest != nil)
	retry := 2 * time.Second
	if d.floppyRequest != nil {
		retry = 250 * time.Millisecond
	}
	d.read = time.Now().Add(retry - time.Duration(d.vfs.Opt.DirCacheTime))
	d.cleanupTimer.Reset(5 * time.Minute)
	return true
}

type floppySpace struct {
	Checked int64  `json:"checked,omitempty"`
	Stale   bool   `json:"stale,omitempty"`
	Free    *int64 `json:"free,omitempty"`
	Total   *int64 `json:"total,omitempty"`
}

type floppyReport struct {
	Listing   int                    `json:"listing,omitempty"`
	Denied    map[string]bool        `json:"denied,omitempty"`
	Stale     map[string]int64       `json:"stale,omitempty"`
	Ranges    map[string]bool        `json:"ranges,omitempty"`
	Issues    map[string]int         `json:"issues,omitempty"`
	Preload   *floppyPreloadStats    `json:"preload,omitempty"`
	Pending   int                    `json:"pending"`
	Uploading int                    `json:"uploading"`
	Retrying  int                    `json:"retrying"`
	Space     map[string]floppySpace `json:"space"`
}

// Reuse combine's pinned backends. Starting a separate process for every
// quota check could race the mount when a provider rotates its refresh token.
func (vfs *VFS) floppySpace(remote string) floppySpace {
	checked := time.Now().UnixMilli()
	ctx, cancel := context.WithTimeout(vfs.ctx, 20*time.Second)
	defer cancel()
	f, err := cache.Get(ctx, remote+":")
	if err != nil {
		return floppySpace{Stale: true}
	}
	if f.Features().About == nil {
		return floppySpace{}
	}
	usage, err := f.Features().About(ctx)
	if err != nil || usage == nil {
		return floppySpace{Stale: true}
	}
	return floppySpace{Free: usage.Free, Total: usage.Total, Checked: checked}
}

// A quota timeout is not an unmount. Preserve the last known figures for
// that account and label them stale until a fresh request succeeds.
func (s floppySpace) updated(next floppySpace) floppySpace {
	if next.Stale {
		s.Stale = true
		return s
	}
	return next
}

func publishFloppyReport(dir string, data []byte) error {
	f, err := os.CreateTemp(dir, ".live-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(f.Name(), filepath.Join(dir, "Live.json"))
}

// Keep the previous complete total if one backend is temporarily unavailable.
// Never advertise a partial sum while the other accounts are still loading.
func (vfs *VFS) floppyQuota(remotes []string, space map[string]floppySpace) {
	var total, free int64
	for _, remote := range remotes {
		s := space[remote]
		if s.Stale || s.Free == nil || s.Total == nil || *s.Free < 0 || *s.Total < *s.Free ||
			*s.Total > math.MaxInt64-total {
			return
		}
		total += *s.Total
		free += *s.Free
	}
	if total > 0 {
		vfs.usageMu.Lock()
		vfs.usage = &fs.Usage{Total: &total, Free: &free}
		vfs.usageMu.Unlock()
	}
}

func (vfs *VFS) floppyStatus(dir string) {
	// A simultaneous Finder open joins the same listing.
	if folder := os.Getenv("FLOPPY_FIRST_FOLDER"); folder != "" {
		go vfs.floppyWarm(folder)
	}
	ticker := time.NewTicker(125 * time.Millisecond)
	defer ticker.Stop()
	type result struct {
		remote string
		space  floppySpace
	}
	remotes := strings.Fields(os.Getenv("FLOPPY_REMOTES"))
	results := make(chan result, len(remotes))
	space := make(map[string]floppySpace)
	fetching := make(map[string]bool)
	retrySpace := make(map[string]time.Time)
	var resumed bool
	var previous []byte
	var published, nextSpace time.Time
	var hadSaves bool
	var nextRegular time.Time
	var wasListing bool

	for {
		if os.Remove(filepath.Join(dir, "CancelListing")) == nil {
			vfs.root.walk(func(d *Dir) {
				if req := d.floppyRequest; req != nil {
					req.cancel()
				}
			})
		}
		// Avoid inspecting the queue on every progress tick.
		if time.Now().Before(nextRegular) && len(results) == 0 && !resumed {
			var fast floppyReport
			fast.browsing()
			if fast.Listing == 0 && !wasListing {
				select {
				case <-vfs.ctx.Done():
					return
				case <-ticker.C:
					continue
				}
			}
		}
		nextRegular = time.Now().Add(time.Second)
		// Only the cache owner may release a download. A crash before
		// acknowledgement leaves the client to re-inventory local blocks.
		if vfs.cache != nil {
			vfs.cache.FloppyRelease(filepath.Join(dir, "ReleaseDownloads"))
		}
		refresh := os.Remove(filepath.Join(dir, "Refresh")) == nil
		var retry string
		if refresh {
			request := filepath.Join(dir, "RetryAccount")
			if data, err := os.ReadFile(request); err == nil {
				retry = string(data)
				_ = os.Remove(request)
			}
		}
		issues, released := fshttp.FloppyHolds(retry)
		recheck := refresh || resumed || released
		resumed = false
		if recheck {
			fshttp.FloppyEpoch.Add(1)
			// Invalidate listings in place. Keep open handles and pending
			// virtual files, and never recursively fetch the remote tree.
			vfs.root.walk(func(d *Dir) {
				d.floppyCancelList()
				d.read = time.Time{}
			})
		}
		report := floppyReport{Issues: issues, Space: space, Preload: vfs.floppyPreload.stats()}
		report.browsing()
		wasListing = report.Listing > 0
		report.Ranges = fshttp.FloppyRangeFailures(refresh)
		queue := vfs.cache.Queue()["queue"].([]writeback.QueueInfo)
		for _, item := range queue {
			if item.Name == ".DS_Store" || item.Name == "._.DS_Store" {
				continue
			}
			report.Pending++
			if item.Uploading {
				report.Uploading++
			} else if item.Tries > 0 {
				report.Retrying++
				if recheck {
					// Only advance failed uploads. Never start an open save early.
					_ = vfs.cache.QueueSetExpiry(item.ID, time.Now(), 0)
				}
			}
		}
		if hadSaves && report.Pending == 0 && time.Until(nextSpace) > 15*time.Second {
			nextSpace = time.Now().Add(15 * time.Second)
		}
		hadSaves = report.Pending != 0
		now := time.Now()
		all := refresh || now.After(nextSpace)
		if all {
			nextSpace = now.Add(5 * time.Minute)
		}
		for _, remote := range remotes {
			due, retry := retrySpace[remote]
			if fetching[remote] || (!all && (!retry || now.Before(due))) {
				continue
			}
			fetching[remote] = true
			delete(retrySpace, remote)
			go func() { results <- result{remote, vfs.floppySpace(remote)} }()
		}
		data, err := json.Marshal(report)
		if err == nil && (refresh || !bytes.Equal(data, previous) || time.Since(published) > 15*time.Second) {
			if publishFloppyReport(dir, data) == nil {
				previous, published = data, time.Now()
			}
		}
		select {
		case <-vfs.ctx.Done():
			return
		case update := <-results:
			nextRegular = time.Time{}
			prior := space[update.remote]
			if update.space.Stale {
				retrySpace[update.remote] = time.Now().Add(time.Minute)
			} else if prior.Stale {
				// Provider recovered without a Wi-Fi change. Retry failed saves
				// once without triggering another round of quota lookups.
				resumed = true
			}
			space[update.remote] = prior.updated(update.space)
			vfs.floppyQuota(remotes, space)
			delete(fetching, update.remote)
		case <-ticker.C:
		}
	}
}

// Scope each prior listing to the provider's folder ID where available.
// A replacement with the same name must not inherit the original children.
func floppyChangedDirectory(dir *Dir, next fs.Directory) bool {
	dir.mu.RLock()
	defer dir.mu.RUnlock()
	return dir.entry != nil && dir.entry.ID() != next.ID()
}

type finderListingState struct {
	account  string
	stale    int64
	fetching bool
}

var folderStates sync.Map
var deniedFolders sync.Map

func (d *Dir) floppyState(stale, fetching bool) {
	if !stale && !fetching {
		folderStates.Delete(d)
		return
	}
	id := fshttp.FloppyAccount(d.path)
	if id == "" {
		return
	}
	state := finderListingState{account: id, fetching: fetching}
	if stale && !d.floppyChecked.IsZero() {
		state.stale = d.floppyChecked.UnixMilli()
	}
	folderStates.Store(d, state)
}

func (r *floppyReport) browsing() {
	r.Stale = map[string]int64{}
	r.Denied = map[string]bool{}
	folderStates.Range(func(_, v any) bool {
		state := v.(finderListingState)
		if state.fetching {
			r.Listing++
		}
		if state.stale > 0 && (r.Stale[state.account] == 0 || r.Stale[state.account] > state.stale) {
			r.Stale[state.account] = state.stale
		}
		return true
	})
	deniedFolders.Range(func(k, v any) bool {
		r.Denied[v.(string)] = true
		return true
	})
}

func floppyDAVUpload(o fs.Object) bool {
	wrapped, ok := o.(fs.ObjectUnWrapper)
	if !ok || os.Getenv("FLOPPY_STATUS_DIR") == "" {
		return false
	}
	dav, ok := wrapped.UnWrap().(interface{ FloppyETag() string })
	return ok && dav.FloppyETag() != ""
}
