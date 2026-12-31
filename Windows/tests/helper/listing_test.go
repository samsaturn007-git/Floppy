package vfs

import (
	"context"
	"fmt"
	"github.com/rclone/rclone/fs"
	"sort"
	"sync/atomic"
	"testing"
	"time"
)

// The fake provider has no body loader. Any content request fails the test.
type largeDirectory struct {
	fs.Fs
	calls atomic.Int32
}

func (d *largeDirectory) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	d.calls.Add(1)
	entries := make(fs.DirEntries, 10000)
	for i := range entries {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		entries[i] = fs.NewDir(fmt.Sprintf("entry-%05d", i), time.Unix(1, 0))
	}
	return entries, nil
}
func TestWindowsRemoteScale(t *testing.T) {
	f := &largeDirectory{}
	v := &VFS{ctx: t.Context(), f: f}
	v.Opt.DirCacheTime = fs.Duration(time.Minute)
	d := newDir(v, f, nil, fs.NewDir("", time.Now()))
	defer d.cleanupTimer.Stop()
	v.root = d
	barrier := make(chan struct{})
	timings := make(chan time.Duration, 100)
	for range cap(timings) {
		go func() {
			<-barrier
			start := time.Now()
			nodes, err := d.ReadDirAll()
			if err != nil || len(nodes) != 10000 || nodes[9999].Name() != "entry-09999" {
				t.Error("incomplete listing", err)
			}
			timings <- time.Since(start)
		}()
	}
	close(barrier)
	var cold, warm []time.Duration
	for range cap(timings) {
		cold = append(cold, <-timings)
	}
	for range 20 {
		start := time.Now()
		nodes, err := d.ReadDirAll()
		if err != nil || len(nodes) != 10000 {
			t.Fatal("missing warm metadata", err)
		}
		warm = append(warm, time.Since(start))
	}
	if f.calls.Load() != 1 {
		t.Fatalf("expected shared listing, observed %d requests", f.calls.Load())
	}
	sort.Slice(warm, func(i, j int) bool { return warm[i] < warm[j] })
	sort.Slice(cold, func(i, j int) bool { return cold[i] < cold[j] })
	t.Logf("10,000 siblings · 100 concurrent reads p95 %s · 20 warm trials p95 %s · one list, zero bodies", cold[94], warm[18])
}
func (*largeDirectory) Features() *fs.Features { return &fs.Features{} }
