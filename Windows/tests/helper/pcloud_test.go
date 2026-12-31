package pcloud

import (
	"context"
	"github.com/rclone/rclone/backend/pcloud/api"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/lib/pacer"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/rclone/rclone/lib/rest"
)

type userFixture func(*http.Request) (*http.Response, error)

func (fn userFixture) RoundTrip(r *http.Request) (*http.Response, error) { return fn(r) }

func TestWindowsPCloudSubject(t *testing.T) {
	ctx := context.Background()
	if _, err := callbackHostname("storage.pcloud.com"); err == nil {
		t.Fatal("unexpected OAuth host")
	}
	for _, host := range []string{"api.pcloud.com", "eapi.pcloud.com"} {
		body := "{\"result\":0,\"userid\":214,\"business\":true}"
		signed := userFixture(func(r *http.Request) (*http.Response, error) {
			if r.Method != "POST" || r.URL.String() != "https://"+host+"/userinfo" {
				t.Fatal(r.Method, r.URL)
			}
			return &http.Response{StatusCode: 200, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(body))}, nil
		})
		plain := userFixture(func(r *http.Request) (*http.Response, error) {
			if r.Header.Get("Authorization") != "" || r.Header.Get("Range") != "bytes=7-9" || r.URL.Host != "storage.example.net" {
				t.Fatal("unexpected download credentials or range")
			}
			return &http.Response{StatusCode: 206, Header: http.Header{"Content-Range": []string{"bytes 7-9/17"}}, Body: io.NopCloser(strings.NewReader("xyz"))}, nil
		})
		client := &http.Client{Transport: floppyTransport{host, signed, plain}}
		f := &Fs{opt: Options{Hostname: host}, srv: rest.NewClient(client).SetRoot("https://" + host)}
		f.pacer = fs.NewPacer(ctx, pacer.NewDefault())
		body = "{\"result\":0,\"userid\":214,\"business\":true,\"quota\":1000,\"usedquota\":200}"
		if usage, err := f.About(ctx); err != nil || *usage.Free != 800 {
			t.Fatal("incorrect space", err)
		}
		obj := &Object{fs: f, id: "f123", size: 17, link: &api.GetFileLinkResult{Hosts: []string{"storage.example.net"}, Path: "/fixture", Expires: api.Time(time.Now().Add(time.Hour))}}
		src, err := obj.Open(ctx, &fs.RangeOption{Start: 7, End: 9})
		if err != nil {
			t.Fatal(err)
		}
		data, err := io.ReadAll(src)
		src.Close()
		if err != nil || string(data) != "xyz" {
			t.Fatal("incorrect download", err)
		}
		if id, err := f.FloppyIdentity(ctx); err != nil || id != host+":214" {
			t.Fatal(id, err)
		}
		if owner, err := f.FloppyOwner(ctx); err != nil || owner != "Work" {
			t.Fatal(owner, err)
		}
		body = "{\"result\":0,\"userid\":214,\"business\":false}"
		if owner, err := f.FloppyOwner(ctx); err != nil || owner != "Unknown" {
			t.Fatal(owner, err)
		}
		for _, bad := range []string{"{}", "{\"result\":2000,\"userid\":214}"} {
			body = bad
			if _, err := f.FloppyIdentity(ctx); err == nil {
				t.Fatal("invalid account accepted")
			}
		}
	}
}
