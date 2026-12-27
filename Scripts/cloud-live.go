// Compiled inside the pinned helper's vfs package. Report only counts and
// capacity, never file paths, tokens or raw provider errors. No control port.
package vfs

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"math"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/rclone/rclone/backend/drive"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/cache"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/fs/list"
	"github.com/rclone/rclone/vfs/vfscache/writeback"
)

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
	source, ok := w.UnWrap().(*drive.Object)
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
			go func() {
				defer cancel()
				req.entries, req.err = list.DirSorted(request, remote, false, folder)
				req.done = time.Now()
				close(req.ready)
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
			return req.entries, req.err
		default:
			return nil, context.DeadlineExceeded
		}
	}
}

// Called under d.mu on eviction, change notification, refresh and mutation.
func (d *Dir) floppyCancelList() {
	if req := d.floppyRequest; req != nil {
		req.cancel()
		d.floppyRequest = nil
	}
}

func (d *Dir) floppyOffline(err error) bool {
	var request *url.Error
	if !d.floppyListed || d.vfs.ctx.Err() != nil {
		return false
	}
	if !errors.As(err, &request) && !errors.Is(err, context.DeadlineExceeded) {
		// Once access was denied a later transport error must not expose
		// the old listing. Only a new successful read restores the fallback.
		d.floppyListed = false
		return false
	}
	retry := 2 * time.Second
	if d.floppyRequest != nil {
		retry = 250 * time.Millisecond
	}
	d.read = time.Now().Add(retry - time.Duration(d.vfs.Opt.DirCacheTime))
	d.cleanupTimer.Reset(5 * time.Minute)
	return true
}

type floppySpace struct {
	Stale bool   `json:"stale,omitempty"`
	Free  *int64 `json:"free,omitempty"`
	Total *int64 `json:"total,omitempty"`
}

type floppyReport struct {
	Preload   *floppyPreloadStats    `json:"preload,omitempty"`
	Pending   int                    `json:"pending"`
	Uploading int                    `json:"uploading"`
	Retrying  int                    `json:"retrying"`
	Space     map[string]floppySpace `json:"space"`
}

// Reuse combine's pinned backends. Starting a separate process for every
// quota check could race the mount when a provider rotates its refresh token.
func (vfs *VFS) floppySpace(remote string) floppySpace {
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
	return floppySpace{Free: usage.Free, Total: usage.Total}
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
	ticker := time.NewTicker(time.Second)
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

	for {
		refresh := os.Remove(filepath.Join(dir, "Refresh")) == nil
		recheck := refresh || resumed
		resumed = false
		if recheck {
			// Invalidate listings in place. Keep open handles and pending
			// virtual files, and never recursively fetch the remote tree.
			vfs.root.walk(func(d *Dir) {
				d.floppyCancelList()
				d.read = time.Time{}
			})
		}
		report := floppyReport{Space: space, Preload: vfs.floppyPreload.stats()}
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
