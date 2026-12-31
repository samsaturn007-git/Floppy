// Private commands for the Windows broker. Never hold the credential file
// between page requests. Reject continuation if the observed prefix changed.
package main

import (
	"context"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	_ "github.com/rclone/rclone/backend/drime"
	_ "github.com/rclone/rclone/backend/pcloud"
	"github.com/rclone/rclone/cmd"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/fshttp"
	"github.com/spf13/cobra"
	"io"
	"os"
	"path"
	"strings"
	"time"
)

type pageEntry struct {
	Name  string
	IsDir bool
	Size  int64
	ID    string
}
type pageQuery struct {
	Offset int
	Prefix string
}
type pageResult struct {
	Rows []pageEntry
	Next *pageQuery
}

var pageFull = errors.New("page full")
var invalidPage = errors.New("folder changed, restart browsing")

func readPage(ctx context.Context, f fs.Fs, q pageQuery) (pageResult, error) {
	out := pageResult{Rows: []pageEntry{}}
	if q.Offset < 0 || q.Offset > 1000000 || q.Offset%100 != 0 {
		return out, invalidPage
	}
	h := sha256.New()
	hashed := json.NewEncoder(h)
	seen := 0
	accept := func(entries fs.DirEntries) error {
		for _, e := range entries {
			if err := ctx.Err(); err != nil {
				return err
			}
			name := e.Remote()
			if name == "" || name == "." || name == ".." || path.Base(name) != name || strings.ContainsAny(name, "\\\x00") {
				return invalidPage
			}
			if seen == q.Offset && seen > 0 && hex.EncodeToString(h.Sum(nil)) != q.Prefix {
				return invalidPage
			}
			if len(out.Rows) == 100 {
				out.Next = &pageQuery{seen, hex.EncodeToString(h.Sum(nil))}
				return pageFull
			}
			_, dir := e.(fs.Directory)
			row := pageEntry{Name: name, IsDir: dir, Size: e.Size()}
			if id, ok := e.(fs.IDer); ok {
				row.ID = id.ID()
			}
			if seen >= q.Offset {
				out.Rows = append(out.Rows, row)
			}
			if err := hashed.Encode(row); err != nil {
				return err
			}
			seen++
		}
		return nil
	}
	var err error
	if next := f.Features().ListP; next != nil {
		err = next(ctx, "", accept)
	} else {
		var rows fs.DirEntries
		rows, err = f.List(ctx, "")
		if err == nil {
			err = accept(rows)
		}
	}
	if errors.Is(err, pageFull) {
		err = nil
	}
	if q.Offset > 0 && seen <= q.Offset {
		return out, invalidPage
	}
	return out, err
}
func init() {
	cmd.Root.AddCommand(&cobra.Command{Use: "floppy-page remote:", Hidden: true, Args: cobra.ExactArgs(1), RunE: func(c *cobra.Command, args []string) error {
		var q pageQuery
		if json.NewDecoder(io.LimitReader(os.Stdin, 512)).Decode(&q) != nil {
			return invalidPage
		}
		result, err := readPage(c.Context(), cmd.NewFsSrc(args), q)
		if err != nil {
			return err
		}
		return json.NewEncoder(os.Stdout).Encode(result)
	}})
	cmd.Root.AddCommand(&cobra.Command{Use: "floppy-owner remote:", Hidden: true, Args: cobra.ExactArgs(1), RunE: func(c *cobra.Command, args []string) error {
		f := cmd.NewFsSrc(args)
		value := "Unknown"
		if owner, ok := f.(interface {
			FloppyOwner(context.Context) (string, error)
		}); ok {
			var err error
			value, err = owner.FloppyOwner(c.Context())
			if err != nil {
				return err
			}
		}
		fmt.Print(value)
		return nil
	}})
}

