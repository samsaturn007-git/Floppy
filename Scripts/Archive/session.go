// Package archive runs inside the private helper. A session is scoped to one
// reviewed source digest, remote account, destination, size and operation ID.
package archive

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"syscall"
)

const MiB int64 = 1 << 20

var expired = errors.New("session expired")
var invalid = errors.New("invalid or inconsistent archive response")
var refused = errors.New("archive destination cannot be confirmed")

type Target struct {
	Kind, Name, Parent, URL, Chunks string
	Client, Unsigned                *http.Client
	User, Password                  string
}

type ticket struct {
	Session, Object string
	Part, Offset    int64
	Finalizing      bool
}

type Upload struct {
	Target
	File                   *os.File
	Size                   int64
	State, Binding, Secret string
	// Present verifies existence through the provider, outside the Finder cache.
	ContinueOnly bool
	Present      func() (bool, error)
	Progress     func(int64)
	ticket
}

func (u *Upload) seal() (cipher.AEAD, []byte, error) {
	if len(u.Secret) < 16 || u.Binding == "" || u.State == "" || u.Size <= 0 {
		return nil, nil, invalid
	}
	key := sha256.Sum256([]byte("floppy/archive/v1\x00" + u.Secret))
	block, err := aes.NewCipher(key[:])
	if err != nil {
		return nil, nil, err
	}
	a, err := cipher.NewGCM(block)
	aad, _ := json.Marshal([]any{u.Binding, u.Kind, u.Size, u.Parent, u.Name, u.URL})
	return a, aad, err
}

func (u *Upload) load() error {
	a, aad, err := u.seal()
	if err != nil {
		return err
	}
	fd, err := syscall.Open(u.State, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return err
	}
	f := os.NewFile(uintptr(fd), "session")
	defer f.Close()
	st, err := f.Stat()
	if err != nil || !st.Mode().IsRegular() || st.Mode().Perm()&0077 != 0 || st.Size() > 128*1024 {
		return invalid
	}
	b, err := io.ReadAll(io.LimitReader(f, 128*1024))
	n := a.NonceSize()
	if err != nil || len(b) < 8+n+a.Overhead() {
		return invalid
	}
	data, err := a.Open(nil, b[8:8+n], b[8+n:], append(aad, b[:8]...))
	if err != nil || json.Unmarshal(data, &u.ticket) != nil || u.Offset < 0 || u.Offset > u.Size || binary.BigEndian.Uint64(b) != uint64(u.Offset) {
		return invalid
	}
	return nil
}

func (u *Upload) save(at int64) error {
	if at < 0 || at > u.Size {
		return invalid
	}
	u.Offset = at
	a, aad, err := u.seal()
	if err != nil {
		return err
	}
	data, err := json.Marshal(u.ticket)
	if err != nil {
		return err
	}
	header := make([]byte, 8+a.NonceSize())
	binary.BigEndian.PutUint64(header, uint64(at))
	if _, err = rand.Read(header[8:]); err != nil {
		return err
	}
	data = a.Seal(header, header[8:], data, append(aad, header[:8]...))
	if len(data) > 128*1024 {
		return invalid
	}
	dir := filepath.Dir(u.State)
	temp, err := os.CreateTemp(dir, ".checkpoint-*")
	if err != nil {
		return err
	}
	defer os.Remove(temp.Name())
	if _, err = temp.Write(data); err == nil {
		err = temp.Sync()
	}
	closeErr := temp.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	if err = os.Rename(temp.Name(), u.State); err != nil {
		return err
	}
	d, err := os.Open(dir)
	if err != nil {
		return err
	}
	defer d.Close()
	if err = syscall.Fsync(int(d.Fd())); err != nil {
		return err
	}
	if u.Progress != nil {
		u.Progress(at)
	}
	return nil
}

