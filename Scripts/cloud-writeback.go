// Compiled inside the private Finder helper. Google Drive also audits server revisions.
package vfscache

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unicode/utf8"

	"github.com/rclone/rclone/backend/drive"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/fshttp"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/fs/operations"
)

type floppyUpstream interface {
	FloppyUpstream(string) (fs.Fs, string, error)
}

// Separate Floppy processes on one Mac can both try to create the same
// conflict copy or Finder sidecar. Serialize their check and write for a
// given path. A bounded set of anonymous locks avoids retaining filenames.
// flock is released on process death. Never unlink a lock under a waiter.
func floppyWriteLock(ctx context.Context, relative string) (*os.File, error) {
	cache, err := os.UserCacheDir()
	if err != nil {
		return nil, err
	}
	dir := filepath.Join(cache, "Floppy", "WriteLocks")
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	key := sha256.Sum256([]byte(relative))
	lock, err := os.OpenFile(filepath.Join(dir, fmt.Sprintf("%02x", key[0])),
		os.O_CREATE|os.O_RDWR|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return nil, err
	}
	for {
		err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			return lock, nil
		}
		if !errors.Is(err, syscall.EWOULDBLOCK) {
			lock.Close()
			return nil, err
		}
		select {
		case <-ctx.Done():
			lock.Close()
			return nil, ctx.Err()
		case <-time.After(150 * time.Millisecond):
		}
	}
}

// A retry after a lost response may find that the entire write already
// succeeded. Compare content, not just the timestamp or size.
func floppyMatches(ctx context.Context, local, remote fs.Object) (bool, error) {
	if remote == nil || remote.Size() != local.Size() {
		return false, nil
	}
	for _, kind := range []hash.Type{hash.SHA256, hash.MD5} {
		want, err := remote.Hash(ctx, kind)
		if err != nil && !errors.Is(err, hash.ErrUnsupported) {
			return false, err
		}
		if want == "" {
			continue
		}
		got, err := local.Hash(ctx, kind)
		return got != "" && got == want, err
	}
	return false, errors.New("no Drive checksum available for verification")
}

// Use a stable, content-specific filename across retries and process crashes.
// Leave room for macOS sidecars and never split a UTF-8 code point.
func floppyConflictName(name, sum string) string {
	leaf := path.Base(name)
	ext := path.Ext(leaf)
	if ext == leaf || len(ext) > 32 {
		ext = ""
	}
	stem := strings.TrimSuffix(leaf, ext)
	suffix := " (Floppy conflict " + sum[:20] + ")" + ext
	for len(stem)+len(suffix) > 245 {
		_, n := utf8.DecodeLastRuneInString(stem)
		stem = stem[:len(stem)-n]
	}
	return path.Join(path.Dir(name), stem+suffix)
}

func floppyLookup(ctx context.Context, remote fs.Fs, name string) (fs.Object, error) {
	o, err := remote.NewObject(ctx, name)
	if errors.Is(err, fs.ErrorObjectNotFound) {
		return nil, nil
	}
	return o, err
}

// PutUnchecked on Google Drive issues a create, never an update by path.
// This prevents racing creates from silently replacing another client's data.
func floppyCreate(ctx context.Context, g *drive.Fs, local fs.Object, name string) error {
	in, err := local.Open(ctx)
	if err != nil {
		return err
	}
	defer in.Close()
	o, err := g.PutUnchecked(ctx, in, fs.NewOverrideRemote(local, name))
	if err != nil {
		return err
	}
	match, err := floppyMatches(ctx, local, o)
	if err != nil {
		return err
	}
	if !match {
		return errors.New("Drive create was not verified")
	}
	return nil
}

func floppyConflict(ctx context.Context, g *drive.Fs, local fs.Object, relative string) error {
	// A concurrent writer may discover this same edit via Drive revisions.
	// Use the same naming key in either direction, then verify the contents.
	sum, err := local.Hash(ctx, hash.MD5)
	if err != nil {
		return err
	}
	if len(sum) != 32 {
		return errors.New("missing checksum for conflict copy")
	}
	sibling := floppyConflictName(relative, sum)
	existing, err := floppyLookup(ctx, g, sibling)
	if err != nil {
		return err
	}
	if existing != nil {
		match, err := floppyMatches(ctx, local, existing)
		if err != nil {
			return err
		}
		if !match {
			return errors.New("conflict copy name occupied, keeping pending save")
		}
		return nil
	}
	return floppyCreate(ctx, g, local, sibling)
}

