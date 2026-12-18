// Compiled into the pinned Drive backend. A listing can lag a write and a
// concurrent client can finish in the gap between a read and an upload.
package drive

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/hash"
	"github.com/rclone/rclone/fs/object"
	"google.golang.org/api/drive/v3"
	"google.golang.org/api/googleapi"
)

// A persisted checkpoint lets a retry audit a previous successful update
// even if the process died before the upload response reached the cache.
func (o *Object) floppyHead(ctx context.Context) (string, error) {
	if isShortcutID(o.id) {
		return "", errors.New("save a copy instead of replacing a Drive shortcut")
	}
	info, err := o.fs.getFile(ctx, o.id, "id,headRevisionId,md5Checksum,trashed")
	if err != nil {
		return "", err
	}
	if info.Trashed || info.Id != o.id || info.HeadRevisionId == "" || o.md5sum == "" || !strings.EqualFold(o.md5sum, info.Md5Checksum) {
		return "", errors.New("Drive changed during write, recheck before retry")
	}
	return info.HeadRevisionId, nil
}

// Materialize an intervening binary revision only after detecting an actual
// overlap. Never write to a pre-existing sibling or delete a Drive revision.
func (o *Object) preserveFloppyRevision(ctx context.Context, r *drive.Revision, name string) error {
	g := o.fs
	existing, err := g.NewObject(ctx, name)
	if err == nil {
		sum, err := existing.Hash(ctx, hash.MD5)
		if err != nil {
			return err
		}
		if sum == r.Md5Checksum && existing.Size() == r.Size {
			return nil
		}
		return errors.New("Drive conflict filename occupied")
	}
	if !errors.Is(err, fs.ErrorObjectNotFound) {
		return err
	}
	download := func() (*http.Response, error) { return g.svc.Revisions.Get(o.id, r.Id).Context(ctx).Download() }
	response, err := download()
	var api *googleapi.Error
	if errors.As(err, &api) && api.Code == 403 && !r.KeepForever {
		// Some Drive accounts require pinning the displaced binary revision
		// before it can be read. Only do so for this exact conflicting version.
		if _, err = g.svc.Revisions.Update(o.id, r.Id, &drive.Revision{KeepForever: true}).Context(ctx).Do(); err != nil {
			return err
		}
		response, err = download()
	}
	if err != nil {
		return err
	}
	defer response.Body.Close()
	mod, err := time.Parse(time.RFC3339Nano, r.ModifiedTime)
	if err != nil {
		return err
	}
	source := object.NewStaticObjectInfo(name, mod, r.Size, true, map[hash.Type]string{hash.MD5: r.Md5Checksum}, g)
	copy, err := g.PutUnchecked(ctx, response.Body, source)
	if err != nil {
		return err
	}
	sum, err := copy.Hash(ctx, hash.MD5)
	if err != nil {
		return err
	}
	if copy.Size() != r.Size || sum != r.Md5Checksum {
		return errors.New("unverified Drive revision copy")
	}
	return nil
}

// Drive can order revisions by a caller-supplied modified time. Compare
// identities across snapshots rather than relying on adjacency or timestamps.
type floppyBaseline struct {
	File  string
	Known map[string]bool
}

func (o *Object) floppyHistory(ctx context.Context) ([]*drive.Revision, error) {
	var records []*drive.Revision
	token := ""
	for {
		request := o.fs.svc.Revisions.List(o.id).PageSize(1000)
		if token != "" {
			request.PageToken(token)
		}
		result, err := request.Fields("nextPageToken,revisions(id,md5Checksum,size,modifiedTime,keepForever)").Context(ctx).Do()
		if err != nil {
			return nil, err
		}
		records = append(records, result.Revisions...)
		token = result.NextPageToken
		if token == "" {
			return records, nil
		}
	}
}

func (o *Object) FloppyCheckpoint(ctx context.Context) (string, error) {
	if isShortcutID(o.id) {
		return "", errors.New("save a copy instead of replacing a Drive shortcut")
	}
	records, err := o.floppyHistory(ctx)
	if err != nil {
		return "", err
	}
	before := floppyBaseline{o.id, make(map[string]bool, len(records))}
	for _, r := range records {
		before.Known[r.Id] = true
	}
	head, err := o.floppyHead(ctx)
	if err != nil {
		return "", err
	}
	if !before.Known[head] {
		return "", errors.New("waiting for Drive revision history")
	}
	data, err := json.Marshal(before)
	return string(data), err
}

func (o *Object) FloppyAudit(ctx context.Context, checkpoint string, sibling func(string) string) error {
	var before floppyBaseline
	if json.Unmarshal([]byte(checkpoint), &before) != nil || before.File != o.id || len(before.Known) == 0 {
		return errors.New("invalid Drive write checkpoint")
	}
	records, err := o.floppyHistory(ctx)
	if err != nil {
		return err
	}
	head, err := o.floppyHead(ctx)
	if err != nil {
		return err
	}
	found := false
	for _, r := range records {
		if r.Id == head && r.Md5Checksum == o.md5sum {
			found = true
		}
	}
	if !found {
		return errors.New("Drive revision history is incomplete")
	}
	for _, r := range records {
		if before.Known[r.Id] || r.Id == head || r.Md5Checksum == o.md5sum {
			continue
		}
		if len(r.Md5Checksum) != 32 {
			return errors.New("Drive revision has no checksum")
		}
		if err = o.preserveFloppyRevision(ctx, r, sibling(r.Md5Checksum)); err != nil {
			return err
		}
	}
	return nil
}
