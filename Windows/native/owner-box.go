package box

import (
	"context"
	"github.com/rclone/rclone/lib/rest"
)

func (f *Fs) FloppyOwner(ctx context.Context) (string, error) {
	var user struct{ Enterprise *struct{ ID string } }
	_, err := f.srv.CallJSON(ctx, &rest.Opts{Method: "GET", Path: "/users/me?fields=enterprise"}, nil, &user)
	if err != nil {
		return "", err
	}
	if user.Enterprise != nil && user.Enterprise.ID != "" {
		return "Work", nil
	}
	return "Unknown", nil
}
