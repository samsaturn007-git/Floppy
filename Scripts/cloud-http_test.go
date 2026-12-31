package fshttp

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestFloppySavePauses(t *testing.T) {
	prior := writeHolds
	defer func() { writeHolds = prior }()
	for _, status := range []int{401, 403, 507, 429, 503} {
		t.Run(fmt.Sprint(status), func(t *testing.T) {
			dir := t.TempDir()
			grants := `{"a":"grant1","b":"grant2"}`
			writeHolds = loadSaveHolds(dir, grants)
			ctx, finish, err := FloppySave(context.Background(), "a")
			if err != nil {
				t.Fatal(err)
			}
			req, _ := http.NewRequestWithContext(ctx, "PUT", "https://server.example/item", nil)
			resp := &http.Response{StatusCode: status, Header: http.Header{"Retry-After": []string{"120"}}}
			floppyHTTPResult(req, resp, nil)
			finish(errors.New("write refused"))
			state, err := os.Stat(filepath.Join(dir, "PendingSaveHolds.json"))
			if err != nil || state.Mode().Perm() != 0600 {
				t.Fatal("missing private state")
			}
			writeHolds = loadSaveHolds(dir, grants)
			if _, _, err = FloppySave(context.Background(), "a"); err == nil {
				t.Fatal("replayed blocked save")
			}
			if _, _, err = FloppySave(context.Background(), "b"); err != nil {
				t.Fatal("unrelated account blocked")
			}
			if current, released := FloppyHolds("b"); released || current["a"] != status {
				t.Fatal("unrelated retry released a hold")
			}
			if status == 401 {
				if _, released := FloppyHolds("a"); released {
					t.Fatal("retry bypassed sign-in")
				}
				writeHolds = loadSaveHolds(dir, `{"a":"renewed","b":"grant2"}`)
			} else if status == 429 || status == 503 {
				if _, released := FloppyHolds("a"); released {
					t.Fatal("retry ignored deadline")
				}
				hold := writeHolds.byAccount["a"]
				if time.Until(hold.Until) < 115*time.Second {
					t.Fatal("lost server deadline")
				}
				hold.Until = time.Now().Add(-time.Second)
				writeHolds.byAccount["a"] = hold
				if _, released := FloppyHolds(""); !released {
					t.Fatal("missed deadline")
				}
			} else if _, released := FloppyHolds("a"); !released {
				t.Fatal("missed explicit retry")
			}
			if _, _, err = FloppySave(context.Background(), "a"); err != nil {
				t.Fatal("stuck after recovery")
			}
		})
	}
	writeHolds = loadSaveHolds(t.TempDir(), `{"a":"grant1"}`)
	ctx, finish, _ := FloppySave(context.Background(), "a")
	req, _ := http.NewRequestWithContext(ctx, "PUT", "https://server.example/item", nil)
	floppyHTTPResult(req, &http.Response{StatusCode: 401}, nil)
	finish(nil)
	if issues, _ := FloppyHolds(""); len(issues) != 0 {
		t.Fatal("automatic refresh falsely triggered sign-in")
	}
	_, finish, _ = FloppySave(context.Background(), "a")
	finish(fmt.Errorf("provider: %w", ErrFloppySignIn))
	if issues, _ := FloppyHolds(""); issues["a"] != 401 {
		t.Fatal("lost invalid_grant")
	}
}

func TestFloppySaveRangeChecks(t *testing.T) {
	prev := floppyAccounts
	floppyAccounts = map[string]string{"Files": "one"}
	defer func() { floppyAccounts = prev }()
	for _, tc := range []struct {
		status     int
		value, tag string
		size       int64
		ok         bool
	}{
		{206, "bytes 32-63/100", "v1", 32, true},
		{206, "bytes 32-63/100", "v1", -1, true},
		{206, "bytes 32-63/100", "v2", 32, false},
		{206, "bytes 32-63/100", "v1", 64, false},
		{206, "bytes 32-63/200", "v1", 32, false},
		{206, "bytes 0-31/100", "v1", 32, false},
		{200, "", "v1", 100, false},
	} {
		ctx := FloppyRange(context.Background(), "Files/movie", 32, 63, 100, "v1")
		req, _ := http.NewRequestWithContext(ctx, "GET", "https://server.example/item", nil)
		req.Header.Set("Range", "bytes=32-63")
		resp := &http.Response{StatusCode: tc.status, ContentLength: tc.size, Header: http.Header{}}
		resp.Header.Set("Content-Range", tc.value)
		resp.Header.Set("ETag", tc.tag)
		err := floppyValidateRange(req, resp)
		if (err == nil) != tc.ok || FloppyRangeFailures(false)["one"] == tc.ok || FloppyRangeBlocked("Files/movie") == tc.ok || FloppyRangeBlocked("Files/other") {
			t.Fatal(tc, err)
		}
		FloppyRangeFailures(true)
	}
}
