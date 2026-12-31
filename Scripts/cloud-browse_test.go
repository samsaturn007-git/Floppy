package vfs

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rclone/rclone/backend/local"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/vfs/vfscommon"
)

// Exercise the reload -> writeback -> immediate open ordering without a
// directory read to rescue a stale placeholder. Both sync and delayed
// writeback must update the same node that Finder already has.
func TestFloppyBrowseReload(t *testing.T) {
	for _, delay := range []time.Duration{0, 20 * time.Millisecond} {
		t.Run(delay.String(), func(t *testing.T) {
			t.Setenv("FLOPPY_ACCOUNT_IDS", `{"Test":"test"}`)
			t.Setenv("HOME", t.TempDir())
			cache := config.GetCacheDir()
			t.Cleanup(func() { _ = config.SetCacheDir(cache) })
			if err := config.SetCacheDir(t.TempDir()); err != nil {
				t.Fatal(err)
			}
			root := t.TempDir()
			remote, err := local.NewFs(t.Context(), "test", root, configmap.Simple{})
			if err != nil {
				t.Fatal(err)
			}
			if err := os.Mkdir(filepath.Join(root, "Test"), 0700); err != nil {
				t.Fatal(err)
			}
			const name = "Test/pending.bin"
			want := strings.Repeat("pending Finder save ", 6554)
			opt := vfscommon.Opt
			opt.CacheMode = vfscommon.CacheModeFull
			opt.WriteBack = fs.Duration(time.Hour)
			first := New(t.Context(), remote, &opt)
			err = first.WriteFile(name, []byte(want), 0600)
			first.Shutdown()
			if err != nil {
				t.Fatal(err)
			}
			if _, err := os.Stat(filepath.Join(root, name)); !os.IsNotExist(err) {
				t.Fatal("fixture was already uploaded")
			}
			opt.WriteBack = fs.Duration(delay)
			next := New(t.Context(), remote, &opt)
			defer next.Shutdown()
			next.root.mu.RLock()
			dir, ok := next.root.items["Test"].(*Dir)
			next.root.mu.RUnlock()
			if !ok {
				t.Fatal("parent missing on reload")
			}
			dir.mu.RLock()
			file, ok := dir.items["pending.bin"].(*File)
			dir.mu.RUnlock()
			if !ok {
				t.Fatal("pending node missing on reload")
			}
			deadline := time.Now().Add(5 * time.Second)
			for next.cache.DirtyItem(name) != nil && time.Now().Before(deadline) {
				time.Sleep(5 * time.Millisecond)
			}
			data, err := os.ReadFile(filepath.Join(root, name))
			if err != nil || string(data) != want || next.cache.DirtyItem(name) != nil {
				t.Fatal("remote commit missing or still pending", err)
			}
			if file.getObject() == nil {
				t.Fatal("committed virtual file still has no backing object")
			}
			handle, err := file.Open(os.O_RDONLY)
			if err != nil {
				t.Fatal(err)
			}
			got, err := io.ReadAll(handle)
			if closeErr := handle.Close(); err != nil || closeErr != nil || string(got) != want {
				t.Fatal("first open did not match the recovered save", err, closeErr)
			}
		})
	}
}

func TestFloppyBrowseReplacement(t *testing.T) {
	const provider = "Décembre.txt"
	const finder = "De\u0301cembre.txt"
	target := &File{}
	dir := &Dir{items: map[string]Node{provider: target, "folder": &Dir{}}}
	for _, name := range []string{finder, provider} {
		got, file, err := dir.floppyReplacement(name, true)
		if err != nil || file != target || got != provider {
			t.Fatal("rename lost the provider's cached spelling or identity")
		}
	}
	if got, file, err := dir.floppyReplacement(finder, false); err != nil || got != finder || file != nil {
		t.Fatal("ignored disabled normalization")
	}
	if _, file, err := dir.floppyReplacement("décembre.txt", true); err != nil || file != nil {
		t.Fatal("different case authorized replacement")
	}
	if _, _, err := dir.floppyReplacement("folder", true); err == nil {
		t.Fatal("allowed a folder to be replaced")
	}
	dir.items[finder] = &File{}
	for _, name := range []string{finder, provider} {
		if _, _, err := dir.floppyReplacement(name, true); err == nil {
			t.Fatal("an ambiguous name authorized replacement")
		}
	}
}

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
	results := make(chan error, 100)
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

func TestFloppyBrowseIdentity(t *testing.T) {
	d := &Dir{entry: fs.NewDir("old", time.Now()).SetID("id1")}
	if floppyChangedDirectory(d, fs.NewDir("new", time.Now()).SetID("id1")) ||
		!floppyChangedDirectory(d, fs.NewDir("old", time.Now()).SetID("id2")) {
		t.Fatal("folder identity mismatch")
	}
}

