package archive

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestMissingSessionAndLostCommit(t *testing.T) {
	for _, kind := range []string{"drive", "onedrive", "box", "nextcloud", "dropbox", "webdav"} {
		t.Run(kind, func(t *testing.T) {
			dir := t.TempDir()
			file, err := os.CreateTemp(dir, "source")
			if err != nil {
				t.Fatal(err)
			}
			defer file.Close()
			data := []byte("reviewed original")
			if _, err = file.Write(data); err != nil {
				t.Fatal(err)
			}
			digest := fmt.Sprintf("%x", sha256.Sum256(data))
			client := &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
				t.Fatal("created a new upload without review")
				return nil, invalid
			})}
			checks := 0
			found := false
			job := Upload{Target: Target{Kind: kind, Client: client, Name: "item", URL: "https://server.example/item"}, File: file, State: filepath.Join(dir, "session"), Size: int64(len(data)), Binding: "original job", Secret: "only-for-fixture-tests", ContinueOnly: true, Present: func() (bool, error) { checks++; return found, nil }}
			fresh := job
			if fresh.Run(context.Background(), strings.Repeat("0", 64)) == nil || checks != 0 {
				t.Fatal("accepted changed file")
			}
			fresh = job
			if !errors.Is(fresh.Run(context.Background(), digest), refused) || checks != 1 {
				t.Fatal("missing session silently restarted")
			}
			found = true
			fresh = job
			if err := fresh.Run(context.Background(), digest); err != nil || checks != 2 || fresh.Offset != job.Size {
				t.Fatal("missed committed object", err)
			}
			fresh = job
			found = false
			fresh.ContinueOnly = false
			if err := fresh.Run(context.Background(), digest); !errors.Is(err, refused) {
				t.Fatal("replayed disappeared commit", err)
			}
		})
	}
}

func TestSmallCreates(t *testing.T) {
	for _, kind := range []string{"box", "webdav", "nextcloud"} {
		t.Run(kind, func(t *testing.T) {
			dir := t.TempDir()
			file, err := os.CreateTemp(dir, "source")
			if err != nil {
				t.Fatal(err)
			}
			defer file.Close()
			data := []byte("tiny upload")
			if _, err = file.Write(data); err != nil {
				t.Fatal(err)
			}
			digest := fmt.Sprintf("%x", sha256.Sum256(data))
			code := 201
			client := &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
				defer r.Body.Close()
				var body []byte
				if kind == "box" {
					if r.Method != "POST" || r.URL.String() != boxBase+"content" {
						t.Fatal("used an update endpoint")
					}
					parts, err := r.MultipartReader()
					if err != nil {
						t.Fatal(err)
					}
					meta, err := parts.NextPart()
					if err != nil || meta.FormName() != "attributes" {
						t.Fatal("missing attributes")
					}
					attrs, _ := io.ReadAll(meta)
					if !bytes.Contains(attrs, []byte("Café.bin")) || !bytes.Contains(attrs, []byte("parent-id")) {
						t.Fatal("wrong target")
					}
					upload, err := parts.NextPart()
					if err != nil || upload.FormName() != "file" {
						t.Fatal("missing file")
					}
					body, err = io.ReadAll(upload)
					if err != nil {
						t.Fatal(err)
					}
				} else {
					if r.Method != "PUT" || r.Header.Get("If-None-Match") != "*" {
						t.Fatal("unconditional write")
					}
					body, _ = io.ReadAll(r.Body)
				}
				if !bytes.Equal(data, body) {
					t.Fatal("damaged content")
				}
				return response(code, nil), nil
			})}
			job := Upload{Target: Target{Kind: kind, Client: client, Name: "Café.bin", Parent: "parent-id", URL: "https://server.example/item"}, File: file, State: filepath.Join(dir, "session"), Size: int64(len(data)), Binding: "original job", Secret: "only-for-fixture-tests", Present: func() (bool, error) { return false, nil }}
			for _, code = range []int{409, 412, 201} {
				fresh := job
				err := fresh.Run(context.Background(), digest)
				if (err == nil) != (code == 201) {
					t.Fatal("unexpected creation result", code, err)
				}
			}
		})
	}
}

func TestRejectInvalidRanges(t *testing.T) {
	job := Upload{Target: Target{Kind: "drive"}, Size: 1024}
	for _, raw := range []string{"bytes=0-1024", "bytes=2-400", "bytes=0--1", "bytes=0-1023", "bytes=0-20,40-100"} {
		_, err := job.nextRange(reply{code: 308, header: http.Header{"Range": []string{raw}}})
		if err == nil {
			t.Fatal("accepted invalid server range", raw)
		}
	}
	job.Kind = "onedrive"
	for _, ranges := range [][]string{{"1024-"}, {"0-7", "10-"}, {"-1-"}, {"100-99"}, {}} {
		_, err := job.nextRange(reply{code: 202, body: encode(map[string]any{"nextExpectedRanges": ranges})})
		if err == nil {
			t.Fatal("accepted invalid server range", ranges)
		}
	}
}
