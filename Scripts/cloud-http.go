// Compiled into fshttp. One-shot archive commands may report only a status
// code and a retry deadline. Never forward URLs, response text or headers.
package fshttp

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"golang.org/x/oauth2"
)

// ErrFloppySignIn identifies an invalid refresh grant without exposing credentials.
var ErrFloppySignIn = errors.New("sign in again to this account")

var floppyReply = os.Getenv("FLOPPY_TRANSFER_REPLY")
var floppyThrottle struct {
	sync.Mutex
	until time.Time
}

func floppyRetryTime(raw string, now time.Time) time.Time {
	raw = strings.TrimSpace(raw)
	if seconds, err := strconv.ParseUint(raw, 10, 32); err == nil {
		return now.Add(time.Duration(seconds) * time.Second)
	}
	if at, err := http.ParseTime(raw); err == nil && at.After(now) {
		return at
	}
	return time.Time{}
}

// Stop internal retries too. Each short-lived helper has exactly one account.
func floppyBeforeRequest() error {
	if floppyReply == "" {
		return nil
	}
	floppyThrottle.Lock()
	defer floppyThrottle.Unlock()
	if time.Now().Before(floppyThrottle.until) {
		return errors.New("account requested a pause")
	}
	return nil
}

func responseStatus(req *http.Request, resp *http.Response) int {
	if resp == nil {
		return 0
	}
	code := resp.StatusCode
	if code == 400 && req.Method == "POST" && strings.HasSuffix(req.URL.Path, "/token") {
		return 401
	}
	if code == 202 && req.Method == "POST" && strings.HasSuffix(req.URL.Path, "/commit") {
		return 503
	}
	return code
}

func floppyHTTPResult(req *http.Request, resp *http.Response, err error) {
	code := responseStatus(req, resp)
	if code == 401 || code == 403 {
		if denied, ok := req.Context().Value(listKey{}).(*atomic.Bool); ok {
			denied.Store(true)
		}
	}
	if (code == 0 && err == nil) || (code > 0 && code < 400) {
		return
	}
	var at time.Time
	if code == 429 || code == 503 {
		at = floppyRetryTime(resp.Header.Get("Retry-After"), time.Now())
	}
	if pending, ok := req.Context().Value(saveKey{}).(*saveStatus); ok {
		pending.Lock()
		pending.status = code
		pending.until = at
		pending.Unlock()
	}
	if floppyReply == "" {
		return
	}
	floppyThrottle.Lock()
	defer floppyThrottle.Unlock()
	if at.After(floppyThrottle.until) {
		floppyThrottle.until = at
	}
	dir, statErr := os.Lstat(floppyReply)
	if statErr != nil || !dir.IsDir() || dir.Mode().Perm()&0077 != 0 || !strings.HasPrefix(dir.Name(), ".transfer-") {
		return
	}
	f, openErr := os.CreateTemp(floppyReply, ".result-")
	if openErr != nil {
		return
	}
	defer os.Remove(f.Name())
	var until int64
	if !floppyThrottle.until.IsZero() {
		until = floppyThrottle.until.UnixMilli()
	}
	writeErr := json.NewEncoder(f).Encode(map[string]int64{"status": int64(code), "until": until})
	if f.Close() == nil && writeErr == nil {
		_ = os.Rename(f.Name(), filepath.Join(floppyReply, "reply.json"))
	}
}

// Mount requests share one process across several providers. Associate only
// the current write's transport responses with its stable account ID.
type saveKey struct{}
type saveStatus struct {
	sync.Mutex
	status int
	until  time.Time
}
type accountHold struct {
	Code  int
	Until time.Time
	Grant string
}

type saveHolds struct {
	sync.Mutex
	byAccount map[string]accountHold
	file      string
	grants    map[string]string
}

