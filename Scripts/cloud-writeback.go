// Compiled in vfscache. Only the mounted Google Drive path opts into this
// conflict policy. The standalone transfer commands keep their own semantics.
package vfscache

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unicode/utf8"

	"github.com/rclone/rclone/backend/drive"
	"github.com/rclone/rclone/fs"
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
		o, err := operations.Copy(ctx, remote, old, name, local)
		return o, false, err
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
