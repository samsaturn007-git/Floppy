package pcloud

import (
	"context"
	"errors"
	"github.com/rclone/rclone/backend/pcloud/api"
	"github.com/rclone/rclone/lib/floppyarchive"
	"github.com/rclone/rclone/lib/rest"
	"net/http"
	"strconv"
)

func floppyRegion(host string) bool {
	return host == "api.pcloud.com" || host == "eapi.pcloud.com"
}

// A download link already authorizes the read. Keep the OAuth transport on
// the exact API origin for this account, including after an HTTP redirect.
type floppyTransport struct {
	host          string
	signed, plain http.RoundTripper
}

func (t floppyTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	r := req.Clone(req.Context())
	r.Header.Del("Authorization")
	if r.URL.Scheme != "https" || r.URL.User != nil {
		return nil, errors.New("invalid pCloud URL")
	}
	if r.URL.Host == t.host && floppyRegion(t.host) {
		return t.signed.RoundTrip(r)
	}
	if r.Method != "GET" && r.Method != "HEAD" {
		return nil, errors.New("unexpected pCloud destination")
	}
	return t.plain.RoundTrip(r)
}

func (f *Fs) floppyUser(ctx context.Context) (api.UserInfo, error) {
	var u api.UserInfo
	_, err := f.srv.CallJSON(ctx, &rest.Opts{Method: "POST", Path: "/userinfo"}, nil, &u)
	if err == nil {
		err = u.Error.Update(nil)
	}
	if err == nil && u.UserID <= 0 {
		err = errors.New("pCloud account unavailable")
	}
	return u, err
}
func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	u, err := f.floppyUser(ctx)
	if err != nil {
		return "", err
	}
	return f.opt.Hostname + ":" + strconv.Itoa(u.UserID), nil
}
func (f *Fs) FloppyOwner(ctx context.Context) (string, error) {
	u, err := f.floppyUser(ctx)
	if err != nil {
		return "", err
	}
	if u.Business {
		return "Work", nil
	}
	return "Unknown", nil
}
func (f *Fs) FloppyTarget(ctx context.Context, remote string) (archive.Target, error) {
	leaf, parent, err := f.dirCache.FindPath(ctx, remote, false)
	if err != nil {
		return archive.Target{}, err
	}
	client, base := f.srv.FloppyClient()
	return archive.Target{Kind: "pcloud", Client: client, URL: base, Name: f.opt.Enc.FromStandardName(leaf), Parent: dirIDtoNumber(parent)}, nil
}
