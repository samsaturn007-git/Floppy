package box

import (
	"context"
	"github.com/rclone/rclone/lib/floppyarchive"
	"github.com/rclone/rclone/lib/rest"
)

func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	var account struct{ ID string }
	_, err := f.srv.CallJSON(ctx, &rest.Opts{Method: "GET", Path: "/users/me?fields=id"}, nil, &account)
	return account.ID, err
}
func (f *Fs) FloppyTarget(ctx context.Context, remote string) (archive.Target, error) {
	leaf, parent, err := f.dirCache.FindPath(ctx, remote, false)
	client, _ := f.srv.FloppyClient()
	return archive.Target{Kind: "box", Client: client, Name: f.opt.Enc.FromStandardName(leaf), Parent: parent}, err
}
