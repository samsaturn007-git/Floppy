// Compiled into the pinned helper's vfs package. A game stream has its own
// read-only process and lasts only until End Stream. Never share these blocks
// with writable mounts, persistent storage or a later launch.
package vfs

import (
	"io"
	"os"
	"sync"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/fshttp"
)

const gameBlockSize = 1 << 20
const gameSlots = 16

var gameStream = os.Getenv("FLOPPY_GAME_STREAM") == "1"
var gameReads gameCache

// NFS often opens a new read handle for each page-in. Streaming uses its
// own bounded RAM pool, never the game pool or the on-disk write cache.
var finderReads gameCache
var finderStream = !gameStream && os.Getenv("FLOPPY_RANGE_READS") == "1" && os.Getenv("FLOPPY_STATUS_DIR") != ""

type gameKey struct {
	mount                 *VFS
	revision              string
	epoch                 uint64
	path                  string
	size, modified, start int64
}

type gameBlock struct {
	ready chan struct{}
	used  uint64
	data  []byte
	err   error
}

type gameCache struct {
	sync.Mutex
	tick   uint64
	blocks map[gameKey]*gameBlock
}

// Coalesce repeated macOS page-ins even when each uses a fresh NFS handle.
// Wait for the producer without holding the cache lock across network I/O.
func (c *gameCache) block(key gameKey, fetch func([]byte, int64) (int, error)) ([]byte, error) {
	c.Lock()
	c.tick++
	if hit := c.blocks[key]; hit != nil {
		hit.used = c.tick
		c.Unlock()
		<-hit.ready
		return hit.data, hit.err
	}
	if c.blocks == nil {
		c.blocks = make(map[gameKey]*gameBlock)
	}
	if len(c.blocks) == gameSlots {
		var oldest gameKey
		age := c.tick
		for k, b := range c.blocks {
			if b.used < age {
				oldest, age = k, b.used
			}
		}
		delete(c.blocks, oldest)
	}
	b := &gameBlock{ready: make(chan struct{}), used: c.tick}
	c.blocks[key] = b
	c.Unlock()

	b.data = make([]byte, min(int64(gameBlockSize), key.size-key.start))
	n, err := fetch(b.data, key.start)
	if err == io.EOF && n == len(b.data) {
		err = nil
	}
	if err == nil && n != len(b.data) {
		err = io.ErrUnexpectedEOF
	}
	if err != nil {
		b.data, b.err = nil, err
		c.Lock()
		if c.blocks[key] == b {
			delete(c.blocks, key)
		}
		c.Unlock()
	}
	close(b.ready)
	return b.data, b.err
}

func (fh *ReadFileHandle) windowReadAt(p []byte, off int64) (int, error) {
	if fh.closed {
		return 0, ECLOSED
	}
	obj := fh.file.getObject()
	if obj == nil || obj.Size() != fh.size {
		return 0, io.ErrUnexpectedEOF
	}
	pool := &gameReads
	key := gameKey{mount: fh.file.VFS(), path: fh.remote, size: fh.size,
		modified: floppyModTime(fh.file.ctx, obj).UnixNano()}
	if finderStream {
		pool = &finderReads
		key.epoch = fshttp.FloppyEpoch.Load()
		key.revision = fs.Fingerprint(fh.file.ctx, obj, true)
	}
	n := 0
	for n < len(p) {
		if off >= fh.size {
			return n, io.EOF
		}
		key.start = off - off%gameBlockSize
		data, err := pool.block(key, fh.sourceReadAt)
		if err != nil {
			return n, err
		}
		count := copy(p[n:], data[off-key.start:])
		n += count
		off += int64(count)
	}
	return n, nil
}
