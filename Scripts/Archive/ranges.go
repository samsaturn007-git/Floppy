package archive

import (
	"context"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"strings"
)

const googleAPI = "https://www.googleapis.com"

func (u *Upload) openRange(ctx context.Context) error {
	if u.Kind == "drive" {
		if u.Object == "" {
			r, err := u.json(ctx, "GET", googleAPI+"/drive/v3/files/generateIds?count=1&space=drive", nil, nil)
			if err != nil {
				return err
			}
			var ids struct{ IDs []string }
			if r.decode(&ids) != nil || len(ids.IDs) != 1 || ids.IDs[0] == "" {
				return invalid
			}
			u.Object = ids.IDs[0]
			if err = u.save(0); err != nil {
				return err
			}
		}
		r, err := u.json(ctx, "POST", googleAPI+"/upload/drive/v3/files?uploadType=resumable&fields=id,size",
			headers{"X-Upload-Content-Length": strconv.FormatInt(u.Size, 10), "X-Upload-Content-Type": "application/octet-stream"},
			map[string]any{"id": u.Object, "parents": []string{u.Parent}, "name": u.Name})
		if err != nil {
			return err
		}
		if !r.success() {
			return refused
		}
		u.Session = r.header.Get("Location")
	} else {
		r, err := u.json(ctx, "POST", u.URL, nil, map[string]any{"item": map[string]string{"@microsoft.graph.conflictBehavior": "fail", "name": u.Name}})
		if err != nil {
			return err
		}
		var data struct{ UploadURL string }
		if r.decode(&data) != nil {
			return invalid
		}
		u.Session = data.UploadURL
	}
	if u.Session == "" {
		return invalid
	}
	return u.save(0)
}

func (u *Upload) nextRange(r reply) (int64, error) {
	if r.code == 404 || r.code == 410 {
		return 0, expired
	}
	if u.Kind == "drive" {
		if r.code == 200 || r.code == 201 {
			var meta struct{ ID string }
			if r.decode(&meta) != nil || meta.ID != u.Object {
				return 0, invalid
			}
			return u.Size, nil
		}
		if r.code != 308 {
			return 0, refused
		}
		raw := r.header.Get("Range")
		if raw == "" {
			return 0, nil
		}
		n, ok := strings.CutPrefix(raw, "bytes=0-")
		if !ok {
			return 0, invalid
		}
		end, err := strconv.ParseInt(n, 10, 64)
		if err != nil || end < 0 || end >= u.Size-1 {
			return 0, invalid
		}
		return end + 1, nil
	}
	var response struct {
		NextExpectedRanges []string
		ID                 string
	}
	if r.decode(&response) != nil {
		return 0, refused
	}
	if r.code != http.StatusAccepted && response.ID != "" {
		return u.Size, nil
	}
	if len(response.NextExpectedRanges) != 1 {
		return 0, invalid
	}
	a, b, ok := strings.Cut(response.NextExpectedRanges[0], "-")
	if !ok || (b != "" && b != strconv.FormatInt(u.Size-1, 10)) {
		return 0, invalid
	}
	pos, err := strconv.ParseInt(a, 10, 64)
	if err != nil || pos < 0 || pos >= u.Size {
		return 0, invalid
	}
	return pos, nil
}
func (u *Upload) ranged(ctx context.Context) error {
	resume := u.Session != ""
	if !resume {
		if err := u.openRange(ctx); err != nil {
			return err
		}
	}
	client := u.Client
	uri, err := url.Parse(u.Session)
	if err != nil || uri.Scheme != "https" {
		return invalid
	}
	if u.Kind == "onedrive" {
		// Upload URLs are preauthorized. Never send the Graph bearer token.
		client = u.Unsigned
	} else if uri.Host != "www.googleapis.com" && uri.Host != "content.googleapis.com" {
		return invalid
	}
	if resume {
		method, h := "GET", headers{}
		if u.Kind == "drive" {
			method = "PUT"
			h["Content-Range"] = fmt.Sprintf("bytes */%d", u.Size)
		}
		r, err := u.request(ctx, method, u.Session, client, h, nil, 0)
		if err != nil {
			return err
		}
		at, err := u.nextRange(r)
		if err != nil {
			return err
		}
		if err = u.save(at); err != nil {
			return err
		}
	}
	// 10 MiB is divisible by both Drive's 256 KiB and Graph's 320 KiB.
	for u.Offset < u.Size {
		at := u.Offset
		n := min(10*MiB, u.Size-at)
		r, err := u.request(ctx, "PUT", u.Session, client, headers{"Content-Type": "application/octet-stream", "Content-Range": u.contentRange(at, n)}, u.section(at, n), n)
		if err != nil {
			return err
		}
		next, err := u.nextRange(r)
		if err != nil {
			return err
		}
		if next <= at || next > at+n {
			return invalid
		}
		if err = u.save(next); err != nil {
			return err
		}
	}
	return nil
}
