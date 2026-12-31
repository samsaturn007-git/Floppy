package archive

import (
	"bytes"
	"context"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type transport func(*http.Request) (*http.Response, error)

func (fn transport) RoundTrip(r *http.Request) (*http.Response, error) { return fn(r) }

func response(status int, data any) *http.Response {
	b := encode(data)
	if text, ok := data.(string); ok {
		b = []byte(text)
	}
	return &http.Response{StatusCode: status, Header: http.Header{}, Body: io.NopCloser(bytes.NewReader(b))}
}

type service struct {
	t                     *testing.T
	kind                  string
	size                  int64
	bytes                 []byte
	parts                 []part
	lost, commit, expired bool
	probes, creates       int
}

func (s *service) call(r *http.Request) (*http.Response, error) {
	t := s.t
	var data []byte
	if r.Body != nil {
		data, _ = io.ReadAll(r.Body)
		r.Body.Close()
	}
	if int64(len(data)) != r.ContentLength {
		t.Fatal("length")
	}
	pos := int64(len(s.bytes))
	next := pos + int64(len(data))
	accept := func(resp *http.Response) (*http.Response, error) {
		s.bytes = append(s.bytes, data...)
		if !s.lost {
			s.lost = true
			return nil, errors.New("lost response after accepted bytes")
		}
		return resp, nil
	}
	p := r.URL.Path
	switch s.kind {
	case "drive", "onedrive":
		if strings.HasSuffix(p, "generateIds") {
			return response(200, map[string]any{"ids": []string{"reservation"}}), nil
		}
		if r.Method == "POST" {
			s.creates++
			if s.kind == "drive" {
				if !bytes.Contains(data, []byte("reservation")) {
					t.Fatal("missing reserved ID")
				}
				a := response(200, nil)
				a.Header.Set("Location", googleAPI+"/private-session")
				return a, nil
			}
			if !bytes.Contains(data, []byte("fail")) {
				t.Fatal("missing conflict guard")
			}
			return response(200, map[string]string{"uploadUrl": "https://upload.example/private-session"}), nil
		}
		if p != "/private-session" {
			t.Fatal("wrong endpoint")
		}
		probe := len(data) == 0
		if probe {
			s.probes++
			if s.expired {
				s.expired = false
				s.bytes = nil
				return response(404, nil), nil
			}
			if s.kind == "drive" && r.Header.Get("Content-Range") != fmt.Sprintf("bytes */%d", s.size) {
				t.Fatal("bad probe")
			}
			if s.kind == "onedrive" && r.Method != "GET" {
				t.Fatal("expected GET")
			}
		} else if r.Header.Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", pos, next-1, s.size) {
			t.Fatal("repeated or skipped range")
		}
		a := response(202, map[string]any{"nextExpectedRanges": []string{fmt.Sprintf("%d-", next)}})
		if s.kind == "drive" {
			a = response(308, nil)
			a.Header.Set("Range", fmt.Sprintf("bytes=0-%d", next-1))
		}
		if probe {
			return a, nil
		}
		if next == s.size {
			s.commit = true
			a = response(201, map[string]string{"id": "reservation"})
		}
		return accept(a)
	case "dropbox":
		if strings.HasSuffix(p, "/start") {
			s.creates++
			return response(200, map[string]string{"session_id": "private-session"}), nil
		}
		arg := r.Header.Get("Dropbox-API-Arg")
		var params struct {
			Cursor struct{ Offset int64 }
			Commit struct {
				Path, Mode string
				Autorename bool
			}
		}
		if json.Unmarshal([]byte(arg), &params) != nil || !strings.Contains(arg, "private-session") {
			t.Fatal("bad cursor")
		}
		if params.Cursor.Offset != pos {
			s.probes++
			return response(409, map[string]any{"error": map[string]any{".tag": "incorrect_offset", "correct_offset": pos}}), nil
		}
		if strings.HasSuffix(p, "/finish") {
			if params.Commit.Mode != "add" || params.Commit.Path != "/Café 📸" || params.Commit.Autorename || pos != s.size {
				t.Fatal("incorrect commit")
			}
			s.commit = true
			return response(200, nil), nil
		}
		return accept(response(200, nil))
	case "box":
		if strings.HasSuffix(p, "/upload_sessions") {
			s.creates++
			return response(201, map[string]any{"id": "private-session", "part_size": 8 * MiB}), nil
		}
		if strings.HasSuffix(p, "/parts") {
			s.probes++
			return response(200, map[string]any{"total_count": len(s.parts), "entries": s.parts}), nil
		}
		if strings.HasSuffix(p, "/commit") {
			var params struct{ Parts []part }
			if json.Unmarshal(data, &params) != nil || len(params.Parts) != 3 || pos != s.size || r.Header.Get("Digest") == "" {
				t.Fatal("bad parts")
			}
			s.commit = true
			return response(201, nil), nil
		}
		if !strings.HasSuffix(p, "/private-session") || r.Header.Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", pos, next-1, s.size) {
			t.Fatal("wrong part")
		}
		value := part{fmt.Sprint(pos), pos, int64(len(data)), fmt.Sprintf("%x", sha1.Sum(data))}
		s.parts = append(s.parts, value)
		return accept(response(200, map[string]any{"part": value}))
	case "nextcloud":
		switch r.Method {
		case "MKCOL":
			s.creates++
			return response(201, nil), nil
		case "PROPFIND":
			s.probes++
			entry := ""
			if pos > 0 {
				entry = fmt.Sprintf("<response><href>%s00001</href><propstat><prop><getcontentlength>%d</getcontentlength></prop></propstat></response>", p, pos)
			}
			return response(207, "<multistatus>"+entry+"</multistatus>"), nil
		case "MOVE":
			if r.Header.Get("Overwrite") != "F" || pos != s.size {
				t.Fatal("unprotected MOVE")
			}
			s.commit = true
			return response(201, nil), nil
		case "PUT":
			if !strings.HasSuffix(p, fmt.Sprintf("/%05d", 1+pos/(10*MiB))) {
				t.Fatal("repeated DAV part")
			}
			return accept(response(201, nil))
		}
	case "webdav":
		if r.Header.Get("If-None-Match") != "*" {
			t.Fatal("overwrite possible")
		}
		s.commit = true
		return accept(response(201, nil))
	}
	t.Fatalf("unexpected operation %s", r.Method)
	return nil, invalid
}

