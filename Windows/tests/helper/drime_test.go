package drime

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/rclone/rclone/lib/rest"
)

type drimeFixture func(*http.Request) (*http.Response, error)

func (fn drimeFixture) RoundTrip(req *http.Request) (*http.Response, error) { return fn(req) }
func drimeReply(body string) *http.Response {
	return &http.Response{StatusCode: http.StatusOK, Header: http.Header{"Content-Type": []string{"application/json"}}, Body: io.NopCloser(strings.NewReader(body))}
}

func TestWindowsDrimeWorkspaceAndPagination(t *testing.T) {
	ctx := context.Background()
	remote, err := NewFs(ctx, "fixture", "", configmap.Simple{"access_token": "fixture", "workspace_id": "91", "chunk_size": "8M", "list_chunk": "100"})
	if err != nil {
		t.Fatal(err)
	}
	f := remote.(*Fs)
	pages := 0
	identity := true
	signed := drimeFixture(func(r *http.Request) (*http.Response, error) {
		if r.Header.Get("Authorization") != "Bearer fixture" || r.Method != "GET" || r.URL.Host != "app.drime.cloud" {
			t.Fatal("wrong credentials or endpoint")
		}
		switch r.URL.Path {
		case "/api/v1/users/me":
			if !identity {
				return drimeReply("{}"), nil
			}
			return drimeReply("{\"user\":{\"id\":42}}"), nil
		case "/api/v1/user/space-usage":
			if r.URL.Query().Get("workspaceId") != "91" {
				t.Fatal("wrong quota scope")
			}
			return drimeReply("{\"used\":200,\"available\":1000}"), nil
		case "/api/v1/file-entries/1":
			if r.Header.Get("Range") != "bytes=7-9" {
				t.Fatal("wrong range")
			}
			return &http.Response{StatusCode: 206, Header: http.Header{"Content-Range": []string{"bytes 7-9/17"}}, Body: io.NopCloser(strings.NewReader("xyz"))}, nil
		case "/api/v1/drive/file-entries":
			pages++
			if r.URL.Query().Get("page") != "1" || r.URL.Query().Get("workspaceId") != "91" || r.URL.Query().Get("perPage") != "100" {
				t.Fatal("unbounded or unscoped listing")
			}
			rows := make([]map[string]any, 100)
			for i := range rows {
				rows[i] = map[string]any{"name": fmt.Sprintf("item-%d.txt", i), "file_name": fmt.Sprint("storage-", i), "id": i + 1, "file_size": 17, "url": fmt.Sprint("api/v1/file-entries/", i+1)}
			}
			out, _ := json.Marshal(map[string]any{"current_page": 1, "last_page": 3, "data": rows})
			return drimeReply(string(out)), nil
		default:
			t.Fatal(r.URL.Path)
		}
		return nil, errors.New("unexpected request")
	})
	plain := drimeFixture(func(r *http.Request) (*http.Response, error) {
		if r.Header.Get("Authorization") != "" {
			t.Fatal("credentials forwarded to unsigned resource")
		}
		return drimeReply("{}"), nil
	})
	client := &http.Client{Transport: floppyTransport{signed, plain, "fixture"}}
	f.srv = rest.NewClient(client).SetRoot(rootURL)
	if id, err := f.FloppyIdentity(ctx); err != nil || id != "42:91" {
		t.Fatalf("subject %q %v", id, err)
	}
	identity = false
	if _, err := f.FloppyIdentity(ctx); err == nil {
		t.Fatal("missing user accepted")
	}
	if owner, err := f.FloppyOwner(ctx); err != nil || owner != "Work" {
		t.Fatal(owner, err)
	}
	if usage, err := f.About(ctx); err != nil || *usage.Free != 800 {
		t.Fatal("incorrect space", err)
	}
	stop := errors.New("page boundary")
	err = f.Features().ListP(ctx, "", func(rows fs.DirEntries) error {
		if len(rows) != 100 || rows[0].(*Object).FloppyRevision() != "storage-0" {
			t.Fatal("incorrect page or storage revision")
		}
		src, err := rows[0].(*Object).Open(ctx, &fs.RangeOption{Start: 7, End: 9})
		if err != nil {
			t.Fatal(err)
		}
		data, err := io.ReadAll(src)
		src.Close()
		if err != nil || string(data) != "xyz" {
			t.Fatal("incorrect download", err)
		}
		return stop
	})
	if err != stop || pages != 1 {
		t.Fatal("pagination ignored callback", pages, err)
	}
	for _, url := range []string{"https://storage.example.net/item", "https://app.drime.cloud/oauth/authorize", "http://app.drime.cloud/api/v1/users/me", "https://app.drime.cloud.example.net/api/v1/users/me"} {
		r, _ := http.NewRequest("GET", url, nil)
		r.Header.Set("Authorization", "Bearer stale")
		res, err := client.Do(r)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
	}
}
