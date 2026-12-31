package floppycommand

import (
	"encoding/json"
	"io"
	"os"
	"path"
	"strings"

	"github.com/rclone/rclone/cmd"
	"github.com/rclone/rclone/fs"
	"github.com/spf13/cobra"
)

func init() {
	cmd.Root.AddCommand(&cobra.Command{
		Use: "floppy-cleanup account:", Hidden: true, Args: cobra.ExactArgs(1),
		RunE: func(c *cobra.Command, args []string) error {
			var input struct{ Path, Action, Fingerprint string }
			if json.NewDecoder(io.LimitReader(os.Stdin, 16384)).Decode(&input) != nil {
				return invalid
			}
			name := input.Path
			if name == "" || path.IsAbs(name) || path.Clean(name) != name || strings.HasPrefix(name, ".") ||
				strings.Contains(name, "/.") || strings.ContainsAny(name, "\x00\r\n") ||
				(strings.EqualFold(strings.Split(name, "/")[0], "Floppy Archive") && input.Action != "review") {
				return invalid
			}
			ctx := c.Context()
			f := cmd.NewFsSrc(args)
			backend, ok := f.(provider)
			if !ok {
				return invalid
			}
			subject, err := backend.FloppyIdentity(ctx)
			if err != nil || subject == "" {
				return invalid
			}
			object, err := f.NewObject(ctx, name)
			if err != nil || object.Remote() != name {
				return invalid
			}
			var id string
			if item, ok := object.(fs.IDer); ok {
				id = item.ID()
			}
			target, err := backend.FloppyTarget(ctx, name)
			if err != nil {
				return invalid
			}
			result, err := target.Cleanup(ctx, subject, name, id, input.Action, input.Fingerprint)
			if err != nil {
				return invalid
			}
			return json.NewEncoder(os.Stdout).Encode(result)
		}})
}
