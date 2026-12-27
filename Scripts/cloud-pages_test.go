package nfs

import (
	"os"
	"strconv"
	"testing"
	"time"
)

func TestFloppyPages(t *testing.T) {
	var cache floppyPages
	node := &pageInfo{name: "first", size: 1}
	token := cache.VerifierFor("folder", []os.FileInfo{node})
	node.name = "renamed"
	node.size = 9
	list := cache.DataForVerifier("folder", token)
	if len(list) != 1 || list[0].Name() != "first" || list[0].Size() != 1 ||
		cache.DataForVerifier("other", token) != nil || cache.DataForVerifier("folder", 0) != nil {
		t.Fatal("mixed enumeration snapshots")
	}
	for i := 0; i < maxPageFolders; i++ {
		cache.VerifierFor(strconv.Itoa(i), []os.FileInfo{node})
	}
	if cache.count != maxPageFolders || cache.DataForVerifier("folder", token) != nil {
		t.Fatal("cache did not evict")
	}
	cache.recent[0].until = time.Now().Add(-time.Second)
	if cache.DataForVerifier("0", cache.recent[0].verifier) != nil {
		t.Fatal("expired data returned")
	}
	key := cache.VerifierFor("folder", []os.FileInfo{&pageInfo{name: "ab"}, &pageInfo{name: "c"}})
	if cache.VerifierFor("folder", []os.FileInfo{&pageInfo{name: "a"}, &pageInfo{name: "bc"}}) == key {
		t.Fatal("ambiguous verifier")
	}
}
