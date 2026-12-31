package archive

import (
	"context"
	"fmt"
	"io"
	"net/url"
	"path"
	"strconv"
	"strings"
	"sync"
)

// Stop new reads before deciding whether a failed attempt could have committed.
type pcloudBody struct {
	source io.Reader
	mu     sync.Mutex
	bytes  int64
	closed bool
}

func (b *pcloudBody) Read(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.closed {
		return 0, io.ErrClosedPipe
	}
	n, err := b.source.Read(p)
	b.bytes += int64(n)
	return n, err
}
func (b *pcloudBody) Close() error { b.mu.Lock(); defer b.mu.Unlock(); b.closed = true; return nil }

// A final publish is fenced on disk before sending it. If its outcome is
// ambiguous, Run checks the exact name and the app re-reads every byte.
// A same-name conflict never authorizes an overwrite.
func (u *Upload) pcloud(ctx context.Context) error {
	if u.Finalizing || (u.URL != "https://api.pcloud.com" && u.URL != "https://eapi.pcloud.com") {
		return refused
	}
	if _, err := strconv.ParseUint(u.Parent, 10, 64); err != nil {
		return invalid
	}
	q := url.Values{"filename": {u.Name}, "folderid": {u.Parent}, "nopartial": {"1"}, "renameifexists": {"1"}}
	u.Finalizing = true
	if err := u.save(0); err != nil {
		return err
	}
	body := &pcloudBody{source: u.section(0, u.Size)}
	r, err := u.request(ctx, "PUT", u.URL+"/uploadfile?"+q.Encode(), u.Client, headers{"Content-Type": "application/octet-stream"}, body, u.Size)
	body.Close()
	if err != nil {
		// With nopartial and an exact Content-Length a failed request that
		// never consumed the body cannot have stored the complete object.
		if body.bytes < u.Size {
			u.Finalizing = false
			if saveErr := u.save(0); saveErr != nil {
				return saveErr
			}
		}
		return err
	}
	if r.code == 429 || r.code == 401 || r.code == 403 {
		u.Finalizing = false
		if err := u.save(0); err != nil {
			return err
		}
		return refused
	}
	var res struct {
		Result   *int
		Metadata []struct {
			Name           string
			Size           int64
			FileID         int64
			ParentFolderID int64
		}
	}
	if r.decode(&res) != nil || res.Result == nil || *res.Result != 0 || len(res.Metadata) != 1 {
		return invalid
	}
	item := res.Metadata[0]
	if item.Name != u.Name || item.Size != u.Size || item.FileID <= 0 || strconv.FormatInt(item.ParentFolderID, 10) != u.Parent {
		return refused
	}
	return nil
}
func (u *Upload) drime(ctx context.Context) error {
	if u.Finalizing || u.URL != "https://app.drime.cloud/api/v1" {
		return refused
	}
	parent, err := strconv.ParseInt(u.Parent, 10, 64)
	if err != nil || parent <= 0 {
		return invalid
	}
	ext := strings.TrimPrefix(path.Ext(u.Name), ".")
	if ext == "" {
		ext = "bin"
	}
	post := func(endpoint string, body any) (reply, error) {
		return u.json(ctx, "POST", u.URL+endpoint, headers{"Accept": "application/json"}, body)
	}
	if u.Session == "" {
		msg := map[string]any{"filename": u.Name, "relativePath": u.Name, "parentId": parent, "mime": "application/octet-stream", "extension": ext, "size": u.Size}
		if u.User != "" {
			msg["workspaceId"] = u.User
		}
		r, err := post("/s3/multipart/create", msg)
		if err != nil {
			return err
		}
		var res struct{ UploadID, Key string }
		if r.decode(&res) != nil || res.UploadID == "" || res.Key == "" || path.Base(res.Key) == "." || path.Base(res.Key) == "/" {
			return invalid
		}
		u.Session = res.UploadID
		u.Object = res.Key
		u.Part = max(8*MiB, ((u.Size-1)/(1024*MiB)+1)*MiB)
		if u.Part > 5*1024*MiB {
			return invalid
		}
		if err := u.save(0); err != nil {
			return err
		}
	}
	if u.Part <= 0 || u.Object == "" || len(u.Tags) > 1024 || u.Offset != min(int64(len(u.Tags))*u.Part, u.Size) {
		return invalid
	}
	for u.Offset < u.Size {
		part := len(u.Tags) + 1
		n := min(u.Part, u.Size-u.Offset)
		signed, err := post("/s3/multipart/batch-sign-part-urls", map[string]any{"uploadId": u.Session, "key": u.Object, "partNumbers": []int{part}})
		if err != nil {
			return err
		}
		if signed.code == 404 || signed.code == 410 {
			return expired
		}
		var res struct {
			URLs []struct {
				URL        string
				PartNumber int
			}
		}
		if signed.decode(&res) != nil || len(res.URLs) != 1 || res.URLs[0].PartNumber != part {
			return invalid
		}
		uploaded, err := u.request(ctx, "PUT", res.URLs[0].URL, u.Unsigned, headers{"Content-Type": "application/octet-stream"}, u.section(u.Offset, n), n)
		if err != nil {
			return err
		}
		if uploaded.code == 404 || uploaded.code == 410 {
			return expired
		}
		etag := uploaded.header.Get("ETag")
		if !uploaded.success() || etag == "" || len(etag) > 96 || strings.ContainsAny(etag, "\n\r") {
			return invalid
		}
		u.Tags = append(u.Tags, etag)
		if err := u.save(u.Offset + n); err != nil {
			return err
		}
	}
	if !u.PartsDone {
		parts := make([]map[string]any, len(u.Tags))
		for i, tag := range u.Tags {
			parts[i] = map[string]any{"PartNumber": i + 1, "ETag": tag}
		}
		done, err := post("/s3/multipart/complete", map[string]any{"uploadId": u.Session, "key": u.Object, "parts": parts})
		if err != nil {
			return err
		}
		if done.code == 404 || done.code == 410 {
			return expired
		}
		if !done.success() {
			return invalid
		}
		u.PartsDone = true
		if err := u.save(u.Size); err != nil {
			return err
		}
	}
	u.Finalizing = true
	if err := u.save(u.Size); err != nil {
		return err
	}
	entry := map[string]any{"clientName": u.Name, "filename": path.Base(u.Object), "clientExtension": ext, "clientMime": "application/octet-stream", "size": u.Size, "parentId": parent, "relativePath": u.Name}
	if u.User != "" {
		entry["workspaceId"] = u.User
	}
	response, err := post("/s3/entries", entry)
	if err != nil {
		return err
	}
	var final struct {
		FileEntry struct {
			ID     int64
			Name   string
			Size   int64 `json:"file_size"`
			Parent int64 `json:"parent_id"`
		}
	}
	if response.decode(&final) != nil || final.FileEntry.ID <= 0 || final.FileEntry.Name != u.Name || final.FileEntry.Size != u.Size || final.FileEntry.Parent != parent {
		return refused
	}
	u.Object = fmt.Sprint(final.FileEntry.ID)
	return nil
}