// The mount can reload dirty cache entries before its first heartbeat. Restore
// pauses before any write, including after a cancelled or rejected sign-in.
func loadSaveHolds(dir, grants string) *saveHolds {
	h := &saveHolds{byAccount: make(map[string]accountHold)}
	if dir == "" || json.Unmarshal([]byte(grants), &h.grants) != nil || len(h.grants) == 0 {
		return h
	}
	h.file = filepath.Join(dir, "PendingSaveHolds.json")
	st, err := os.Lstat(h.file)
	if err != nil || !st.Mode().IsRegular() || st.Mode().Perm()&0077 != 0 || st.Size() > 1<<20 {
		return h
	}
	data, err := os.ReadFile(h.file)
	var prior map[string]accountHold
	if err != nil || json.Unmarshal(data, &prior) != nil {
		return h
	}
	for id, hold := range prior {
		grant, found := h.grants[id]
		if !found || (hold.Code == 401 && grant != hold.Grant) {
			continue
		}
		if hold.Code == 401 || hold.Code == 403 || hold.Code == 507 ||
			((hold.Code == 429 || hold.Code == 503) && hold.Until.After(time.Now())) {
			h.byAccount[id] = hold
		}
	}
	return h
}

// Save only account and grant IDs, status and retry time. The original
// dirty bytes and recovery metadata have their own durable queue.
func (h *saveHolds) persist() {
	if h.file == "" {
		return
	}
	dir := filepath.Dir(h.file)
	f, err := os.CreateTemp(dir, ".save-hold-*")
	if err != nil {
		return
	}
	defer os.Remove(f.Name())
	err = json.NewEncoder(f).Encode(h.byAccount)
	if err == nil {
		err = f.Sync()
	}
	if f.Close() != nil || err != nil || os.Rename(f.Name(), h.file) != nil {
		return
	}
	if d, err := os.Open(dir); err == nil {
		_ = d.Sync()
		_ = d.Close()
	}
}

var writeHolds = loadSaveHolds(os.Getenv("FLOPPY_STATUS_DIR"), os.Getenv("FLOPPY_ACCOUNT_GRANTS"))

func FloppySave(ctx context.Context, id string) (context.Context, func(error), error) {
	writeHolds.Lock()
	hold, ok := writeHolds.byAccount[id]
	writeHolds.Unlock()
	if ok && (hold.Until.IsZero() || time.Now().Before(hold.Until)) {
		return ctx, nil, errors.New("save paused for this account")
	}
	record := new(saveStatus)
	return context.WithValue(ctx, saveKey{}, record), func(err error) {
		if err == nil || id == "" || ctx.Err() != nil {
			return
		}
		record.Lock()
		defer record.Unlock()
		var token *oauth2.RetrieveError
		if errors.Is(err, ErrFloppySignIn) || (errors.As(err, &token) && token.ErrorCode == "invalid_grant") {
			record.status = 401
		}
		switch record.status {
		case 401, 403, 507:
		case 429, 503:
			if record.until.IsZero() {
				return
			}
		default:
			return
		}
		writeHolds.Lock()
		defer writeHolds.Unlock()
		prior, found := writeHolds.byAccount[id]
		if found && (prior.Until.IsZero() || (!record.until.IsZero() && prior.Until.After(record.until))) {
			return
		}
		writeHolds.byAccount[id] = accountHold{record.status, record.until, writeHolds.grants[id]}
		writeHolds.persist()
	}, nil
}

func FloppyHolds(retry string) (map[string]int, bool) {
	writeHolds.Lock()
	defer writeHolds.Unlock()
	issues := map[string]int{}
	released := false
	for id, hold := range writeHolds.byAccount {
		if (!hold.Until.IsZero() && !time.Now().Before(hold.Until)) ||
			(retry == id && (hold.Code == 403 || hold.Code == 507)) {
			delete(writeHolds.byAccount, id)
			released = true
		} else {
			issues[id] = hold.Code
		}
	}
	if released {
		writeHolds.persist()
	}
	return issues, released
}
