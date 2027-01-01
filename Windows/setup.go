// Per-user installer. Extraction happens in a fresh staging directory. Never
// merge with an existing program directory or change the user's data folder.
package main

import (
	"archive/zip"
	"bytes"
	_ "embed"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

//go:embed build/Floppy.zip
var payload []byte

func message(body string, flags uintptr) uintptr {
	text, _ := syscall.UTF16PtrFromString(body)
	title, _ := syscall.UTF16PtrFromString("Floppy for Windows")
	value, _, _ := syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(text)), uintptr(unsafe.Pointer(title)), flags)
	return value
}
func extract(f *zip.File, dest string) error {
	in, err := f.Open()
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(dest, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	_, err = io.Copy(out, in)
	closeErr := out.Close()
	if err != nil {
		return err
	}
	return closeErr
}

//go:embed maintain.ps1
var maintenance string

//go:embed app/explorer.ps1
var explorerCommand string

func shortcuts(dest, operation string) error {
	ps := exec.Command(filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe"), "-NoProfile", "-NonInteractive", "-Command", explorerCommand+"\n"+maintenance)
	ps.Env = append(os.Environ(), "FLOPPY_EXE="+filepath.Join(dest, "Floppy.exe"), "FLOPPY_OPERATION="+operation)
	ps.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	return ps.Run()
}

func owned(dir string) bool {
	for _, name := range []string{"", "Floppy.exe", "floppy-drive.exe", "resources", "resources/app", "resources/app/package.json"} {
		s, err := os.Lstat(filepath.Join(dir, name))
		if err != nil || s.Mode()&os.ModeSymlink != 0 {
			return false
		}
	}
	body, err := os.ReadFile(filepath.Join(dir, "resources", "app", "package.json"))
	return err == nil && bytes.Contains(body, []byte(`"name": "floppy-windows"`))
}

// Keep one deterministic recovery location, even across a process exit between renames.
// Never recursively remove a previous installation or merge trees.
func replace(stage, dest, backup string) error {
	if _, err := os.Lstat(backup); !os.IsNotExist(err) {
		return errors.New("A previous build is already saved. Move the previous program folder to a safe location before updating again.")
	}
	if err := os.Rename(dest, backup); err != nil {
		return err
	}
	if err := os.Rename(stage, dest); err != nil {
		if os.Rename(backup, dest) != nil {
			return errors.New("The previous build is preserved at " + backup + ". Run Setup --rollback.")
		}
		return err
	}
	return nil
}

// In-app updates wait for the exact Floppy process that launched Setup. No
// destination is accepted over IPC or on the command line.
func waitForFloppy(arg string) error {
	pid, err := strconv.Atoi(arg)
	if err != nil || pid <= 0 || pid != os.Getppid() {
		return errors.New("Start the update from Floppy.")
	}
	handle, err := syscall.OpenProcess(syscall.SYNCHRONIZE|0x1000, false, uint32(pid))
	if err != nil {
		return err
	}
	defer syscall.CloseHandle(handle)
	name := make([]uint16, 32768)
	n := uint32(len(name))
	ok, _, _ := syscall.NewLazyDLL("kernel32.dll").NewProc("QueryFullProcessImageNameW").Call(
		uintptr(handle), 0, uintptr(unsafe.Pointer(&name[0])), uintptr(unsafe.Pointer(&n)))
	exe := syscall.UTF16ToString(name)
	if ok == 0 || !strings.EqualFold(filepath.Base(exe), "Floppy.exe") || !owned(filepath.Dir(exe)) {
		return errors.New("Could not confirm the running Floppy application.")
	}
	self, err := os.Executable()
	if err != nil {
		return err
	}
	ready := filepath.Join(filepath.Dir(self), "ready")
	f, err := os.OpenFile(ready, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	f.Close()
	defer os.Remove(ready)
	result, err := syscall.WaitForSingleObject(handle, 60000)
	if err != nil || result != syscall.WAIT_OBJECT_0 {
		return errors.New("Floppy did not close. No files were replaced.")
	}
	return nil
}

func install() error {
	local := os.Getenv("LOCALAPPDATA")
	if !filepath.IsAbs(local) {
		return errors.New("The Windows local application folder is unavailable.")
	}
	parent := filepath.Join(local, "Programs")
	dest := filepath.Join(parent, "Floppy")
	prior := dest + ".previous"
	mode := "install"
	if len(os.Args) == 3 && os.Args[1] == "--update" {
		if err := waitForFloppy(os.Args[2]); err != nil {
			return err
		}
		mode = "--update"
	} else if len(os.Args) > 2 {
		return errors.New("Unexpected Setup arguments.")
	} else if len(os.Args) == 2 {
		mode = os.Args[1]
	}
	_, err := os.Lstat(dest)
	exists := err == nil
	if exists && !owned(dest) {
		return errors.New("Unrecognized installation. Keep it intact at " + dest)
	}
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if exists && shortcuts(dest, "check") != nil {
		return errors.New("Quit Floppy, its drive and recovery tools first.")
	}
	switch mode {
	case "--update":
		if len(os.Args) != 3 {
			return errors.New("Start the update from Floppy.")
		}
	case "--uninstall":
		if !exists {
			return errors.New("No installed Floppy application.")
		}
		if message("Remove Floppy and its shortcuts? Program files will be parked in "+dest+".removed for review. Accounts, edits, receipts and backups stay intact.", 0x124) != 6 {
			return nil
		}
		if err := os.Rename(dest, dest+".removed"); err != nil {
			return err
		}
		if err := shortcuts(dest, "remove"); err != nil {
			return errors.New("Program removed. Check your Start menu and Send to shortcuts.")
		}
		return nil
	case "--rollback":
		if !owned(prior) {
			return errors.New("No verified previous program directory.")
		}
		if message("Restore the previous application? Your separate data directory and recovery files stay in place.", 0x124) != 6 {
			return nil
		}
		if exists {
			err = replace(prior, dest, dest+".newer")
		} else {
			err = os.Rename(prior, dest)
		}
		if err != nil {
			return err
		}
		return shortcuts(dest, "install")
	case "install":
		prompt := "Install Floppy for your Windows account and add a Start menu shortcut?"
		if exists {
			prompt = "Update Floppy and save this installation in " + prior + "? Your data directory stays separate. Run Setup --rollback to switch back."
		}
		if message(prompt+"\n\n"+dest+"\n\nKeep backups and try this preview with test files first. Cloud Drive mounting requires WinFsp.", 0x24) != 6 {
			return nil
		}
	default:
		return errors.New("Use Setup, Setup --uninstall or Setup --rollback.")
	}
	if err := os.MkdirAll(parent, 0700); err != nil {
		return err
	}
	stage, err := os.MkdirTemp(parent, "floppy-install-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(stage)
	z, err := zip.NewReader(bytes.NewReader(payload), int64(len(payload)))
	if err != nil {
		return err
	}
	for _, f := range z.File {
		if f.FileInfo().IsDir() {
			continue
		}
		name, ok := strings.CutPrefix(f.Name, "Floppy/")
		if !ok || !filepath.IsLocal(name) || !f.Mode().IsRegular() {
			return errors.New("Invalid file in application package.")
		}
		path := filepath.Join(stage, name)
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			return err
		}
		if err := extract(f, path); err != nil {
			return err
		}
	}
	if !owned(stage) {
		return errors.New("Incomplete installation stage.")
	}
	if exists {
		// Preserve every previous installation across repeated updates. Keep
		// the most recent backup at the stable path used by --rollback.
		if owned(prior) {
			if err = os.Rename(prior, prior+"-"+strconv.FormatInt(time.Now().UnixNano(), 10)); err != nil {
				return err
			}
		}
		err = replace(stage, dest, prior)
	} else {
		err = os.Rename(stage, dest)
	}
	if err != nil {
		return err
	}
	exe := filepath.Join(dest, "Floppy.exe")
	if shortcuts(dest, "install") != nil {
		message("Check the Start menu shortcut. Open "+exe, 0x30)
	}
	cmd := exec.Command(exe)
	cmd.Dir = dest
	if err := cmd.Start(); err != nil {
		if exists && owned(prior) {
			if restore := replace(prior, dest, dest+".failed-"+strconv.FormatInt(time.Now().UnixNano(), 10)); restore == nil {
				return errors.New("Floppy could not start. The previous installation has been restored.")
			}
		}
		return err
	}
	return nil
}
func main() {
	if err := install(); err != nil {
		message(err.Error(), 0x10)
		os.Exit(1)
	}
}