// Bind a callback to the same live object on both sides of the read. A full
// HTTP response is only acceptable when the entire object was requested.
func init() {
	cmd.Root.AddCommand(&cobra.Command{Use: "floppy-range account:", Hidden: true, Args: cobra.ExactArgs(1), RunE: func(c *cobra.Command, args []string) error {
		var q struct {
			Path, Version, Subject string
			Offset, Length         int64
			Digest                 bool
		}
		if json.NewDecoder(io.LimitReader(os.Stdin, 16384)).Decode(&q) != nil || q.Path == "" || path.Clean(q.Path) != q.Path || strings.HasPrefix(q.Path, "../") || strings.HasPrefix(q.Path, "/") || strings.Contains(q.Path, "\\") {
			return invalidPage
		}
		f := cmd.NewFsSrc(args)
		deadline := 35 * time.Second
		if q.Digest {
			deadline = time.Hour
		}
		ctx, cancel := context.WithTimeout(c.Context(), deadline)
		defer cancel()
		account, ok := f.(interface {
			FloppyIdentity(context.Context) (string, error)
		})
		if !ok {
			return invalidPage
		}
		subject, err := account.FloppyIdentity(ctx)
		if err != nil || subject == "" || fmt.Sprintf("%x", sha256.Sum256([]byte(fmt.Sprintf("%T%c%s", f, 0, subject)))) != q.Subject {
			return invalidPage
		}
		etag := func(obj fs.Object) string {
			if source, ok := obj.(interface{ FloppyETag() string }); ok {
				value := source.FloppyETag()
				if !strings.HasPrefix(value, "W/") {
					return value
				}
			}
			return ""
		}
		version := func() (fs.Object, string, error) {
			obj, err := f.NewObject(ctx, q.Path)
			if err != nil || obj.Remote() != q.Path || obj.Size() <= 0 {
				return nil, "", invalidPage
			}
			id := ""
			if v, ok := obj.(fs.IDer); ok {
				id = v.ID()
			}
			hashes := map[string]string{}
			for _, algo := range f.Hashes().Array() {
				value, err := obj.Hash(ctx, algo)
				if err == nil && value != "" {
					hashes[algo.String()] = value
				}
			}
			if source, ok := obj.(interface{ FloppyRevision() string }); ok && source.FloppyRevision() != "" {
				hashes["storageRevision"] = source.FloppyRevision()
			}
			if len(hashes) == 0 && etag(obj) == "" {
				return nil, "", invalidPage
			}
			data, _ := json.Marshal([]any{id, obj.Size(), obj.ModTime(ctx).UTC(), hashes, etag(obj)})
			return obj, fmt.Sprintf("%x", sha256.Sum256(data)), nil
		}
		obj, rev, err := version()
		if err != nil {
			return err
		}
		if q.Digest {
			if q.Length != 0 || q.Offset != 0 || q.Version != rev {
				return invalidPage
			}
			stream, err := obj.Open(ctx)
			if err != nil {
				return err
			}
			h := sha256.New()
			n, err := io.Copy(h, io.LimitReader(stream, obj.Size()+1))
			if stream.Close() != nil || err != nil || n != obj.Size() {
				return invalidPage
			}
			_, after, err := version()
			if err != nil || after != rev {
				return invalidPage
			}
			return json.NewEncoder(os.Stdout).Encode(map[string]any{"size": n, "version": rev, "digest": hex.EncodeToString(h.Sum(nil))})
		}
		if q.Length == 0 {
			return json.NewEncoder(os.Stdout).Encode(map[string]any{"version": rev, "size": obj.Size()})
		}
		if subtle.ConstantTimeCompare([]byte(q.Version), []byte(rev)) != 1 || q.Length < 1 || q.Length > 1048576 || q.Offset < 0 || q.Offset > obj.Size()-q.Length {
			return invalidPage
		}
		var stream io.ReadCloser
		if q.Length == obj.Size() {
			stream, err = obj.Open(ctx)
		} else {
			end := q.Offset + q.Length - 1
			stream, err = obj.Open(fshttp.FloppyRange(ctx, q.Path, q.Offset, end, obj.Size(), etag(obj)), &fs.RangeOption{Start: q.Offset, End: end})
		}
		if err != nil {
			return err
		}
		data, err := io.ReadAll(io.LimitReader(stream, q.Length+1))
		if stream.Close() != nil || err != nil || int64(len(data)) != q.Length {
			return invalidPage
		}
		_, after, err := version()
		if err != nil || rev != after {
			return invalidPage
		}
		_, err = os.Stdout.Write(data)
		return err
	}})
}

// Read one directory per revision walk. ListP is consumed once even when
// the resulting metadata is checkpointed and processed across many restarts.
func init() {
	cmd.Root.AddCommand(&cobra.Command{Use: "floppy-tree account:", Hidden: true, Args: cobra.ExactArgs(1), RunE: func(c *cobra.Command, args []string) error {
		var q struct{ Dir, Subject string }
		if json.NewDecoder(io.LimitReader(os.Stdin, 16384)).Decode(&q) != nil || (q.Dir != "" && (q.Dir == "." || q.Dir == ".." || path.Clean(q.Dir) != q.Dir || strings.HasPrefix(q.Dir, "../") || strings.HasPrefix(q.Dir, "/") || strings.ContainsAny(q.Dir, "\\\x00"))) {
			return invalidPage
		}
		f := cmd.NewFsSrc(args)
		ctx, cancel := context.WithTimeout(c.Context(), 35*time.Second)
		defer cancel()
		backend, ok := f.(interface {
			FloppyIdentity(context.Context) (string, error)
		})
		if !ok {
			return invalidPage
		}
		subject, err := backend.FloppyIdentity(ctx)
		if err != nil || subject == "" || fmt.Sprintf("%x", sha256.Sum256([]byte(fmt.Sprintf("%T%c%s", f, 0, subject)))) != q.Subject {
			return invalidPage
		}
		rows := []pageEntry{}
		accept := func(list fs.DirEntries) error {
			for _, entry := range list {
				if len(rows) >= 20000 {
					return errors.New("directory metadata limit exceeded")
				}
				name := path.Base(entry.Remote())
				if name == "." || name == ".." || path.Join(q.Dir, name) != entry.Remote() || strings.ContainsAny(name, "\\\x00") {
					return invalidPage
				}
				_, dir := entry.(fs.Directory)
				row := pageEntry{Name: name, Size: entry.Size(), IsDir: dir}
				if id, ok := entry.(fs.IDer); ok {
					row.ID = id.ID()
				}
				rows = append(rows, row)
			}
			return ctx.Err()
		}
		if next := f.Features().ListP; next != nil {
			err = next(ctx, q.Dir, accept)
		} else {
			var entries fs.DirEntries
			entries, err = f.List(ctx, q.Dir)
			if err == nil {
				err = accept(entries)
			}
		}
		if err != nil {
			return err
		}
		return json.NewEncoder(os.Stdout).Encode(rows)
	}})
}