func TestFloppyBrowseCancel(t *testing.T) {
	f := &floppyRemote{started: make(chan struct{}), release: make(chan struct{})}
	v := &VFS{ctx: t.Context(), f: f}
	v.Opt.DirCacheTime = fs.Duration(10 * time.Second)
	d := newDir(v, f, nil, fs.NewDir("", time.Now()))
	defer d.cleanupTimer.Stop()
	v.root = d
	start := time.Now()
	result := make(chan error, 1)
	go func() { _, err := d.ReadDirAll(); result <- err }()
	select {
	case <-f.started:
	case <-time.After(300 * time.Millisecond):
		t.Fatal("no progress")
	}
	d.mu.Lock()
	d.floppyRequest.cancel()
	d.mu.Unlock()
	select {
	case err := <-result:
		if err == nil {
			t.Fatal("cancellation published empty listing")
		}
	case <-time.After(time.Second):
		t.Fatal("cancel timeout")
	}
	t.Log("cancelled cold listing in", time.Since(start))
}

func TestFloppyBrowseRevoke(t *testing.T) {
	child := &Dir{items: map[string]Node{"visible": &File{}}, floppyListed: true}
	d := &Dir{items: map[string]Node{"sub": child, "pending": &File{}}, virtual: map[string]vState{"pending": 1}, floppyListed: true}
	req := &floppyListing{denied: true}
	d.floppyRevoke(req)
	if len(d.items) != 1 || d.items["pending"] == nil || len(child.items) != 0 || child.floppyListed || d.floppyListed {
		t.Fatal("denial retained visible data or lost a local edit")
	}
}

type fingerprintBackend struct{ fs.Info }

func (fingerprintBackend) Name() string           { return "floppy" }
func (fingerprintBackend) Features() *fs.Features { return &fs.Features{} }
func (fingerprintBackend) Hashes() hash.Set       { return hash.NewHashSet(hash.SHA1) }

type fingerprintObject struct {
	fs.ObjectInfo
	tag, sum, id string
	stamp        time.Time
}

func (f fingerprintObject) Fs() fs.Info                                     { return fingerprintBackend{} }
func (f fingerprintObject) FloppyETag() string                              { return f.tag }
func (f fingerprintObject) ID() string                                      { return f.id }
func (f fingerprintObject) Hash(context.Context, hash.Type) (string, error) { return f.sum, nil }
func (f fingerprintObject) ModTime(context.Context) time.Time               { return f.stamp }
func (f fingerprintObject) Size() int64                                     { return 123 }
func TestFloppyBrowseRevision(t *testing.T) {
	value := fingerprintObject{tag: `"same"`, sum: "contents", id: "object", stamp: time.Unix(12345, 0)}
	read := func() string { return fs.Fingerprint(t.Context(), value, true) }
	original := read()
	value.stamp = value.stamp.Add(time.Second)
	if read() != original {
		t.Fatal("timestamp drift created a spurious conflict")
	}
	value.sum = "peer"
	if read() == original {
		t.Fatal("same ETag concealed a replacement")
	}
	value.sum = "contents"
	value.tag = `"new"`
	if read() == original {
		t.Fatal("new revision accepted")
	}
	value.tag = `"same"`
	value.id = "replacement"
	if read() == original {
		t.Fatal("object identity ignored")
	}
	for _, tag := range []string{"", `W/"weak"`, `"strong"`} {
		value.tag = tag
		if tag == `"strong"` {
			value.sum = ""
		}
		old := read()
		value.stamp = value.stamp.Add(time.Second)
		if read() == old {
			t.Fatal("missing time fallback", tag)
		}
	}
}

func TestFloppyBrowseStaleAfterEdit(t *testing.T) {
	dir := &Dir{path: "Stale", floppyListed: true, floppyChecked: time.Now().Add(-time.Minute)}
	folderStates.Store(dir, finderListingState{account: "stale", fetching: true, stale: dir.floppyChecked.UnixMilli()})
	defer folderStates.Delete(dir)
	dir.floppyRequest = &floppyListing{cancel: func() {}}
	dir.floppyCancelList()
	var report floppyReport
	report.browsing()
	if report.Listing != 0 || report.Stale["stale"] != dir.floppyChecked.UnixMilli() {
		t.Fatal("lost stale age on edit")
	}
	dir.floppyState(false, false)
	report.browsing()
	if report.Stale["stale"] != 0 {
		t.Fatal("stale age persisted after fresh listing")
	}
}
