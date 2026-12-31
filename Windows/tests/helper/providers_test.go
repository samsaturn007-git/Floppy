package archive

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"testing"
)

func TestWindowsNewProviders(t *testing.T) {
	for _, scenario := range []string{"pcloud-uncertain", "pcloud-interrupted", "pcloud-rename", "drime-commit", "drime-expired", "drime-lost-part"} {
		t.Run(scenario, func(t *testing.T) {
			dir := t.TempDir()
			data := bytes.Repeat([]byte{40, 44, 97, 58}, int(2*MiB+71))
			src, err := os.Create(filepath.Join(dir, "source"))
			if err != nil {
				t.Fatal(err)
			}
			defer src.Close()
			if _, err = src.Write(data); err != nil {
				t.Fatal(err)
			}
			digest := fmt.Sprintf("%x", sha256.Sum256(data))
			publishes, creates := 0, 0
			uploaded := map[int]int{}
			visible := false
			lost := errors.New("lost acknowledgement")
			api := &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
				switch r.URL.Path {
				case "/uploadfile":
					q := r.URL.Query()
					if r.Method != "PUT" || r.URL.Host != "eapi.pcloud.com" || q.Get("renameifexists") != "1" || q.Get("nopartial") != "1" || q.Get("folderid") != "10" || q.Get("filename") != "draft.txt" {
						t.Fatal("unfenced create")
					}
					if scenario == "pcloud-interrupted" {
						creates++
						if creates == 1 {
							io.CopyN(io.Discard, r.Body, 123)
							return nil, lost
						}
						if creates > 2 {
							t.Fatal("unbounded retry")
						}
					}
					b, err := io.ReadAll(r.Body)
					if err != nil || !bytes.Equal(b, data) {
						t.Fatal("incorrect body")
					}
					publishes++
					if scenario == "pcloud-interrupted" {
						return response(200, map[string]any{"result": 0, "metadata": []any{map[string]any{"fileid": 23, "parentfolderid": 10, "size": len(data), "name": "draft.txt"}}}), nil
					}
					if scenario == "pcloud-rename" {
						return response(200, map[string]any{"result": 0, "metadata": []any{map[string]any{"fileid": 23, "parentfolderid": 10, "size": len(data), "name": "draft (1).txt"}}}), nil
					}
					return nil, lost
				case "/api/v1/s3/multipart/create":
					creates++
					return response(200, map[string]any{"key": "folder/item", "uploadId": fmt.Sprint("private-session-", creates)}), nil
				case "/api/v1/s3/multipart/batch-sign-part-urls":
					var req struct {
						PartNumbers []int
						UploadID    string
					}
					if json.NewDecoder(r.Body).Decode(&req) != nil || len(req.PartNumbers) != 1 {
						t.Fatal("invalid sign request")
					}
					n := req.PartNumbers[0]
					if n == 2 && scenario == "drime-expired" && creates == 1 {
						return response(410, nil), nil
					}
					return response(200, map[string]any{"urls": []any{map[string]any{"url": fmt.Sprint("https://storage.example/", n), "partNumber": n}}}), nil
				case "/api/v1/s3/multipart/complete":
					var req struct {
						Parts []struct {
							ETag       string
							PartNumber int
						}
					}
					if json.NewDecoder(r.Body).Decode(&req) != nil || len(req.Parts) != 2 || req.Parts[0].ETag != "tag1" || req.Parts[1].PartNumber != 2 {
						t.Fatal("invalid parts")
					}
					return response(200, map[string]string{"location": "storage"}), nil
				case "/api/v1/s3/entries":
					publishes++
					if scenario == "drime-commit" {
						return nil, lost
					}
					return response(200, map[string]any{"fileEntry": map[string]any{"name": "draft.txt", "parent_id": 10, "id": 1, "file_size": len(data)}}), nil
				default:
					t.Fatalf("unexpected endpoint %q", r.URL.Path)
					return nil, lost
				}
			})}
			storage := &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
				if r.URL.Host != "storage.example" || r.Header.Get("Authorization") != "" || r.Method != "PUT" {
					t.Fatal("unexpected storage credentials")
				}
				n := 1
				if r.URL.Path == "/2" {
					n = 2
				}
				uploaded[n]++
				b, err := io.ReadAll(r.Body)
				if err != nil || !bytes.Equal(b, data[int64(n-1)*8*MiB:min(int64(len(data)), int64(n)*8*MiB)]) {
					t.Fatal("wrong part")
				}
				if scenario == "drime-lost-part" && n == 2 && uploaded[n] == 1 {
					return nil, lost
				}
				res := response(200, nil)
				res.Header.Set("ETag", fmt.Sprint("tag", n))
				return res, nil
			})}
			kind, base := "drime", "https://app.drime.cloud/api/v1"
			if scenario[:6] == "pcloud" {
				kind, base = "pcloud", "https://eapi.pcloud.com"
			}
			state := filepath.Join(dir, "state")
			send := func() error {
				job := Upload{File: src, State: state, Binding: "account/authorized/file", Secret: "private-test-secret", Size: int64(len(data)),
					Present: func() (bool, error) { return visible, nil }, Target: Target{Kind: kind, Client: api, Unsigned: storage, Name: "draft.txt", Parent: "10", URL: base}}
				return job.Run(context.Background(), digest)
			}
			err = send()
			if scenario == "drime-expired" {
				if err != nil || creates != 2 || publishes != 1 || uploaded[1] != 2 {
					t.Fatal(err, creates, publishes, uploaded)
				}
				return
			}
			if err == nil {
				t.Fatal("accepted uncertain result")
			}
			token, err := os.ReadFile(state)
			if err != nil || bytes.Contains(token, []byte("private-session")) {
				t.Fatal("invalid checkpoint")
			}
			if scenario == "pcloud-interrupted" {
				if err := send(); err != nil || creates != 2 || publishes != 1 {
					t.Fatal(err, creates, publishes)
				}
				return
			}
			if scenario == "drime-lost-part" {
				if err := send(); err != nil || publishes != 1 || uploaded[1] != 1 || uploaded[2] != 2 {
					t.Fatal(err, publishes, uploaded)
				}
				return
			}
			if err := send(); err == nil || publishes != 1 {
				t.Fatal("repeated a publish")
			}
			visible = true
			if err := send(); err != nil || publishes != 1 {
				t.Fatal(err, publishes)
			}
		})
	}
}
