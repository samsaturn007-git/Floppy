// Compiled into vfs. Only a real directory enumeration (or the initial
// Google root) starts lookahead. Background reads never walk the whole tree.
package vfs

import (
	"encoding/json"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	floppyWorkers = 6
	floppyBurst   = 24
)

type floppyHint struct {
	dir   *Dir
	ahead bool
}

type floppyPreload struct {
	accounts    map[string]bool
	work        chan floppyHint
	mu          sync.Mutex
	pending     map[*Dir]bool
	next, pause time.Time
	remaining   int
	loaded      int
}

func (v *VFS) floppyStartPreload() {
	if os.Getenv("FLOPPY_WARM_CHILDREN") != "1" {
		return
	}
	var accounts []string
	if json.Unmarshal([]byte(os.Getenv("FLOPPY_GOOGLE_FOLDERS")), &accounts) != nil || len(accounts) == 0 {
		return
	}
	p := &floppyPreload{
		accounts: make(map[string]bool), work: make(chan floppyHint, floppyBurst),
		pending: make(map[*Dir]bool),
	}
	for _, account := range accounts {
		if account != "" && !strings.Contains(account, "/") {
			p.accounts[account] = true
		}
	}
	v.floppyPreload = p
	for range floppyWorkers {
		go p.run(v)
	}
}

// The startup root and Finder use exactly the same listing request.
func (v *VFS) floppyWarm(folder string) {
	node, err := v.Stat(folder)
	root, ok := node.(*Dir)
	if err != nil || !ok {
		return
	}
	nodes, err := root.ReadDirAll()
	if err == nil {
		floppySuggest(v.floppyPreload, folder, nodes)
	}
}

func floppySuggest[T os.FileInfo](p *floppyPreload, path string, nodes []T) {
	if p == nil || len(nodes) > 512 {
		return
	}
	path = strings.Trim(path, "/")
	account, _, nested := strings.Cut(path, "/")
	if !p.accounts[account] || strings.Contains(path, "/.") {
		return
	}
	limit := 6
	if nested {
		limit = 4
	}
	for _, n := range nodes {
		child, ok := any(n).(*Dir)
		if !ok || strings.HasPrefix(child.Name(), ".") {
			continue
		}
		if p.reserve(child) {
			p.enqueue(floppyHint{child, true})
		} else if nested {
			// The previous lookahead may already have loaded this child.
			// Advance the window without issuing a second read for it.
			for _, next := range child.floppyChildren() {
				if p.reserve(next) {
					p.enqueue(floppyHint{next, false})
				}
			}
		}
		limit--
		if limit == 0 {
			break
		}
	}
}

func (p *floppyPreload) enqueue(hint floppyHint) {
	select {
	case p.work <- hint:
	default:
		p.finish(hint.dir, nil)
	}
}

func (d *Dir) floppyChildren() []*Dir {
	d.mu.RLock()
	defer d.mu.RUnlock()
	if _, stale := d._age(time.Now()); stale || !d.floppyListed || len(d.items) > 512 {
		return nil
	}
	var names []string
	for name, item := range d.items {
		if _, ok := item.(*Dir); ok && !strings.HasPrefix(name, ".") {
			names = append(names, name)
		}
	}
	sort.Strings(names)
	var result []*Dir
	for _, name := range names[:min(2, len(names))] {
		result = append(result, d.items[name].(*Dir))
	}
	return result
}

// Never queue a folder twice or refresh a stale folder just because someone
// opened its parent. User reads and change notifications own refresh policy.
func (p *floppyPreload) reserve(d *Dir) bool {
	d.mu.RLock()
	cold := !d.floppyListed && d.floppyRequest == nil
	d.mu.RUnlock()
	if !cold {
		return false
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	now := time.Now()
	if now.Before(p.pause) || p.pending[d] {
		return false
	}
	if !now.Before(p.next) {
		p.next, p.remaining = now.Add(10*time.Second), floppyBurst
	}
	if p.remaining == 0 {
		return false
	}
	p.remaining--
	p.pending[d] = true
	return true
}

// A snapshot for the local status panel. No paths or account names.
type floppyPreloadStats struct {
	Loaded  int  `json:"loaded"`
	Pending int  `json:"pending"`
	Paused  bool `json:"paused"`
}

func (p *floppyPreload) stats() *floppyPreloadStats {
	if p == nil {
		return nil
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	return &floppyPreloadStats{p.loaded, len(p.pending), time.Now().Before(p.pause)}
}

func (p *floppyPreload) finish(d *Dir, err error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	delete(p.pending, d)
	if err != nil {
		p.pause = time.Now().Add(30 * time.Second)
	}
}

func (p *floppyPreload) run(v *VFS) {
	for {
		select {
		case <-v.ctx.Done():
			return
		case hint := <-p.work:
			p.read(v, hint)
		}
	}
}

func (p *floppyPreload) read(v *VFS, hint floppyHint) {
	p.mu.Lock()
	paused := time.Now().Before(p.pause)
	p.mu.Unlock()
	d := hint.dir
	path := d.Path()
	account, _, _ := strings.Cut(path, "/")
	if paused || v.ctx.Err() != nil || !p.accounts[account] || strings.Contains(path, "/.") || v.root.cachedDir(path) != d {
		p.finish(d, nil)
		return
	}
	nodes, err := d.ReadDirAll()
	defer p.finish(d, err)
	if err != nil {
		return
	}
	p.mu.Lock()
	p.loaded++
	p.mu.Unlock()
	if !hint.ahead || len(nodes) > 512 {
		return
	}

	// Reserve both siblings before waiting on either. Another idle worker
	// can start the second as soon as the first is in flight. Keep one
	// worker on this branch so unrelated lookahead cannot strand it.
	var first *Dir
	for _, child := range d.floppyChildren() {
		if !p.reserve(child) {
			continue
		}
		if first == nil {
			first = child
		} else {
			p.enqueue(floppyHint{child, false})
		}
	}
	if first != nil {
		p.read(v, floppyHint{first, false})
	}
}
