package oauthutil

import (
	"io"
	"net/http"
	"testing"
	"time"
)

// Exercise the actual callback listener without an OAuth exchange. Stop as soon
// as the authorization code is received, as the production helper does.
func TestFloppyCallback(t *testing.T) {
	templateString = DefaultAuthResponseTemplate
	for _, valid := range []bool{true, false} {
		s := newAuthServer(&Options{}, "127.0.0.1:0", "fixture", "")
		if err := s.Init(); err != nil {
			t.Fatal(err)
		}
		url := "http://" + s.listener.Addr().String() + "/?code=example&state=fixture"
		want := http.StatusOK
		if !valid {
			url += "-other"
			want = http.StatusBadRequest
		}
		// Hold the handler just after it has queued the result. HTTP flushes
		// the buffered page on return. Simulate the receiver getting CPU first.
		handler := s.server.Handler
		s.server.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			handler.ServeHTTP(w, r)
			time.Sleep(5 * time.Millisecond)
		})
		go s.Serve()
		done := make(chan *AuthResult, 1)
		go func() {
			select {
			case result := <-s.result:
				s.Stop()
				done <- result
			case <-time.After(5 * time.Second):
				s.Stop()
				done <- nil
			}
		}()
		client := &http.Client{Timeout: 5 * time.Second}
		resp, err := client.Get(url)
		if err != nil {
			<-done
			t.Fatal(err)
		}
		body, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		result := <-done
		if err != nil || resp.StatusCode != want || len(body) == 0 || result == nil || result.OK != valid {
			t.Fatalf("incomplete callback or wrong result, valid=%v status=%v bytes=%d error=%v", valid, resp.StatusCode, len(body), err)
		}
	}
}
