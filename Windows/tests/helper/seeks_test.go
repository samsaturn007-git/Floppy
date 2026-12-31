package fshttp

import (
	"context"
	"fmt"
	"io"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"sort"
	"sync/atomic"
	"testing"
	"time"
)

// A deterministic virtual object exercises random offsets without storing a giant file.
// Lengths here measure payload bytes. This test does not decode or play a video.
func TestWindowsRangeSeeks(t *testing.T) {
	const total int64 = 20_000_000_000
	const block int64 = 1024 * 1024
	var wire atomic.Int64
	const tag = `"fixture-v1"`
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var start, end int64
		if _, err := fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-%d", &start, &end); err != nil || start < 0 || end >= total || end-start+1 != block {
			http.Error(w, "invalid range", 416)
			return
		}
		time.Sleep(40 * time.Millisecond)
		if r.URL.Path == "/unsupported" {
			w.Header().Set("Content-Length", fmt.Sprint(total))
			w.WriteHeader(http.StatusOK)
			w.(http.Flusher).Flush()
			<-r.Context().Done()
			return
		}
		buf := make([]byte, block)
		for i := range buf {
			buf[i] = byte((start + int64(i)) % 251)
		}
		w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, end, total))
		w.Header().Set("Content-Length", fmt.Sprint(block))
		w.Header().Set("ETag", tag)
		w.WriteHeader(http.StatusPartialContent)
		time.Sleep(time.Duration(block * 8 * int64(time.Second) / 100_000_000))
		n, _ := w.Write(buf)
		wire.Add(int64(n))
	}))
	defer server.Close()
	client := server.Client()
	client.Timeout = 5 * time.Second
	rng := rand.New(rand.NewPCG(17, 29))
	times := make([]time.Duration, 100)
	for i := range 101 {
		start := rng.Int64N(total - block)
		end := start + block - 1
		url := server.URL + "/movie"
		if i == 100 {
			url = server.URL + "/unsupported"
		}
		ctx := FloppyRange(context.Background(), "Fixture/movie", start, end, total, tag)
		req, err := http.NewRequestWithContext(ctx, "GET", url, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", start, end))
		before := time.Now()
		resp, err := client.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		err = floppyValidateRange(req, resp)
		if i == 100 {
			resp.Body.Close()
			if err == nil {
				t.Fatal("full response accepted without consent")
			}
			break
		}
		if err != nil {
			resp.Body.Close()
			t.Fatal(err)
		}
		data, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		times[i] = time.Since(before)
		if err != nil || int64(len(data)) != block {
			t.Fatal("short range", err)
		}
		for k, b := range data {
			if b != byte((start+int64(k))%251) {
				t.Fatal("changed range")
			}
		}
	}
	if wire.Load() != 100*block {
		t.Fatal("unexpected payload", wire.Load())
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	t.Logf("20 GB virtual object · 100 reads p95 %s · payload %d · no disk staging · 200 response blocked", times[94], wire.Load())
}
