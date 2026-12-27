package vfs

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rclone/rclone/fs"
)

type floppyRemote struct {
	fs.Fs
	calls   atomic.Int32
	started chan struct{}
	release chan struct{}
}

type warmRemote struct {
	floppyRemote
	active, maxActive, unexpected atomic.Int32
}

func (r *warmRemote) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	if dir == "" {
		return fs.DirEntries{fs.NewDir("Drive", time.Now()), fs.NewDir("Other", time.Now())}, nil
	}
	if dir == "Drive" || dir == "Other" {
		out := fs.DirEntries{fs.NewDir(dir+"/.hidden", time.Now())}
		for i := 0; i < 12; i++ {
			out = append(out, fs.NewDir(fmt.Sprintf("%s/test-%02d", dir, i), time.Now()))
		}
		return out, nil
	}
	if !strings.HasPrefix(dir, "Drive/test-") || strings.Count(dir, "/") > 6 {
		r.unexpected.Add(1)
	}
	r.calls.Add(1)
	n := r.active.Add(1)
	defer r.active.Add(-1)
	for old := r.maxActive.Load(); old < n && !r.maxActive.CompareAndSwap(old, n); old = r.maxActive.Load() {
	}
	time.Sleep(5 * time.Millisecond)
	if strings.Count(dir, "/") == 1 {
		return fs.DirEntries{fs.NewDir(dir+"/nested", time.Now()), fs.NewDir(dir+"/second", time.Now()),
			fs.NewDir(dir+"/third", time.Now())}, nil
	}
	return fs.DirEntries{fs.NewDir(dir+"/nested", time.Now())}, nil
}

func TestFloppyBrowseWarm(t *testing.T) {
	f := &warmRemote{}
	v := &VFS{ctx: t.Context(), f: f}
	v.Opt.DirCacheTime = fs.Duration(10 * time.Second)
	v.root = newDir(v, f, nil, fs.NewDir("", time.Now()))
	defer v.root.ForgetAll()
	t.Setenv("FLOPPY_GOOGLE_FOLDERS", `["Drive"]`)
	t.Setenv("FLOPPY_WARM_CHILDREN", "0")
	v.floppyStartPreload()
	v.floppyWarm("Drive")
	if f.calls.Load() != 0 || v.floppyPreload.stats() != nil {
		t.Fatal("ignored preload preference")
	}
	t.Setenv("FLOPPY_WARM_CHILDREN", "1")
	v.floppyStartPreload()
	waitIdle := func() {
		t.Helper()
		p := v.floppyPreload
		deadline := time.Now().Add(time.Second)
		for time.Now().Before(deadline) {
			p.mu.Lock()
			n := len(p.pending)
			p.mu.Unlock()
			if n == 0 {
				return
			}
			time.Sleep(time.Millisecond)
		}
		t.Fatal("preload did not finish")
	}
	v.floppyWarm("Drive")
	v.floppyWarm("Other")
	waitIdle()
	if s := v.floppyPreload.stats(); s.Loaded != 18 || s.Pending != 0 || s.Paused {
		t.Fatal("incorrect preload report", s)
	}
	if f.calls.Load() != 18 || f.maxActive.Load() > floppyWorkers || f.unexpected.Load() != 0 {
		t.Fatal("unexpected prefetch scope", f.calls.Load(), f.maxActive.Load(), f.unexpected.Load())
	}
	v.floppyWarm("Drive")
	waitIdle()
	if f.calls.Load() != 18 {
		t.Fatal("repeated provider read")
	}
	// A real enumeration two levels down primes two more levels.
	if _, err := v.ReadDir("/Drive/test-00/nested"); err != nil {
		t.Fatal(err)
	}
	waitIdle()
	if f.calls.Load() != 20 || f.unexpected.Load() != 0 {
		t.Fatal("wrong lookahead depth", f.calls.Load())
	}
	if _, err := v.ReadDir("/Drive/test-00/nested/nested/nested"); err != nil {
		t.Fatal(err)
	}
	waitIdle()
	if f.calls.Load() != 22 || f.unexpected.Load() != 0 {
		t.Fatal("lookahead didn't follow navigation", f.calls.Load())
	}
	p := v.floppyPreload
	p.mu.Lock()
	p.remaining = floppyBurst
	p.mu.Unlock()
	// Already-warm siblings advance one level as well. An unseen sibling
	// receives its own child, and no provider call repeats.
	if _, err := v.ReadDir("/Drive/test-01"); err != nil {
		t.Fatal(err)
	}
	waitIdle()
	if f.calls.Load() != 26 {
		t.Fatal("didn't extend warmed branches", f.calls.Load())
	}
	untouched := v.root.cachedDir("Drive/test-08")
	tooWide := make([]os.FileInfo, 513)
	tooWide[0] = untouched
	floppySuggest(p, "Drive", tooWide)
	floppySuggest(p, "Drive/.hidden", []os.FileInfo{untouched})
	floppySuggest(p, "Other", []os.FileInfo{untouched})
	waitIdle()
	if f.calls.Load() != 26 {
		t.Fatal("preloaded hidden, non-Google or wide directories")
	}
	p.mu.Lock()
	p.remaining = 0
	p.mu.Unlock()
	v.floppyWarm("Drive/test-01/nested")
	waitIdle()
	if f.calls.Load() != 26 {
		t.Fatal("exceeded request budget")
	}
	p.mu.Lock()
	p.remaining = floppyBurst
	p.mu.Unlock()
	p.finish(untouched, os.ErrPermission)
	if !p.stats().Paused || p.reserve(untouched) {
		t.Fatal("provider error did not suspend lookahead")
	}
}

