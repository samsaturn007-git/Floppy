package vfs

import (
	"io"
	"sync"
	"sync/atomic"
	"testing"
)

func TestFloppyGameBlocks(t *testing.T) {
	var c gameCache
	var calls atomic.Int32
	key := gameKey{path: "Game/Levels/assets", size: gameBlockSize + 3, start: gameBlockSize}
	fetch := func(p []byte, off int64) (int, error) {
		calls.Add(1)
		if len(p) != 3 || off != gameBlockSize {
			t.Errorf("wrong tail range %d at %d", len(p), off)
		}
		return copy(p, "end"), io.EOF
	}
	var readers sync.WaitGroup
	for range 50 {
		readers.Add(1)
		go func() {
			defer readers.Done()
			data, err := c.block(key, fetch)
			if err != nil || string(data) != "end" {
				t.Errorf("read %q %v", data, err)
			}
		}()
	}
	readers.Wait()
	if calls.Load() != 1 {
		t.Fatal("repeated network requests", calls.Load())
	}
	for i := 1; i <= gameSlots; i++ {
		revision := key
		revision.modified = int64(i)
		_, _ = c.block(revision, fetch)
	}
	if len(c.blocks) != gameSlots || c.blocks[key] != nil {
		t.Fatal("old block not evicted")
	}
	if _, err := c.block(key, func([]byte, int64) (int, error) { return 0, nil }); err != io.ErrUnexpectedEOF {
		t.Fatal("accepted truncated data", err)
	}
	if data, err := c.block(key, fetch); err != nil || string(data) != "end" {
		t.Fatal("failed to retry", err)
	}
}
