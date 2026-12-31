package dropbox

import (
	"context"
	"github.com/rclone/rclone/lib/floppyarchive"
)

func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	user, err := f.users.GetCurrentAccountContext(ctx)
	if err != nil {
		return "", err
	}
	return user.AccountId, nil
}
func (f *Fs) FloppyTarget(ctx context.Context, remote string) (archive.Target, error) {
	return archive.Target{Kind: "dropbox", Client: f.floppyClient, Name: f.opt.Enc.FromStandardPath(f.slashRootSlash + remote)}, nil
}