func TestResume(t *testing.T) {
	for _, name := range []string{"drive", "onedrive", "dropbox", "box", "nextcloud", "webdav", "drive-expired", "onedrive-expired"} {
		t.Run(name, func(t *testing.T) {
			kind, _, expire := strings.Cut(name, "-")
			data := make([]byte, 20*MiB+111)
			for i := range data {
				data[i] = byte(i % 231)
			}
			dir := t.TempDir()
			source := filepath.Join(dir, "source")
			if err := os.WriteFile(source, data, 0600); err != nil {
				t.Fatal(err)
			}
			f, err := os.Open(source)
			if err != nil {
				t.Fatal(err)
			}
			defer f.Close()
			fixture := &service{t: t, kind: kind, size: int64(len(data)), expired: expire}
			auth := &http.Client{Transport: transport(func(r *http.Request) (*http.Response, error) {
				if r.URL.Host == "upload.example" {
					t.Fatal("Graph token leaked to upload URL")
				}
				return fixture.call(r)
			})}
			target := Target{Kind: kind, Name: "/Café 📸", Client: auth, Unsigned: &http.Client{Transport: transport(fixture.call)}, URL: "https://server.example/object", Chunks: "https://server.example/uploads/"}
			state := filepath.Join(dir, "state")
			digest := fmt.Sprintf("%x", sha256.Sum256(data))
			automatic := false
			job := func(key string) error {
				u := &Upload{Target: target, ContinueOnly: automatic, File: f, Size: int64(len(data)), State: state, Binding: key, Secret: "111122223333444455556666", Present: func() (bool, error) { return fixture.commit, nil }}
				return u.Run(context.Background(), digest)
			}
			if err = job("first"); err == nil || !fixture.lost {
				t.Fatalf("missing interruption %v", err)
			}
			if kind != "webdav" {
				b, err := os.ReadFile(state)
				if err != nil || bytes.Contains(b, []byte("private-session")) {
					t.Fatal("exposed or missing session")
				}
				if job("different-account") == nil {
					t.Fatal("session reused across bindings")
				}
				corrupt := append([]byte(nil), b...)
				corrupt[0] ^= 1
				if os.WriteFile(state, corrupt, 0600) != nil || job("first") == nil {
					t.Fatal("accepted changed offset")
				}
				if err = os.WriteFile(state, b, 0600); err != nil {
					t.Fatal(err)
				}
			}
			// Background recovery may finish the same session, including a lost
			// final response. It must never initiate a fresh upload.
			automatic = true
			if expire {
				if err = job("first"); err == nil || fixture.creates != 1 {
					t.Fatal("expired session restarted without review")
				}
				fixture.expired = true
				automatic = false
			}
			if err = job("first"); err != nil {
				t.Fatal(err)
			}
			if !fixture.commit || !bytes.Equal(data, fixture.bytes) {
				t.Fatal("wrong final bytes")
			}
			if err = job("first"); err != nil || !bytes.Equal(data, fixture.bytes) {
				t.Fatal("repeated committed upload")
			}
			if kind != "webdav" && fixture.probes == 0 {
				t.Fatal("missing provider check")
			}
			if expire && fixture.creates != 2 {
				t.Fatal("expired session did not restart")
			}
		})
	}
}
