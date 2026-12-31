package archive

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestRemovalApproval(t *testing.T) {
	for _, kind := range []string{"nextcloud", "webdav", "drive", "onedrive", "box", "dropbox"} {
		t.Run(kind, func(t *testing.T) {
			rev, shared, folder, status, calls := "v1", false, false, 204, 0
			honorsCondition := true
			target := Target{Kind: kind, Name: "doc", User: "user", Parent: "dir", URL: "https://example.invalid/drives/user/root:/dir/doc"}
			method, action := "DELETE", "delete"
			switch kind {
			case "drive":
				method, action = "PATCH", "trash"
			case "onedrive":
				action = "trash"
			case "dropbox":
				method, action = "POST", "trash"
			}
			target.Client = &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
				if r.Method == "HEAD" {
					if kind != "webdav" || r.Header.Get("If-Match") == "" {
						t.Fatal("bad capability probe")
					}
					if honorsCondition {
						return response(412, ""), nil
					}
					return response(200, ""), nil
				}
				if r.Method == method && !strings.HasSuffix(r.URL.Path, "get_metadata") {
					calls++
					if kind == "dropbox" {
						var body map[string]string
						if json.NewDecoder(r.Body).Decode(&body) != nil || body["path"] != "id" || body["parent_rev"] != "v1" || !strings.HasSuffix(r.URL.Path, "delete_v2") {
							t.Fatal("missing revision guard")
						}
					} else if r.Header.Get("If-Match") != "\"v1\"" {
						t.Fatal("missing condition")
					}
					if kind == "drive" {
						var body map[string]bool
						if json.NewDecoder(r.Body).Decode(&body) != nil || !body["trashed"] {
							t.Fatal("trash only")
						}
					}
					if status == 0 {
						return nil, io.ErrUnexpectedEOF
					}
					return response(status, ""), nil
				}
				tag := "\"" + rev + "\""
				if rev == "*" || strings.HasPrefix(rev, "W/") {
					tag = rev
				}
				data := map[string]any{"id": "id", "name": "doc", "size": 7, "etag": tag}
				switch kind {
				case "webdav", "nextcloud":
					if r.Header.Get("Depth") != "0" || r.Method != "PROPFIND" {
						t.Fatal("unexpected DAV query")
					}
					collection, perms := "", "RD"
					if folder {
						collection = "<collection/>"
					}
					if shared {
						perms += "S"
					}
					return response(207, fmt.Sprintf(`<multistatus><response><propstat><status>HTTP/1.1 200 OK</status><prop><resourcetype>%s</resourcetype><getcontentlength>7</getcontentlength><getetag>%s</getetag><fileid>2</fileid><owner-id>user</owner-id><permissions>%s</permissions></prop></propstat></response></multistatus>`, collection, tag, perms)), nil
				case "box":
					data["owned_by"] = map[string]string{"id": "user"}
					data["parent"] = map[string]string{"id": "dir"}
					data["item_status"] = "active"
					if shared {
						data["shared_link"] = "link"
					}
				case "drive":
					data["size"] = "7"
					data["ownedByMe"] = true
					data["parents"] = []string{"dir"}
					data["shared"] = shared
					data["capabilities"] = map[string]bool{"canTrash": true}
					resp := response(200, data)
					resp.Header.Set("ETag", tag)
					return resp, nil
				case "dropbox":
					data[".tag"] = "file"
					data["rev"] = rev
					if shared {
						data["sharing_info"] = struct{}{}
					}
					if folder {
						data[".tag"] = "folder"
					}
				case "onedrive":
					data["parentReference"] = map[string]string{"driveId": "user"}
					data["file"] = struct{}{}
					if shared {
						data["shared"] = struct{}{}
					}
					if folder {
						data["folder"] = struct{}{}
					}
				}
				return response(200, data), nil
			})}
			run := func(name, a, fp string) (CleanupReview, error) {
				return target.Cleanup(context.Background(), "user", name, "id", a, fp)
			}
			first, err := run("dir/doc", "review", "")
			if err != nil || first.Action != action || first.Size != 7 || len(first.Fingerprint) != 64 || len(first.Object) != 64 || calls != 0 {
				t.Fatalf("invalid review %+v %v", first, err)
			}
			for _, r := range []string{"v2", "*", `W/"weak"`} {
				rev = r
				if _, err = run("dir/doc", action, first.Fingerprint); err == nil {
					t.Fatal("stale approval")
				}
				if r != "v2" {
					if result, _ := run("dir/doc", "review", ""); result.Action != "" {
						t.Fatal("unsafe version")
					}
				}
			}
			rev = "v1"
			if kind == "webdav" {
				honorsCondition = false
				if result, _ := run("dir/doc", "review", ""); result.Action != "" {
					t.Fatal("ignored condition")
				}
				honorsCondition = true
			}
			if kind != "webdav" {
				shared = true
				if result, _ := run("dir/doc", "review", ""); result.Action != "" {
					t.Fatal("shared file")
				}
				shared = false
			}
			if kind != "drive" && kind != "box" {
				folder = true
				if result, _ := run("dir/doc", "review", ""); result.Action != "" {
					t.Fatal("folder")
				}
				folder = false
			}
			for _, input := range [][3]string{{"dir/doc", action, ""}, {"dir/other", action, first.Fingerprint}, {"dir/doc", "force", first.Fingerprint}} {
				if _, err = run(input[0], input[1], input[2]); err == nil {
					t.Fatal("invalid approval")
				}
			}
			if calls != 0 {
				t.Fatal("write before approval")
			}
			for i, code := range []int{412, 0, 204} {
				status = code
				result, err := run("dir/doc", action, first.Fingerprint)
				if (err == nil) != (code == 204) || calls != i+1 || (err == nil && result != first) {
					t.Fatal("unexpected result or retry", code, calls, err)
				}
			}
		})
	}
}
