// Console entry point for the self-contained recovery and MCP tools.
package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

func main() {
	exe, err := os.Executable()
	if err != nil {
		panic(err)
	}
	dir := filepath.Dir(exe)
	script := "recover.js"
	if strings.EqualFold(filepath.Base(exe), "floppy-agent.exe") {
		script = "agent.js"
	}
	args := append([]string{filepath.Join(dir, "resources", "app", "app", script)}, os.Args[1:]...)
	cmd := exec.Command(filepath.Join(dir, "Floppy.exe"), args...)
	cmd.Env = append(os.Environ(), "ELECTRON_RUN_AS_NODE=1")
	cmd.Stdin, cmd.Stdout, cmd.Stderr = os.Stdin, os.Stdout, os.Stderr
	if cmd.Run() != nil {
		os.Exit(1)
	}
}
