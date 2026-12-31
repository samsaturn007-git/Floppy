// Build inside combine. Bind a Finder read to the listed object, including
// the expected length even when a provider silently drops the Range header.
package combine

import (
	"context"
	"io"
	"os"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/fshttp"
)

func (o *Object) Open(ctx context.Context, options ...fs.OpenOption) (io.ReadCloser, error) {
	if os.Getenv("FLOPPY_STATUS_DIR") != "" && o.Size() > 0 {
		for _, option := range options {
			if r, ok := option.(*fs.RangeOption); ok && r.Start >= 0 {
				end := r.End
				if end < 0 || end >= o.Size() {
					end = o.Size() - 1
				}
				if r.Start > 0 || end < o.Size()-1 {
					if fshttp.FloppyRangeBlocked(o.Remote()) {
						return nil, fs.ErrorRangeIgnored
					}
					tag := ""
					if dav, ok := o.Object.(interface{ FloppyETag() string }); ok {
						tag = dav.FloppyETag()
					}
					ctx = fshttp.FloppyRange(ctx, o.Remote(), r.Start, end, o.Size(), tag)
				}
				break
			}
		}
	}
	return o.Object.Open(ctx, options...)
}