func floppyStore(ctx context.Context, remote fs.Fs, old fs.Object, name, base string, local fs.Object, revision string, remember func(string) error) (fs.Object, bool, error) {
	var accounts map[string]string
	if json.Unmarshal([]byte(os.Getenv("FLOPPY_ACCOUNT_IDS")), &accounts) != nil {
		return nil, false, errors.New("missing account for save")
	}
	top, _, _ := strings.Cut(name, "/")
	saveCtx, finish, err := fshttp.FloppySave(ctx, accounts[top])
	if err != nil {
		return nil, false, err
	}
	obj, conflict, err := floppyCommitSave(saveCtx, remote, old, name, base, local, revision, remember)
	finish(err)
	fshttp.FloppyEpoch.Add(1)
	return obj, conflict, err
}

func floppyCommitSave(ctx context.Context, remote fs.Fs, old fs.Object, name, base string, local fs.Object, revision string, remember func(string) error) (fs.Object, bool, error) {
	var g *drive.Fs
	var relative string
	if combined, ok := remote.(floppyUpstream); ok {
		upstream, rel, err := combined.FloppyUpstream(name)
		if err != nil {
			return nil, false, err
		}
		g, _ = upstream.(*drive.Fs)
		relative = rel
	}
	if g == nil {
		return floppyStoreFile(ctx, remote, name, base, local)
	}
	lock, err := floppyWriteLock(ctx, relative)
	if err != nil {
		return nil, false, err
	}
	defer lock.Close()
	// Never use the object cached at open as authorization to overwrite.
	current, err := floppyLookup(ctx, remote, name)
	if err != nil {
		return nil, false, err
	}
	audit := func(head fs.Object) error {
		if revision == "" {
			return nil
		}
		wrapped, ok := head.(fs.ObjectUnWrapper)
		if !ok {
			return errors.New("Drive object unavailable")
		}
		object, ok := wrapped.UnWrap().(*drive.Object)
		if !ok {
			return errors.New("Drive file type changed")
		}
		return object.FloppyAudit(ctx, revision, func(sum string) string { return floppyConflictName(relative, sum) })
	}
	if current != nil {
		identical, err := floppyMatches(ctx, local, current)
		if err != nil {
			return nil, false, err
		}
		if identical {
			return current, false, audit(current)
		}
		if strings.HasPrefix(path.Base(name), "._") || path.Base(name) == ".DS_Store" {
			o, err := operations.Copy(ctx, remote, current, name, local)
			return o, false, err
		}
		if base == "" || base != fs.Fingerprint(ctx, current, true) {
			return current, true, floppyConflict(ctx, g, local, relative)
		}
		wrapped, ok := current.(fs.ObjectUnWrapper)
		if !ok {
			return nil, false, errors.New("could not identify the mounted Drive object")
		}
		object, ok := wrapped.UnWrap().(*drive.Object)
		if !ok {
			return nil, false, errors.New("save a separate copy of a native Drive document")
		}
		before, err := object.FloppyCheckpoint(ctx)
		if err != nil {
			return nil, false, err
		}
		if revision == "" {
			revision = before
			if err = remember(before); err != nil {
				return nil, false, err
			}
		}
		in, err := local.Open(ctx)
		if err != nil {
			return nil, false, err
		}
		defer in.Close()
		if err = current.Update(ctx, in, fs.NewOverrideRemote(local, relative)); err != nil {
			return nil, false, err
		}
		// A second writer can pass its preflight at the same time. Verify the
		// provider's head again after the update before retiring our dirty copy.
		select {
		case <-ctx.Done():
			return nil, false, ctx.Err()
		case <-time.After(1500 * time.Millisecond):
		}
	} else {
		if err = floppyCreate(ctx, g, local, relative); err != nil {
			return nil, false, err
		}
	}
	head, err := floppyLookup(ctx, remote, name)
	if err != nil {
		return nil, false, err
	}
	if head == nil {
		return nil, false, errors.New("Drive save not yet visible")
	}
	match, err := floppyMatches(ctx, local, head)
	if err != nil {
		return nil, false, err
	}
	if !match {
		if fs.Fingerprint(ctx, head, true) == base {
			return nil, false, errors.New("waiting for Drive to publish revision")
		}
		return head, true, floppyConflict(ctx, g, local, relative)
	}
	return head, false, audit(head)
}

