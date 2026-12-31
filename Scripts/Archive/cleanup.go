package archive

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/xml"
	"fmt"
	"net/url"
	"strconv"
	"strings"
)

// A review is valid for one provider, subject, path, object and revision.
// The GUI never receives a transport URL, raw account identifier or credential.
type CleanupReview struct {
	Fingerprint, Object, Action, Ownership string
	Size                                   int64
}

type removal struct {
	id, revision, endpoint, action, ownership string
	size                                      int64
}

func (t Target) Cleanup(ctx context.Context, subject, name, id, action, approved string) (CleanupReview, error) {
	var empty CleanupReview
	if subject == "" || name == "" {
		return empty, invalid
	}
	u := Upload{Target: t}
	r, err := u.inspectRemoval(ctx, subject, id)
	if err != nil || r.id == "" || r.size < 0 {
		return empty, refused
	}
	if r.revision == "" || r.revision == "*" || strings.HasPrefix(r.revision, "W/") ||
		strings.TrimSpace(r.revision) != r.revision || strings.Contains(r.revision, "\",") ||
		strings.ContainsAny(r.revision, "\r\n") {
		r.action = ""
	}
	fp := fmt.Sprintf("%x", sha256.Sum256(encode([]any{t.Kind, subject, name, r.id, r.size, r.revision, r.action, r.ownership})))
	object := fmt.Sprintf("%x", sha256.Sum256(encode([]string{t.Kind, subject, r.id})))
	review := CleanupReview{fp, object, r.action, r.ownership, r.size}
	if action == "review" && approved == "" {
		return review, nil
	}
	if r.action == "" || action != r.action || approved != fp {
		return empty, refused
	}
	// Never use an unconditional delete, even after a successful comparison.
	// A lost acknowledgement must be resolved by a new inventory, not a retry.
	var reply reply
	if t.Kind == "dropbox" {
		reply, err = u.json(ctx, "POST", r.endpoint, nil, map[string]string{"path": r.id, "parent_rev": r.revision})
	} else if t.Kind == "drive" {
		reply, err = u.json(ctx, "PATCH", r.endpoint, headers{"If-Match": r.revision}, map[string]bool{"trashed": true})
	} else {
		reply, err = u.json(ctx, "DELETE", r.endpoint, headers{"If-Match": r.revision}, nil)
	}
	if err != nil || (reply.code != 200 && reply.code != 204) {
		return empty, refused
	}
	return review, nil
}

func (u *Upload) inspectRemoval(ctx context.Context, subject, id string) (removal, error) {
	r := removal{size: -1, ownership: "Ownership unknown · check sharing at the provider"}
	if u.Kind == "webdav" || u.Kind == "nextcloud" {
		return u.inspectDAV(ctx)
	}
	if id == "" || strings.ContainsAny(id, "/?\\\r\n") || id == "." || id == ".." {
		return r, invalid
	}
	r.id = id
	switch u.Kind {
	case "dropbox":
		meta, err := u.json(ctx, "POST", "https://api.dropboxapi.com/2/files/get_metadata", nil, map[string]string{"path": u.Name})
		var data struct {
			ID, Rev string
			Tag     string `json:".tag"`
			Size    *int64
			Sharing any `json:"sharing_info"`
		}
		if err != nil || meta.decode(&data) != nil || data.ID != id || data.Tag != "file" || data.Size == nil {
			return r, invalid
		}
		r.endpoint = "https://api.dropboxapi.com/2/files/delete_v2"
		r.revision = data.Rev
		r.size = *data.Size
		if data.Sharing == nil {
			r.ownership = "Your Dropbox · check shared links"
			r.action = "trash"
		}
	case "drive":
		r.endpoint = googleAPI + "/drive/v3/files/" + url.PathEscape(id)
		meta, err := u.json(ctx, "GET", r.endpoint+"?fields=id,name,size,parents,trashed,ownedByMe,shared,capabilities(canTrash)", nil, nil)
		var data struct {
			ID, Name, Size             string
			Parents                    []string
			Trashed, OwnedByMe, Shared bool
			Capabilities               struct{ CanTrash bool }
		}
		if err != nil || meta.decode(&data) != nil || data.ID != id || data.Name != u.Name || data.Trashed ||
			len(data.Parents) != 1 || data.Parents[0] != u.Parent {
			return r, invalid
		}
		r.size, err = strconv.ParseInt(data.Size, 10, 64)
		if err != nil {
			return r, invalid
		}
		r.revision = meta.header.Get("ETag")
		if data.OwnedByMe && !data.Shared && data.Capabilities.CanTrash {
			r.ownership = "Owned by you"
			r.action = "trash"
		}
	case "box":
		r.endpoint = "https://api.box.com/2.0/files/" + url.PathEscape(id)
		meta, err := u.json(ctx, "GET", r.endpoint+"?fields=id,etag,name,size,owned_by,parent,shared_link,item_status", nil, nil)
		var data struct {
			ID, ETag, Name string
			Size           *int64
			Parent         struct{ ID string }
			Owner          struct{ ID string } `json:"owned_by"`
			Shared         any                 `json:"shared_link"`
			Status         string              `json:"item_status"`
		}
		if err != nil || meta.decode(&data) != nil || data.ID != id || data.Size == nil || data.Name != u.Name ||
			data.Parent.ID != u.Parent || data.Status != "active" {
			return r, invalid
		}
		r.size = *data.Size
		r.revision = data.ETag
		// Enterprise policy can bypass Trash. Require the irreversible review.
		if data.Owner.ID == subject && data.Shared == nil {
			r.ownership = "Owned by you · Box retention depends on your organization"
			r.action = "delete"
		}
	case "onedrive":
		base, _, ok := strings.Cut(u.URL, "/root:/")
		if !ok {
			return r, invalid
		}
		if drive, item, found := strings.Cut(id, "#"); found {
			if drive != subject || item == "" || item == "." || item == ".." {
				return r, invalid
			}
			id = item
		}
		r.endpoint = base + "/items/" + url.PathEscape(id)
		meta, err := u.json(ctx, "GET", r.endpoint, nil, nil)
		var data struct {
			ID, ETag, Name                            string
			Size                                      *int64
			File, Shared, RemoteItem, Deleted, Folder any
			ParentReference                           struct{ DriveID string }
		}
		if err != nil || meta.decode(&data) != nil || data.ID != id || data.Name != u.Name || data.Size == nil ||
			data.File == nil || data.Folder != nil || data.Deleted != nil || data.ParentReference.DriveID != subject {
			return r, invalid
		}
		r.revision = data.ETag
		r.size = *data.Size
		if data.Shared == nil && data.RemoteItem == nil {
			r.ownership = "Your connected drive · check inherited sharing"
			r.action = "trash"
		}
	default:
		return r, invalid
	}
	return r, nil
}