func (f *floppyRemote) Features() *fs.Features {
	return &fs.Features{About: func(ctx context.Context) (*fs.Usage, error) {
		panic("unexpected synchronous About")
	}}
}
func (f *floppyRemote) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	if f.calls.Add(1) == 1 {
		close(f.started)
	}
	select {
	case <-f.release:
		return fs.DirEntries{fs.NewDir("fresh", time.Now())}, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func TestFloppyBrowse(t *testing.T) {
	f := &floppyRemote{started: make(chan struct{}), release: make(chan struct{})}
	v := &VFS{ctx: t.Context(), f: f}
	v.Opt.DirCacheTime = fs.Duration(10 * time.Second)
	d := newDir(v, f, nil, fs.NewDir("", time.Now()))
	defer d.cleanupTimer.Stop()
	v.root = d
	// Multiple cold readers must release the directory lock and share one
	// listing. Any later reader must see the committed result.
	results := make(chan error, 24)
	for range cap(results) {
		go func() {
			nodes, err := d.ReadDirAll()
			if err == nil && (len(nodes) != 1 || nodes[0].Name() != "fresh") {
				err = errors.New("lost result")
			}
			results <- err
		}()
	}
	<-f.started
	d.mu.Lock()
	if d.floppyRequest == nil {
		t.Fatal("no in-flight request")
	}
	d.mu.Unlock()
	close(f.release)
	for range cap(results) {
		if err := <-results; err != nil {
			t.Fatal(err)
		}
	}
	if f.calls.Load() != 1 {
		t.Fatal("listing stampede", f.calls.Load())
	}
	f.release = make(chan struct{})
	d.invalidateDir("")
	before := time.Now()
	nodes, err := d.ReadDirAll()
	if err != nil || len(nodes) != 1 || time.Since(before) > time.Second {
		t.Fatal("cached lookup blocked or lost its result", err)
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	pending := d.floppyRequest
	if pending == nil {
		t.Fatal("discarded in-flight listing")
	}
	d.floppyCancelList()
	select {
	case <-pending.ready:
	case <-time.After(time.Second):
		t.Fatal("refresh did not cancel old request")
	}
	if d.floppyOffline(os.ErrPermission) || d.floppyOffline(context.DeadlineExceeded) {
		t.Fatal("permission denial incorrectly reused a cached listing")
	}
}

func TestFloppyQuota(t *testing.T) {
	t.Setenv("FLOPPY_STATUS_DIR", t.TempDir())
	v := &VFS{f: &floppyRemote{}}
	v.Opt.DiskSpaceTotalSize = -1
	remotes := []string{"a", "b"}
	space := map[string]floppySpace{"a": {Total: new(int64(100)), Free: new(int64(45))}}
	v.floppyQuota(remotes, space)
	if v.usage != nil {
		t.Fatal("partial aggregate")
	}
	space["b"] = floppySpace{Total: new(int64(50)), Free: new(int64(10))}
	v.floppyQuota(remotes, space)
	space["a"] = space["a"].updated(floppySpace{Stale: true})
	if !space["a"].Stale || *space["a"].Free != 45 {
		t.Fatal("lost last known quota")
	}
	space["b"] = floppySpace{Total: new(int64(70)), Free: new(int64(20))}
	v.floppyQuota(remotes, space)
	if total, _, free := v.Statfs(); total != 150 || free != 55 {
		t.Fatal("mixed stale and fresh quotas")
	}
	space["a"] = space["a"].updated(floppySpace{Total: new(int64(100)), Free: new(int64(35))})
	v.floppyQuota(remotes, space)
	if space["a"].Stale || *space["a"].Free != 35 {
		t.Fatal("stale flag persisted after recovery")
	}
	delete(space, "a")
	v.floppyQuota(remotes, space)
	if total, used, free := v.Statfs(); total != 170 || used != 115 || free != 55 {
		t.Fatal("cached quota", total, used, free)
	}
}
