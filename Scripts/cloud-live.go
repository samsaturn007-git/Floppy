// Compiled inside the pinned helper's vfs package. Report only counts and
// capacity, never file paths, tokens or raw provider errors. No control port.
package vfs

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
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

type floppyListing struct {
	entries fs.DirEntries
	err     error
	done    time.Time
}

// A network retry or a shared OAuth renewal can outlast Finder's NFS
// deadline. Bound the wait only for a folder we have successfully listed.
// Keep one request per directory so a large listing can still finish. Only
// the caller, under d.mu, may apply its result to the directory.
func (d *Dir) floppyList() (fs.DirEntries, error) {
	ctx, remote, folder := d.vfs.ctx, d.f, d.path
	if !d.floppyListed {
		return list.DirSorted(ctx, remote, false, folder)
	}
	if d.read.IsZero() {
		d.floppyCancelList()
	}
	if d.floppyResult == nil {
		ch := make(chan floppyListing, 1)
		d.floppyResult = ch
		request, cancel := context.WithCancel(ctx)
		d.floppyCancel = cancel
		go func() {
			defer cancel()
			entries, err := list.DirSorted(request, remote, false, folder)
			ch <- floppyListing{entries, err, time.Now()}
		}()
	}
	select {
	case result := <-d.floppyResult:
		d.floppyCancelList()
		if result.err == nil && time.Since(result.done) > max(time.Duration(d.vfs.Opt.DirCacheTime), 2*time.Second) {
			return d.floppyList()
		}
		return result.entries, result.err
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-time.After(2 * time.Second):
		return nil, context.DeadlineExceeded
	}
}

// A refresh from before a rename, local mutation or eviction cannot be
// applied to the new directory state. Called with d.mu held.
func (d *Dir) floppyCancelList() {
	if d.floppyCancel != nil {
		d.floppyCancel()
		d.floppyCancel = nil
		d.floppyResult = nil
	}
}

// A failed transport must not make a previously listed folder look empty.
// Only reuse a known listing, never a provider denial or a missing folder.
func (d *Dir) floppyOffline(err error) bool {
	var request *url.Error
	if !d.floppyListed || d.vfs.ctx.Err() != nil || (!errors.As(err, &request) && !errors.Is(err, context.DeadlineExceeded)) {
		return false
	}
	// Retry the listing shortly. A recovery refresh invalidates it immediately.
	d.read = time.Now().Add(2*time.Second - time.Duration(d.vfs.Opt.DirCacheTime))
	d.cleanupTimer.Reset(5 * time.Minute)
	return true
}

type floppySpace struct {
	Free  *int64 `json:"free,omitempty"`
	Total *int64 `json:"total,omitempty"`
}

type floppyReport struct {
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
	if err == nil && f.Features().About != nil {
		usage, err := f.Features().About(ctx)
		if err == nil && usage != nil {
			return floppySpace{Free: usage.Free, Total: usage.Total}
		}
	}
	return floppySpace{}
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

func (vfs *VFS) floppyStatus(dir string) {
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
	var previous []byte
	var published, nextSpace time.Time
	var hadSaves bool

	for {
		refresh := os.Remove(filepath.Join(dir, "Refresh")) == nil
		if refresh {
			// Invalidate listings in place. Keep open handles and pending
			// virtual files, and never recursively fetch the remote tree.
			vfs.root.walk(func(d *Dir) { d.read = time.Time{} })
		}
		report := floppyReport{Space: space}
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
				if refresh {
					// Only advance failed uploads. Never start an open save early.
					_ = vfs.cache.QueueSetExpiry(item.ID, time.Now(), 0)
				}
			}
		}
		if hadSaves && report.Pending == 0 && time.Until(nextSpace) > 15*time.Second {
			nextSpace = time.Now().Add(15 * time.Second)
		}
		hadSaves = report.Pending != 0
		if refresh || time.Now().After(nextSpace) {
			nextSpace = time.Now().Add(5 * time.Minute)
			for _, remote := range remotes {
				if fetching[remote] {
					continue
				}
				fetching[remote] = true
				go func() { results <- result{remote, vfs.floppySpace(remote)} }()
			}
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
			space[update.remote] = update.space
			delete(fetching, update.remote)
		case <-ticker.C:
		}
	}
}
