package onedrive

import (
	"context"
	"github.com/rclone/rclone/lib/floppyarchive"
	"github.com/rclone/rclone/lib/rest"
	"path"
)

func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	// The login step selects the signed-in user's default drive. Confirm it
	// is still accessible and bind to its immutable ID, never the display name.
	var info struct{ ID string }
	_, err := f.srv.CallJSON(ctx, &rest.Opts{Method: "GET", Path: ""}, nil, &info)
	if err != nil || info.ID != f.driveID {
		return "", err
	}
	return info.ID, nil
}
func (f *Fs) FloppyTarget(ctx context.Context, remote string) (archive.Target, error) {
	client, base := f.srv.FloppyClient()
	unsigned, _ := f.unAuth.FloppyClient()
	return archive.Target{Kind: "onedrive", Client: client, Unsigned: unsigned, Name: f.opt.Enc.FromStandardName(path.Base(remote)), URL: base + "/root:/" + rest.URLPathEscape(f.opt.Enc.FromStandardPath(f.rootPath(remote))) + ":/createUploadSession"}, nil
}
