package archive

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"unicode/utf16"
)

const dbxBase = "https://content.dropboxapi.com/2/files/upload_session/"

// Header arguments must be ASCII even for Finder names outside the BMP.
func headerJSON(v any) string {
	var b strings.Builder
	for _, r := range utf16.Encode([]rune(string(encode(v)))) {
		if r >= 127 {
			fmt.Fprintf(&b, "\\u%04x", r)
		} else {
			b.WriteByte(byte(r))
		}
	}
	return b.String()
}

func (u *Upload) dbx(ctx context.Context, action string, arg any, n int64) (reply, error) {
	return u.request(ctx, "POST", dbxBase+action, u.Client, headers{"Content-Type": "application/octet-stream", "Dropbox-API-Arg": headerJSON(arg)}, u.section(u.Offset, n), n)
}
func (u *Upload) dropbox(ctx context.Context) error {
	probe := u.Session != ""
	if !probe {
		r, err := u.dbx(ctx, "start", map[string]bool{"close": false}, 0)
		if err != nil {
			return err
		}
		var answer map[string]string
		if r.decode(&answer) != nil || answer["session_id"] == "" {
			return refused
		}
		u.Session = answer["session_id"]
		if err = u.save(0); err != nil {
			return err
		}
	}
	for {
		n := min(8*MiB, u.Size-u.Offset)
		action := "append_v2"
		arg := map[string]any{"cursor": map[string]any{"session_id": u.Session, "offset": u.Offset}}
		if probe {
			n = 0
		} else if n == 0 {
			action = "finish"
			arg["commit"] = map[string]any{"path": u.Name, "mode": "add", "autorename": false, "strict_conflict": true}
		}
		r, err := u.dbx(ctx, action, arg, n)
		if err != nil {
			return err
		}
		if r.code == 409 {
			var response struct{ Error map[string]json.RawMessage }
			if json.Unmarshal(r.body, &response) != nil {
				return invalid
			}
			detail := response.Error
			if inner := detail["lookup_failed"]; inner != nil {
				if json.Unmarshal(inner, &detail) != nil {
					return invalid
				}
			}
			switch string(detail[".tag"]) {
			case "\"not_found\"", "\"closed\"", "\"expired\"":
				return expired
			case "\"incorrect_offset\"":
				var correct int64
				if !probe || json.Unmarshal(detail["correct_offset"], &correct) != nil || correct < 0 || correct > u.Size {
					return invalid
				}
				u.Finalizing = correct == u.Size
				if err = u.save(correct); err != nil {
					return err
				}
				probe = false
				continue
			}
			return refused
		}
		if !r.success() {
			return refused
		}
		if action == "finish" {
			return nil
		}
		u.Finalizing = u.Offset+n == u.Size
		if err = u.save(u.Offset + n); err != nil {
			return err
		}
		probe = false

	}
}
