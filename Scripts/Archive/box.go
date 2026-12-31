package archive

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"io"
	"mime/multipart"
	"net/url"
	"strconv"
	"strings"
)

const boxBase = "https://upload.box.com/api/2.0/files/"

type part struct {
	ID     string `json:"part_id"`
	Offset int64  `json:"offset"`
	Size   int64  `json:"size"`
	SHA1   string `json:"sha1"`
}

func (u *Upload) smallBox(ctx context.Context) error {
	var prefix bytes.Buffer
	w := multipart.NewWriter(&prefix)
	attrs := map[string]any{"name": u.Name, "parent": map[string]string{"id": u.Parent}}
	if err := w.WriteField("attributes", string(encode(attrs))); err != nil {
		return err
	}
	if _, err := w.CreateFormFile("file", "upload.bin"); err != nil {
		return err
	}
	n := prefix.Len()
	if err := w.Close(); err != nil {
		return err
	}
	data := prefix.Bytes()
	reader := io.MultiReader(bytes.NewReader(data[:n]), u.section(0, u.Size), bytes.NewReader(data[n:]))
	r, err := u.request(ctx, "POST", boxBase+"content", u.Client, headers{"Content-Type": w.FormDataContentType()}, reader, u.Size+int64(len(data)))
	if err != nil {
		return err
	}
	if r.code != 201 {
		return refused
	}
	return nil
}

func (u *Upload) box(ctx context.Context) error {
	if u.Size < 20*MiB {
		return u.smallBox(ctx)
	}
	if u.Session == "" {
		r, err := u.json(ctx, "POST", boxBase+"upload_sessions", nil, map[string]any{"folder_id": u.Parent, "file_size": u.Size, "file_name": u.Name})
		if err != nil {
			return err
		}
		var answer struct {
			ID       string
			PartSize int64 `json:"part_size"`
		}
		if r.decode(&answer) != nil || answer.ID == "" || answer.PartSize <= 0 {
			return refused
		}
		u.Session = answer.ID
		u.Part = answer.PartSize
		if err = u.save(0); err != nil {
			return err
		}
	}
	if u.Part <= 0 || u.Part > u.Size || (u.Size-1)/u.Part > 100000 {
		return invalid
	}
	api := boxBase + "upload_sessions/" + url.PathEscape(u.Session)
	known := map[int64]part{}
	for offset := 0; ; {
		r, err := u.json(ctx, "GET", api+"/parts?limit=100&offset="+strconv.Itoa(offset), nil, nil)
		if err != nil {
			return err
		}
		if r.code == 404 || r.code == 410 {
			return expired
		}
		var page struct {
			Total   int `json:"total_count"`
			Entries []part
		}
		if r.decode(&page) != nil || page.Total < 0 || page.Total > 100001 {
			return invalid
		}
		for _, p := range page.Entries {
			if p.Offset < 0 || p.Offset >= u.Size || p.Offset%u.Part != 0 || known[p.Offset].ID != "" || p.ID == "" {
				return invalid
			}
			known[p.Offset] = p
		}
		offset += len(page.Entries)
		if offset == page.Total {
			break
		}
		if len(page.Entries) == 0 || offset > page.Total {
			return invalid
		}
	}
	var parts []part
	full := sha1.New() // Box's required Digest header. The app also verifies SHA-256.
	for pos := int64(0); pos < u.Size; {
		n := min(u.Part, u.Size-pos)
		sum := sha1.New()
		if count, err := io.Copy(io.MultiWriter(sum, full), u.section(pos, n)); err != nil || count != n {
			return invalid
		}
		p, exists := known[pos]
		if !exists {
			r, err := u.request(ctx, "PUT", api, u.Client, headers{"Content-Type": "application/octet-stream", "Content-Range": u.contentRange(pos, n), "Digest": "sha=" + base64.StdEncoding.EncodeToString(sum.Sum(nil))}, u.section(pos, n), n)
			if err != nil {
				return err
			}
			var response struct{ Part part }
			if r.decode(&response) != nil {
				return refused
			}
			p = response.Part
		}
		if p.ID == "" || p.Size != n || p.Offset != pos || !strings.EqualFold(p.SHA1, hex.EncodeToString(sum.Sum(nil))) {
			return invalid
		}
		parts = append(parts, p)
		pos += n
		u.Finalizing = pos == u.Size
		if err := u.save(pos); err != nil {
			return err
		}
	}
	r, err := u.json(ctx, "POST", api+"/commit", headers{"Digest": "sha=" + base64.StdEncoding.EncodeToString(full.Sum(nil))}, map[string]any{"parts": parts})
	if err != nil {
		return err
	}
	if r.code == 202 {
		return fmt.Errorf("commit pending")
	}
	if r.code != 201 {
		return refused
	}
	return nil
}
