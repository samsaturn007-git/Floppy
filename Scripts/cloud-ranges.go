package fshttp

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/rclone/rclone/fs"
)

var floppyAccounts = func() map[string]string {
	var accounts map[string]string
	_ = json.Unmarshal([]byte(os.Getenv("FLOPPY_ACCOUNT_IDS")), &accounts)
	return accounts
}()

func FloppyAccount(path string) string {
	name, _, _ := strings.Cut(strings.TrimLeft(path, "/"), "/")
	return floppyAccounts[name]
}

type rangeKey struct{}
type rangeRequest struct {
	id, object       string
	start, end, size int64
	tag              string
}

var rangeFailures sync.Map

func FloppyRange(ctx context.Context, account string, start, end, size int64, tag string) context.Context {
	return context.WithValue(ctx, rangeKey{}, rangeRequest{FloppyAccount(account), account, start, end, size, tag})
}

func floppyValidateRange(req *http.Request, resp *http.Response) error {
	r, ok := req.Context().Value(rangeKey{}).(rangeRequest)
	if !ok || req.Method != "GET" || resp == nil || resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil
	}
	// A redirected request still carries the original context. Ignore metadata
	// lookups by backends that resolve a download URL before opening the file.
	if req.Header.Get("Range") == "" && resp.StatusCode == 200 && resp.ContentLength != r.size {
		kind := resp.Header.Get("Content-Type")
		if strings.Contains(kind, "json") {
			return nil
		}
	}
	fail := func(err error) error {
		if r.id != "" {
			rangeFailures.Store(r.id, r.object)
		}
		return err
	}
	if resp.StatusCode == http.StatusOK {
		return fail(fs.ErrorRangeIgnored)
	}
	expected := fmt.Sprintf("bytes %d-%d/%d", r.start, r.end, r.size)
	if resp.StatusCode != http.StatusPartialContent || resp.Header.Get("Content-Range") != expected ||
		resp.Uncompressed || (resp.ContentLength >= 0 && resp.ContentLength != r.end-r.start+1) ||
		(resp.Header.Get("Content-Encoding") != "" && resp.Header.Get("Content-Encoding") != "identity") {
		return fail(errors.New("invalid Finder range response"))
	}
	if r.tag != "" && !strings.HasPrefix(r.tag, "W/") && resp.Header.Get("ETag") != "" && resp.Header.Get("ETag") != r.tag {
		return fail(errors.New("the online revision changed, refresh the drive"))
	}
	return nil
}

// Suppress repeated retries by the VFS on an unsupported resource. Bound
// the latch to one failed path per account and clear it on explicit refresh.
// Full downloads never enter the partial-read path.
func FloppyRangeBlocked(path string) bool {
	last, ok := rangeFailures.Load(FloppyAccount(path))
	return ok && last == path
}

func FloppyRangeFailures(reset bool) map[string]bool {
	out := map[string]bool{}
	rangeFailures.Range(func(k, v any) bool {
		if reset {
			rangeFailures.Delete(k)
		} else {
			out[k.(string)] = true
		}
		return true
	})
	return out
}

// A failed listing with an explicit authorization error invalidates all
// old pagination tokens. Successful token refresh must not trip the latch.
type listKey struct{}

func FloppyListing(ctx context.Context) (context.Context, *atomic.Bool) {
	denied := new(atomic.Bool)
	return context.WithValue(ctx, listKey{}, denied), denied
}

var FloppyEpoch atomic.Uint64