// A backend without server-side revisions can still detect a changed baseline
// at writeback. Publish a separate, deterministic sibling in that case. The
// provider may still lack an atomic conditional update between check and PUT.
func floppyReadback(ctx context.Context, local, remote fs.Object) (bool, error) {
	if remote == nil || local.Size() != remote.Size() {
		return false, nil
	}
	expected, err := local.Hash(ctx, hash.SHA256)
	if err != nil || len(expected) != sha256.Size*2 {
		return false, errors.New("could not checksum the pending save")
	}
	in, err := remote.Open(ctx)
	if err != nil {
		return false, err
	}
	h := sha256.New()
	n, readErr := io.Copy(h, in)
	closeErr := in.Close()
	if readErr != nil {
		return false, readErr
	}
	if closeErr != nil {
		return false, closeErr
	}
	if n != remote.Size() {
		return false, errors.New("incomplete readback of uploaded save")
	}
	return fmt.Sprintf("%x", h.Sum(nil)) == expected, nil
}

func floppyStoreFile(ctx context.Context, remote fs.Fs, name, base string, local fs.Object) (fs.Object, bool, error) {
	lock, err := floppyWriteLock(ctx, name)
	if err != nil {
		return nil, false, err
	}
	defer lock.Close()
	current, err := floppyLookup(ctx, remote, name)
	if err != nil {
		return nil, false, err
	}
	destination := name
	present := current
	conflict := current != nil && (base == "" || fs.Fingerprint(ctx, current, true) != base)
	if conflict {
		// Lost responses leave this same dirty record behind. Never create a
		// sibling if the selected path already holds the entire local save.
		identical, err := floppyReadback(ctx, local, current)
		if err != nil || identical {
			return current, false, err
		}
		sum, err := local.Hash(ctx, hash.MD5)
		if err != nil || len(sum) != 32 {
			return nil, false, errors.New("could not name a conflict copy")
		}
		destination = floppyConflictName(name, sum)
		present, err = floppyLookup(ctx, remote, destination)
		if err != nil {
			return nil, false, err
		}
		if present != nil {
			ok, err := floppyReadback(ctx, local, present)
			if err != nil {
				return nil, false, err
			}
			if !ok {
				return nil, false, errors.New("conflict name occupied, keeping pending save")
			}
			return current, true, nil
		}
	}
	if _, err = operations.Copy(ctx, remote, present, destination, local); err != nil {
		return nil, false, err
	}
	head, err := floppyLookup(ctx, remote, destination)
	if err != nil {
		return nil, false, err
	}
	match, err := floppyReadback(ctx, local, head)
	if err != nil {
		return nil, false, err
	}
	if !match {
		return nil, false, errors.New("online save could not be verified")
	}
	if conflict {
		return current, true, nil
	}
	return head, false, nil
}

