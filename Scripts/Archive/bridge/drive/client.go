package drive

import (
	"context"
	"github.com/rclone/rclone/lib/floppyarchive"
)

func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	info, err := f.svc.About.Get().Fields("user(permissionId)").Context(ctx).Do()
	if err != nil || info.User == nil || info.User.PermissionId == "" {
		return "", err
	}
	return info.User.PermissionId + ":" + f.rootFolderID, nil
}
func (f *Fs) FloppyTarget(ctx context.Context, remote string) (archive.Target, error) {
	leaf, parent, err := f.dirCache.FindPath(ctx, remote, false)
	return archive.Target{Kind: "drive", Client: f.client, Name: f.opt.Enc.FromStandardName(leaf), Parent: parent}, err
}
