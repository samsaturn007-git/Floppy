// Private commands added only to the Floppy helper.
package floppycommand

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"github.com/rclone/rclone/cmd"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/lib/floppyarchive"
	"github.com/spf13/cobra"
	"os"
	"path"
	"strings"
	"syscall"
)

type provider interface {
	FloppyIdentity(context.Context) (string, error)
	FloppyTarget(context.Context, string) (archive.Target, error)
}

var invalid = errors.New("archive request could not be verified")

func init() {
	cmd.Root.AddCommand(&cobra.Command{
		Use: "floppy-identity account:", Hidden: true, Args: cobra.ExactArgs(1),
		RunE: func(c *cobra.Command, args []string) error {
			f, ok := cmd.NewFsSrc(args).(provider)
			if !ok {
				return invalid
			}
			id, err := f.FloppyIdentity(c.Context())
			if err != nil || id == "" {
				return invalid
			}
			fmt.Printf("%x", sha256.Sum256([]byte(fmt.Sprintf("%T%c%s", f, 0, id))))
			return nil
		}})
	cmd.Root.AddCommand(&cobra.Command{
		Use: "floppy-upload account: relative source", Hidden: true, Args: cobra.ExactArgs(3),
		RunE: func(c *cobra.Command, args []string) error {
			ctx := c.Context()
			f := cmd.NewFsSrc(args[:1])
			account, ok := f.(provider)
			if !ok {
				return invalid
			}
			name := args[1]
			if path.Clean(name) != name || !strings.HasPrefix(name, "Floppy Archive/") || len(strings.Split(name, "/")) != 3 {
				return invalid
			}
			fd, err := syscall.Open(args[2], syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
			if err != nil {
				return invalid
			}
			file := os.NewFile(uintptr(fd), "source")
			defer file.Close()
			info, err := file.Stat()
			if err != nil || !info.Mode().IsRegular() {
				return invalid
			}
			continuation := os.Getenv("FLOPPY_RESUME_ONLY") == "1"
			if !continuation {
				if err = f.Mkdir(ctx, path.Dir(name)); err != nil {
					return invalid
				}
			}
			target, err := account.FloppyTarget(ctx, name)
			if err != nil {
				return invalid
			}
			job := archive.Upload{Target: target, State: os.Getenv("FLOPPY_UPLOAD_STATE"), Secret: os.Getenv("FLOPPY_KEY"),
				Binding: os.Getenv("FLOPPY_UPLOAD_BINDING"), File: file, Size: info.Size(),
				ContinueOnly: continuation,
				Present: func() (bool, error) {
					obj, err := f.NewObject(ctx, name)
					if errors.Is(err, fs.ErrorObjectNotFound) {
						return false, nil
					}
					if err != nil || obj == nil || obj.Size() != info.Size() {
						return false, invalid
					}
					return true, nil
				}}
			return job.Run(ctx, os.Getenv("FLOPPY_UPLOAD_DIGEST"))
		}})
}