// Store conflicts outside the evictable range cache. Treat a failed record
// write as an incomplete transfer, so retries reconcile the same sibling.
func floppyRecordConflict(ctx context.Context, metaRoot, name string, local fs.Object) error {
	sum, err := local.Hash(ctx, hash.MD5)
	if err != nil || len(sum) != 32 {
		return errors.New("could not identify the conflict copy")
	}
	copyName := floppyConflictName(name, sum)
	var accounts map[string]string
	if err := json.Unmarshal([]byte(os.Getenv("FLOPPY_ACCOUNT_IDS")), &accounts); err != nil {
		return errors.New("could not read conflict account mapping")
	}
	top, _, ok := strings.Cut(name, "/")
	account := accounts[top]
	if !ok || account == "" {
		return errors.New("could not identify the account for the conflict copy")
	}
	folder := filepath.Join(filepath.Dir(filepath.Dir(metaRoot)), "FloppyConflicts")
	if err := os.MkdirAll(folder, 0700); err != nil {
		return err
	}
	stat, err := os.Lstat(folder)
	if err != nil || !stat.IsDir() || stat.Mode().Perm()&0077 != 0 {
		return errors.New("conflict records require private storage")
	}
	record, err := os.CreateTemp(folder, ".record-*")
	if err != nil {
		return err
	}
	defer os.Remove(record.Name())
	err = json.NewEncoder(record).Encode(map[string]string{"original": name, "copy": copyName, "account": account})
	if err == nil {
		err = record.Sync()
	}
	closeErr := record.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	key := sha256.Sum256([]byte(account + "/" + copyName))
	if err := os.Rename(record.Name(), filepath.Join(folder, fmt.Sprintf("%x.json", key))); err != nil {
		return err
	}
	return floppySyncDirectory(folder)
}

func floppySyncDirectory(dir string) error {
	d, err := os.Open(dir)
	if err != nil {
		return err
	}
	defer d.Close()
	return floppyStage(d)
}

// On Darwin File.Sync calls F_FULLFSYNC. Submit file and directory changes
// first, then perform a single device flush at the published checkpoint.
func floppyStage(file *os.File) error {
	for {
		err := syscall.Fsync(int(file.Fd()))
		if !errors.Is(err, syscall.EINTR) {
			return err
		}
	}
}

func floppyCommit(name string) error {
	if err := floppySyncDirectory(filepath.Dir(name)); err != nil {
		return err
	}
	record, err := os.Open(name)
	if err != nil {
		return err
	}
	defer record.Close()
	return record.Sync()
}

// FloppyRelease consumes a short-lived request in the private mount directory.
// Only exact entries already known to this cache can be reclaimed. Reuse the
// cleaner's lock order and checks for open files, dirty writes and grace timers.
func (c *Cache) FloppyRelease(request string) {
	info, err := os.Lstat(request)
	if err != nil || !info.Mode().IsRegular() || info.Size() > 1<<20 {
		return
	}
	data, err := os.ReadFile(request)
	if err != nil {
		return
	}
	defer os.Remove(request)
	var release struct {
		Until   int64
		Entries []struct{ Path, Metadata string }
	}
	if json.Unmarshal(data, &release) != nil || len(release.Entries) > 1000 {
		return
	}
	for _, entry := range release.Entries {
		if left := release.Until - time.Now().Unix(); left < 0 || left > 30 {
			return
		}
		c.floppyReleaseOne(entry.Path, entry.Metadata)
	}
}

func (c *Cache) floppyReleaseOne(name, metadata string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	item := c.item[name]
	if item == nil || item.inUse() || !strings.Contains(name, "/") || strings.HasPrefix(name, ".") || strings.Contains(name, "/.") {
		return
	}
	body, err := os.ReadFile(c.toOSPathMeta(name))
	if err != nil || fmt.Sprintf("%x", sha256.Sum256(body)) != metadata {
		return
	}
	var saved struct{ Dirty *bool }
	if json.Unmarshal(body, &saved) != nil || saved.Dirty == nil || *saved.Dirty {
		return
	}
	c.removeNotInUse(item, 0, false)
}

// The cache sweeper runs periodically. Check the actual volume at admission,
// including before truncating an existing pending edit.
func floppyReserve(dir string, bytes int64) error {
	if os.Getenv("FLOPPY_STATUS_DIR") == "" {
		return nil
	}
	var stat syscall.Statfs_t
	if err := syscall.Statfs(dir, &stat); err != nil {
		return err
	}
	free := uint64(stat.Bavail) * uint64(stat.Bsize)
	if bytes < 0 || free < 1<<30 || uint64(bytes) > free-(1<<30) {
		return syscall.ENOSPC
	}
	return nil
}

// Check before creating a virtual inode. Rejecting just the first WriteAt
// leaves a new, empty dirty object that can otherwise reach the provider.
func (c *Cache) FloppyAdmitWrite() error {
	return floppyReserve(c.metaRoot, 1<<20)
}
