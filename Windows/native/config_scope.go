// Injected into the digest-pinned helper's configfile package. A direct
// subprocess sees one section. Its OAuth refresh must not roll back another
// account's credentials. Only local file replacement holds the OS lock.
package configfile

import (
	"bytes"
	"errors"
	"github.com/rclone/rclone/fs/config"
	"github.com/unknwon/goconfig"
	"os"
	"path/filepath"
	"regexp"
)

var accountID = regexp.MustCompile("^f[0-9a-f]{32}$")
var invalidSection = errors.New("invalid or unavailable account configuration")

func selectAccount(full *goconfig.ConfigFile, id string) (*goconfig.ConfigFile, error) {
	if id == "" {
		return full, nil
	}
	if !accountID.MatchString(id) {
		return nil, invalidSection
	}
	if _, err := full.GetSection(id); err != nil {
		return nil, invalidSection
	}
	for _, name := range append([]string(nil), full.GetSectionList()...) {
		if name != id {
			full.DeleteSection(name)
		}
	}
	return full, nil
}

func saveAccount(path, id string, section *goconfig.ConfigFile) error {
	if !accountID.MatchString(id) {
		return invalidSection
	}
	lock, err := os.OpenFile(path+".writer", os.O_RDWR|os.O_CREATE, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err = lockWriter(lock); err != nil {
		return err
	}
	input, err := os.Open(path)
	if err != nil {
		return err
	}
	reader, err := config.Decrypt(input)
	if err != nil {
		input.Close()
		return err
	}
	full, err := goconfig.LoadFromReader(reader)
	input.Close()
	if err != nil {
		return err
	}
	before, err := full.GetSection(id)
	if err != nil {
		return invalidSection
	}
	values, err := section.GetSection(id)
	if err != nil || before["type"] == "" || before["type"] != values["type"] {
		return invalidSection
	}
	full.DeleteSection(id)
	for key, value := range values {
		if CheckValue(value) != nil {
			return invalidSection
		}
		full.SetValue(id, key, value)
	}
	var buf bytes.Buffer
	if err = goconfig.SaveConfigData(full, &buf); err != nil {
		return err
	}
	f, err := os.CreateTemp(filepath.Dir(path), ".refreshed-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	if err = config.Encrypt(&buf, f); err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(f.Name(), path)
}
