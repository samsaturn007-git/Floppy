package webdav

import (
	"context"
	"github.com/rclone/rclone/lib/floppyarchive"
	"strings"
)

func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	if f.opt.User == "" || f.endpoint.Scheme != "https" {
		return "", nil
	}
	return strings.TrimSuffix(f.endpoint.String(), "/") + string(rune(0)) + f.opt.User, nil
}
func (f *Fs) FloppyTarget(ctx context.Context, remote string) (archive.Target, error) {
	client, base := f.srv.FloppyClient()
	kind, chunks := "webdav", ""
	if f.opt.Vendor == "nextcloud" {
		kind = "nextcloud"
		chunks, _ = f.getChunksUploadURL()
	}
	return archive.Target{Kind: kind, Client: client, URL: strings.TrimSuffix(base, "/") + "/" + f.filePath(remote), Chunks: chunks, User: f.opt.User, Password: f.opt.Pass}, nil
}
