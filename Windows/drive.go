// Compiled as part of the pinned helper. Keep passwords off the command line.
package main

import (
	"encoding/json"
	"os"

	_ "github.com/rclone/rclone/backend/googlecloudstorage"
	_ "github.com/rclone/rclone/backend/s3"
	_ "github.com/rclone/rclone/cmd/about"
	_ "github.com/rclone/rclone/cmd/check"
	_ "github.com/rclone/rclone/cmd/copy"
	"github.com/rclone/rclone/fs/config"
)

func init() {
	if pass := os.Getenv("FLOPPY_KEY"); pass != "" {
		if os.Getenv("FLOPPY_UPLOAD_STATE") == "" {
			os.Unsetenv("FLOPPY_KEY")
		}
		if err := config.SetConfigPassword(pass); err != nil {
			os.Exit(1)
		}
	}
	if options := os.Getenv("FLOPPY_OPTIONS"); options != "" {
		os.Unsetenv("FLOPPY_OPTIONS")
		var args []string
		if json.Unmarshal([]byte(options), &args) != nil {
			os.Exit(1)
		}
		os.Args = append(os.Args, args...)
	}
}