func (u *Upload) inspectDAV(ctx context.Context) (removal, error) {
	var r removal
	body := []byte("<d:propfind xmlns:d=\"DAV:\" xmlns:o=\"http://owncloud.org/ns\"><d:prop><d:resourcetype/><d:getcontentlength/><d:getetag/><o:fileid/><o:owner-id/><o:permissions/></d:prop></d:propfind>")
	reply, err := u.request(ctx, "PROPFIND", u.URL, u.Client, headers{"Depth": "0", "Content-Type": "application/xml"}, bytes.NewReader(body), int64(len(body)))
	if err != nil || reply.code != 207 {
		return r, invalid
	}
	var result struct {
		Responses []struct {
			Stats []struct {
				Status string `xml:"status"`
				Prop   struct {
					Type *struct {
						Folder *struct{} `xml:"collection"`
					} `xml:"resourcetype"`
					ETag        string `xml:"getetag"`
					Length      *int64 `xml:"getcontentlength"`
					Owner       string `xml:"owner-id"`
					ID          string `xml:"fileid"`
					Permissions string `xml:"permissions"`
				} `xml:"prop"`
			} `xml:"propstat"`
		} `xml:"response"`
	}
	if xml.Unmarshal(reply.body, &result) != nil || len(result.Responses) != 1 {
		return r, invalid
	}
	for _, s := range result.Responses[0].Stats {
		if !strings.Contains(s.Status, " 200 ") {
			continue
		}
		p := s.Prop
		if p.Type == nil || p.Type.Folder != nil || p.Length == nil || strings.HasSuffix(u.URL, "/") {
			return r, invalid
		}
		r = removal{id: u.URL, revision: strings.TrimSpace(p.ETag), size: *p.Length, endpoint: u.URL,
			ownership: "WebDAV · owner unknown, verify sharing and retention"}
		if len(r.revision) < 3 || !strings.HasPrefix(r.revision, "\"") || !strings.HasSuffix(r.revision, "\"") ||
			strings.ContainsAny(r.revision[1:len(r.revision)-1], "\"\\") {
			return r, nil
		}
		if u.Kind == "nextcloud" {
			if p.Owner == u.User && p.ID != "" && strings.Contains(p.Permissions, "D") && !strings.Contains(p.Permissions, "S") {
				r.id = p.ID
				r.ownership = "Owned by you · server retention may vary"
				r.action = "delete"
			} else {
				r.ownership = "Shared or restricted · review with the owner"
			}
		} else {
			// Generic DAV servers vary. Withhold mutation if even a safe
			// precondition probe on the same resource is ignored.
			probe, err := u.request(ctx, "HEAD", u.URL, u.Client, headers{"If-Match": `"floppy-nonmatching-version"`}, nil, 0)
			if err == nil && probe.code == 412 && r.revision != `"floppy-nonmatching-version"` {
				r.action = "delete"
			}
		}
		return r, nil
	}
	return r, invalid
}
