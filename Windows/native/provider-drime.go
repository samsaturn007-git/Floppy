package drime

import (
	"context"
	"errors"
	"github.com/rclone/rclone/backend/drime/api"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/rclone/rclone/fs/fshttp"
	"github.com/rclone/rclone/lib/floppyarchive"
	"github.com/rclone/rclone/lib/oauthutil"
	"github.com/rclone/rclone/lib/rest"
	"golang.org/x/oauth2"
	"net/http"
	"path"
	"strconv"
	"strings"
)

func floppyOAuth(id string) *oauthutil.Config {
	return &oauthutil.Config{ClientID: id, AuthURL: baseURL + "oauth/authorize", TokenURL: baseURL + "oauth/token", RedirectURL: oauthutil.RedirectURL, UsePKCE: true, AuthStyle: oauth2.AuthStyleInParams, Scopes: []string{"files.read", "files.write", "folders.read", "folders.write", "analytics.read"}}
}
func floppyConfig(ctx context.Context, name string, m configmap.Mapper, in fs.ConfigIn) (*fs.ConfigOut, error) {
	id, _ := m.Get("client_id")
	if id == "" {
		return nil, nil
	}
	return oauthutil.ConfigOut("", &oauthutil.Options{OAuth2Config: floppyOAuth(id)})
}

// Never forward a Drime token to presigned storage URLs or redirects.
type floppyTransport struct {
	signed, plain http.RoundTripper
	token         string
}

func (t floppyTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	r := req.Clone(req.Context())
	r.Header.Del("Authorization")
	if r.URL.Scheme == "https" && r.URL.Host == "app.drime.cloud" && strings.HasPrefix(r.URL.Path, "/api/v1/") {
		if t.token != "" {
			r.Header.Set("Authorization", "Bearer "+t.token)
		}
		return t.signed.RoundTrip(r)
	}
	return t.plain.RoundTrip(r)
}
func floppyClient(ctx context.Context, name string, m configmap.Mapper, token string) (*http.Client, error) {
	plain := fshttp.NewClient(ctx)
	signed := plain
	if id, _ := m.Get("client_id"); id != "" {
		if token != "" {
			return nil, errors.New("choose one Drime authorization method")
		}
		var err error
		signed, _, err = oauthutil.NewClient(ctx, name, m, floppyOAuth(id))
		if err != nil {
			return nil, err
		}
	} else if token == "" {
		return nil, errors.New("missing Drime credentials")
	}
	client := *plain
	client.Transport = floppyTransport{signed.Transport, plain.Transport, token}
	return &client, nil
}
func (f *Fs) FloppyIdentity(ctx context.Context) (string, error) {
	var data struct{ User struct{ ID int64 } }
	_, err := f.srv.CallJSON(ctx, &rest.Opts{Method: "GET", Path: "/users/me"}, nil, &data)
	if err != nil {
		return "", err
	}
	if data.User.ID <= 0 {
		return "", errors.New("Drime account unavailable")
	}
	return strconv.FormatInt(data.User.ID, 10) + ":" + f.opt.WorkspaceID, nil
}
func (f *Fs) FloppyOwner(ctx context.Context) (string, error) {
	if f.opt.WorkspaceID != "" && f.opt.WorkspaceID != "0" {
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
	return archive.Target{Kind: "drime", Client: client, Unsigned: fshttp.NewClient(ctx), URL: base, Name: f.opt.Enc.FromStandardName(leaf), Parent: parent, User: f.opt.WorkspaceID}, nil
}

// A provider storage key is revision metadata, never a trusted content digest.
func (o *Object) FloppyRevision() string { return o.floppyRevision }
func (f *Fs) ListP(ctx context.Context, dir string, callback fs.ListRCallback) error {
	id, err := f.dirCache.FindDir(ctx, dir, false)
	if err != nil {
		return err
	}
	var stop error
	var entries fs.DirEntries
	_, err = f.listAll(ctx, id, false, false, "", func(item *api.Item) bool {
		entry, e := f.itemToDirEntry(ctx, path.Join(dir, item.Name), item)
		if e != nil {
			stop = e
			return true
		}
		entries = append(entries, entry)
		if len(entries) == 100 {
			stop = callback(entries)
			entries = nil
		}
		return stop != nil
	})
	if stop != nil {
		return stop
	}
	if err != nil {
		return err
	}
	if len(entries) > 0 {
		return callback(entries)
	}
	return nil
}