func (u *Upload) Run(ctx context.Context, digest string) error {
	info, err := u.File.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() != u.Size || len(digest) != 64 {
		return invalid
	}
	d := sha256.New()
	if _, err = io.Copy(d, io.NewSectionReader(u.File, 0, u.Size)); err != nil || hex.EncodeToString(d.Sum(nil)) != digest {
		return invalid
	}
	u.Binding += ":" + digest
	if err = u.load(); err != nil {
		return err
	}
	// Never retry a create when the object is already visible. The app still
	// requires independent full-byte verification of every successful result.
	for attempt := 0; attempt < 2; attempt++ {
		exists, err := u.Present()
		if err != nil {
			return err
		}
		if exists {
			return u.save(u.Size)
		}
		if u.ContinueOnly && (u.Session == "" || attempt != 0) {
			return refused
		}
		if u.Offset == u.Size && !u.Finalizing {
			return refused
		}
		if attempt != 0 {
			// The object ID reserved on Drive survives session expiration.
			u.ticket = ticket{Object: u.Object}
			if err = u.save(0); err != nil {
				return err
			}
		}
		switch u.Kind {
		case "drive", "onedrive":
			err = u.ranged(ctx)
		case "dropbox":
			err = u.dropbox(ctx)
		case "box":
			err = u.box(ctx)
		case "webdav", "nextcloud":
			err = u.dav(ctx)
		default:
			return invalid
		}
		if errors.Is(err, expired) {
			continue
		}
		if err != nil {
			return err
		}
		u.Finalizing = false
		return u.save(u.Size)
	}
	return expired
}

type headers map[string]string
type reply struct {
	code   int
	header http.Header
	body   []byte
}

func (r reply) success() bool { return r.code >= 200 && r.code < 300 }
func (r reply) decode(out any) error {
	if !r.success() || json.Unmarshal(r.body, out) != nil {
		return invalid
	}
	return nil
}
func encode(v any) []byte { data, _ := json.Marshal(v); return data }

func (u *Upload) request(ctx context.Context, method, endpoint string, client *http.Client, h headers, reader io.Reader, size int64) (reply, error) {
	uri, err := url.Parse(endpoint)
	if err != nil || uri.Scheme != "https" || uri.Hostname() == "" || uri.User != nil || uri.Fragment != "" || client == nil {
		return reply{}, invalid
	}
	req, err := http.NewRequestWithContext(ctx, method, endpoint, reader)
	if err != nil {
		return reply{}, invalid
	}
	if size == 0 {
		req.Body = http.NoBody
	}
	req.ContentLength = size
	for k, v := range h {
		req.Header.Set(k, v)
	}
	if u.Kind == "webdav" || u.Kind == "nextcloud" {
		base, err := url.Parse(u.URL)
		if err != nil || !strings.EqualFold(uri.Host, base.Host) {
			return reply{}, invalid
		}
		req.SetBasicAuth(u.User, u.Password)
	}
	// In particular, do not follow a 308 Google range acknowledgement.
	c := *client
	c.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	resp, err := c.Do(req)
	if err != nil {
		return reply{}, errors.New("archive connection interrupted")
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4*MiB+1))
	if err != nil || int64(len(body)) > 4*MiB {
		return reply{}, invalid
	}
	return reply{resp.StatusCode, resp.Header, body}, nil
}
func (u *Upload) json(ctx context.Context, method, endpoint string, h headers, v any) (reply, error) {
	var body []byte
	if v != nil {
		body = encode(v)
		if h == nil {
			h = headers{}
		}
		h["Content-Type"] = "application/json"
	}
	return u.request(ctx, method, endpoint, u.Client, h, bytes.NewReader(body), int64(len(body)))
}
func (u *Upload) section(at, n int64) io.Reader { return io.NewSectionReader(u.File, at, n) }
func (u *Upload) contentRange(at, n int64) string {
	return fmt.Sprintf("bytes %d-%d/%d", at, at+n-1, u.Size)
}
