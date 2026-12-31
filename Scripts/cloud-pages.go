// Compiled into cmd/serve/nfs. The outer handler hides the handle cache's
// optional directory verifier. Without it go-nfs reloads, sorts and hashes
// the entire folder on every READDIR/READDIRPLUS continuation.
package nfs

import (
	"crypto/sha256"
	"encoding/binary"
	"github.com/rclone/rclone/fs/fshttp"
	"os"
	"sync"
	"time"

	nfs "github.com/willscott/go-nfs"
)

var _ nfs.CachingHandler = (*Handler)(nil)

const maxPageEntries = 65536
const maxPageFolders = 32

type floppyPages struct {
	lock   sync.Mutex
	recent []floppyPage
	count  int
	epoch  uint64
}

type floppyPage struct {
	path     string
	verifier uint64
	entries  []os.FileInfo
	until    time.Time
}

// Keep immutable attributes for this enumeration only. A VFS node can
// change its name during a rename and would also pin the whole VFS tree.
type pageInfo struct {
	name     string
	size     int64
	mode     os.FileMode
	modified time.Time
	sys      any
}

func (i *pageInfo) Name() string       { return i.name }
func (i *pageInfo) Size() int64        { return i.size }
func (i *pageInfo) Mode() os.FileMode  { return i.mode }
func (i *pageInfo) IsDir() bool        { return i.mode.IsDir() }
func (i *pageInfo) ModTime() time.Time { return i.modified }
func (i *pageInfo) Sys() any           { return i.sys }

func (p *floppyPages) VerifierFor(path string, entries []os.FileInfo) uint64 {
	// Deterministic so eviction during a long enumeration can fall back to
	// a fresh listing. Delimit names to distinguish ["ab","c"] and ["a","bc"].
	hash := sha256.New()
	hash.Write([]byte(path))
	cacheable := len(entries) > 0 && len(entries) <= maxPageEntries
	for i, e := range entries {
		name := e.Name()
		hash.Write([]byte{0})
		hash.Write([]byte(name))
		if cacheable {
			entries[i] = &pageInfo{name, e.Size(), e.Mode(), e.ModTime(), e.Sys()}
		}
	}
	verifier := binary.BigEndian.Uint64(hash.Sum(nil)) | 1
	if !cacheable {
		return verifier
	}
	p.lock.Lock()
	defer p.lock.Unlock()
	if epoch := fshttp.FloppyEpoch.Load(); epoch != p.epoch {
		p.recent = nil
		p.count = 0
		p.epoch = epoch
	}
	for i, previous := range p.recent {
		if previous.path == path && previous.verifier == verifier {
			p.drop(i)
			break
		}
	}
	for len(p.recent) >= maxPageFolders || p.count+len(entries) > maxPageEntries {
		p.drop(0)
	}
	p.recent = append(p.recent, floppyPage{path, verifier, entries, time.Now().Add(15 * time.Second)})
	p.count += len(entries)
	return verifier
}

func (p *floppyPages) drop(i int) {
	p.count -= len(p.recent[i].entries)
	copy(p.recent[i:], p.recent[i+1:])
	p.recent[len(p.recent)-1] = floppyPage{}
	p.recent = p.recent[:len(p.recent)-1]
}

// A new enumeration has no verifier, so it always sees live VFS metadata.
func (p *floppyPages) DataForVerifier(path string, verifier uint64) []os.FileInfo {
	p.lock.Lock()
	defer p.lock.Unlock()
	if epoch := fshttp.FloppyEpoch.Load(); epoch != p.epoch {
		p.recent = nil
		p.count = 0
		p.epoch = epoch
	}
	for i := len(p.recent) - 1; i >= 0; i-- {
		page := p.recent[i]
		if time.Now().After(page.until) {
			p.drop(i)
			continue
		}
		if page.path == path && page.verifier == verifier {
			return page.entries
		}
	}
	return nil
}
