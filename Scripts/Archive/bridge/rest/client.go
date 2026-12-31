package rest

import "net/http"

// The Floppy command borrows rclone's authenticated client for this object
// only. Refresh, CA validation and HTTP retry reporting stay on the same path.
func (api *Client) FloppyClient() (*http.Client, string) {
	api.mu.RLock()
	defer api.mu.RUnlock()
	return api.c, api.rootURL
}
