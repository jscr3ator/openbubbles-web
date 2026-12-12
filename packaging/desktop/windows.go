// Build with packaging/desktop/build.sh. The Windows launcher stays open to keep WSL alive.
package main

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	_ "embed"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

//go:embed OpenBubbles-Web.sh
var installer []byte

//go:embed guest.sh
var guest string

var keyboard = bufio.NewReader(os.Stdin)
var system = filepath.Join(os.Getenv("SystemRoot"), "System32")
var wsl = filepath.Join(system, "wsl.exe")

func ask(question string) bool {
	fmt.Print(question, " [y/N] ")
	s, _ := keyboard.ReadString('\n')
	return strings.EqualFold(strings.TrimSpace(s), "y")
}

func ubuntu(args ...string) *exec.Cmd {
	return exec.Command(wsl, append([]string{"-d", "Ubuntu", "--exec"}, args...)...)
}

func installed() bool {
	// WSL reports UTF-16 on older Windows builds. Only match the exact ASCII name.
	data, err := exec.Command(wsl, "--list", "--quiet").Output()
	names := strings.ReplaceAll(strings.TrimPrefix(string(data), "\xff\xfe"), "\x00", "")
	if err == nil {
		for _, name := range strings.Split(names, "\n") {
			if strings.EqualFold(strings.TrimSpace(name), "Ubuntu") {
				return true
			}
		}
	}
	return false
}

func setup() error {
	if installed() {
		return nil
	}
	if !ask("Install Microsoft WSL 2 and Ubuntu? Windows may require administrator approval and a restart.") {
		return fmt.Errorf("Ubuntu in WSL 2 is required. No installation requested")
	}
	// Elevate only Microsoft's installer. The inbox always runs as the Linux user.
	cmd := exec.Command(filepath.Join(system, "WindowsPowerShell", "v1.0", "powershell.exe"), "-NoProfile", "-Command",
		"$ErrorActionPreference='Stop'; Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\\wsl.exe') -Verb RunAs -ArgumentList '--install -d Ubuntu' -Wait")
	fmt.Println("Follow the Ubuntu window. Create your Linux username and password if prompted. Type exit when setup finishes.")
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("Windows could not start WSL setup. Install Ubuntu using wsl --install -d Ubuntu in administrator PowerShell")
	}
	if installed() {
		return nil
	}
	return fmt.Errorf("finish Ubuntu setup, restart Windows if requested, then reopen OpenBubbles Web")
}

func run() error {
	fmt.Println("OpenBubbles Web  |  Windows", runtime.GOARCH)
	ln, err := net.Listen("tcp4", "127.0.0.1:8741")
	if err != nil {
		return fmt.Errorf("port 8741 is in use. Close the running host before restarting")
	}
	ln.Close()
	if err = setup(); err != nil {
		return err
	}
	check := ubuntu("bash", "-c", `test "$(id -u)" != 0 && [[ "$(uname -m)" =~ ^(x86_64|aarch64|arm64)$ ]] && grep -qi microsoft-standard /proc/sys/kernel/osrelease`)
	check.Stdin, check.Stdout, check.Stderr = os.Stdin, os.Stdout, os.Stderr
	if check.Run() != nil {
		return fmt.Errorf("open Ubuntu, finish creating your Linux user and confirm Ubuntu uses WSL 2 (wsl -l -v)")
	}
	arm := ubuntu("bash", "-c", `test "$(uname -m)" != x86_64`).Run() == nil
	if arm {
		fmt.Println("ARM64 Ubuntu detected. First launch downloads about 65 MB of compatibility files.")
	}
	if !arm && ubuntu("bash", "-c", `ldconfig -p | grep -q libsqlite3.so.0`).Run() != nil {
		if !ask("Install missing SQLite runtime in Ubuntu using apt?") {
			return fmt.Errorf("SQLite is required")
		}
		apt := ubuntu("bash", "-c", "sudo apt-get update && sudo apt-get install -y libsqlite3-0")
		apt.Stdin, apt.Stdout, apt.Stderr = os.Stdin, os.Stdout, os.Stderr
		if apt.Run() != nil {
			return fmt.Errorf("SQLite setup failed")
		}
	}
	fmt.Println("Starting your inbox. Keep this window open.")
	server := ubuntu("bash", "-c", guest, "obweb", fmt.Sprintf("%x", sha256.Sum256(installer)))
	server.Stdin = bytes.NewReader(installer)
	server.Stdout, server.Stderr = os.Stdout, os.Stderr
	if err = server.Start(); err != nil {
		return err
	}
	done := make(chan error, 1)
	go func() { done <- server.Wait() }()
	const url = "http://127.0.0.1:8741"
	client := http.Client{Timeout: time.Second, Transport: &http.Transport{}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	timeout := 30 * time.Second
	if arm {
		timeout = 5 * time.Minute
	}
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		select {
		case <-done:
			return fmt.Errorf("the server stopped during startup. Check the message above")
		case <-time.After(300 * time.Millisecond):
		}
		resp, err := client.Get(url)
		if err != nil {
			continue
		}
		resp.Body.Close()
		if resp.StatusCode != 200 || resp.Header.Get("X-Content-Type-Options") != "nosniff" {
			continue
		}
		fmt.Println("Ready at", url)
		exec.Command(filepath.Join(system, "rundll32.exe"), filepath.Join(system, "url.dll")+",FileProtocolHandler", url).Start()
		if info, err := os.Stdout.Stat(); err == nil && info.Mode()&os.ModeCharDevice != 0 && ask("Show your private server key here? Anyone with the key can access your messages.") {
			key := ubuntu("bash", "-c", `cat "$HOME/.local/share/openbubbles-web/data/access-key"`)
			key.Stdout = os.Stdout
			if key.Run() != nil {
				fmt.Println("Key unavailable. Check the Ubuntu user.")
			}
			fmt.Println()
		}
		fmt.Println("Press Ctrl+C to stop. Reopen this application to start again.")
		return <-done
	}
	server.Process.Kill()
	return fmt.Errorf("cannot reach the inbox. Check WSL localhost forwarding and reopen the app")
}
func main() {
	if err := run(); err != nil {
		fmt.Println(err)
		fmt.Print("Press Enter to close.")
		keyboard.ReadString('\n')
		os.Exit(1)
	}
}
