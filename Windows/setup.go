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
	"strings"
	"syscall"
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
func install() error {
	local := os.Getenv("LOCALAPPDATA")
	if !filepath.IsAbs(local) {
		return errors.New("The Windows local application folder is unavailable.")
	}
	parent := filepath.Join(local, "Programs")
	dest := filepath.Join(parent, "Floppy")
	if _, err := os.Lstat(dest); !os.IsNotExist(err) {
		return errors.New("Floppy already exists at " + dest + ". Quit Floppy and move the existing program folder before installing again. Your data folder is separate.")
	}
	if message("Install Floppy for your Windows account and add a Start menu shortcut?\n\n"+dest+"\n\nKeep backups and try this preview with test files first. Cloud Drive mounting requires WinFsp.", 0x24) != 6 {
		return nil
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
	if err := os.Rename(stage, dest); err != nil {
		return err
	}
	exe := filepath.Join(dest, "Floppy.exe")
	ps := exec.Command(filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe"), "-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference='Stop'; $f=Join-Path ([Environment]::GetFolderPath('Programs')) 'Floppy.lnk'; if(Test-Path -LiteralPath $f){exit 1}; $s=(New-Object -ComObject WScript.Shell).CreateShortcut($f); $s.TargetPath=$env:FLOPPY_EXE; $s.Save()")
	ps.Env = append(os.Environ(), "FLOPPY_EXE="+exe)
	ps.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if ps.Run() != nil {
		message("Floppy was installed, but the Start menu shortcut could not be added. Open "+exe, 0x30)
	}
	cmd := exec.Command(exe)
	cmd.Dir = dest
	return cmd.Start()
}
func main() {
	if err := install(); err != nil {
		message(err.Error(), 0x10)
		os.Exit(1)
	}
}
