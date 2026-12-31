package archive

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/xml"
	"fmt"
	"net/url"
	"path"
	"strconv"
	"strings"
)

func (u *Upload) dav(ctx context.Context) error {
	if u.Kind == "webdav" || u.Size <= 10*MiB {
		r, err := u.request(ctx, "PUT", u.URL, u.Client, headers{"If-None-Match": "*", "Content-Type": "application/octet-stream"}, u.section(0, u.Size), u.Size)
		if err != nil {
			return err
		}
		if !r.success() {
			return refused
		}
		return nil
	}
	if u.Chunks == "" {
		return invalid
	}
	if u.Session == "" {
		key := make([]byte, 16)
		if _, err := rand.Read(key); err != nil {
			return err
		}
		u.Session = u.Chunks + "floppy-" + hex.EncodeToString(key)
		u.Part = max(10*MiB, (u.Size-1)/9999+1)
		if u.Part > 5*1024*MiB {
			return invalid
		}
		if err := u.save(0); err != nil {
			return err
		}
		r, err := u.json(ctx, "MKCOL", u.Session, headers{"Destination": u.URL}, nil)
		if err != nil {
			return err
		}
		if r.code != 201 {
			return refused
		}
	}
	if u.Part <= 0 || !strings.HasPrefix(u.Session, u.Chunks+"floppy-") {
		return invalid
	}
	// Enumerate the staging collection. A lost PUT response can leave the
	// server ahead of the local checkpoint, or it may have discarded a part.
	query := []byte("<d:propfind xmlns:d=\"DAV:\"><d:prop><d:getcontentlength/></d:prop></d:propfind>")
	r, err := u.request(ctx, "PROPFIND", u.Session+"/", u.Client, headers{"Depth": "1", "Content-Type": "application/xml"}, bytes.NewReader(query), int64(len(query)))
	if err != nil {
		return err
	}
	if r.code == 404 || r.code == 410 {
		return expired
	}
	var list struct {
		Entries []struct {
			Href   string `xml:"href"`
			Length *int64 `xml:"propstat>prop>getcontentlength"`
		} `xml:"response"`
	}
	if r.code != 207 || xml.Unmarshal(r.body, &list) != nil {
		return refused
	}
	known := map[string]int64{}
	for _, entry := range list.Entries {
		parsed, err := url.Parse(entry.Href)
		if err != nil {
			return invalid
		}
		name := path.Base(parsed.Path)
		if name == path.Base(u.Session) || name == ".file" {
			continue
		}
		if path.Base(path.Dir(parsed.Path)) != path.Base(u.Session) || entry.Length == nil || known[name] != 0 {
			return invalid
		}
		i, err := strconv.Atoi(name)
		if err != nil || i < 1 || int64(i) > (u.Size-1)/u.Part+1 || name != fmt.Sprintf("%05d", i) {
			return invalid
		}
		known[name] = *entry.Length
	}
	total := strconv.FormatInt(u.Size, 10)
	for pos := int64(0); pos < u.Size; {
		name := fmt.Sprintf("%05d", 1+pos/u.Part)
		n := min(u.Part, u.Size-pos)
		if size, ok := known[name]; ok {
			if size != n {
				return invalid
			}
		} else {
			r, err := u.request(ctx, "PUT", u.Session+"/"+name, u.Client, headers{"Destination": u.URL, "OC-Total-Length": total, "Content-Type": "application/octet-stream"}, u.section(pos, n), n)
			if err != nil {
				return err
			}
			if !r.success() {
				return refused
			}
		}
		pos += n
		u.Finalizing = pos == u.Size
		if err = u.save(pos); err != nil {
			return err
		}
	}
	r, err = u.json(ctx, "MOVE", u.Session+"/.file", headers{"Destination": u.URL, "OC-Total-Length": total, "Overwrite": "F"}, nil)
	if err != nil {
		return err
	}
	if !r.success() {
		return refused
	}
	return nil
}
