package main

import (
	"bufio"
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/pem"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/creack/pty"
	"golang.org/x/crypto/ssh"
)

const testPass = "disposable-fixture-only"

func fixtureKey(t *testing.T) (ssh.Signer, ed25519.PrivateKey) {
	t.Helper()
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}
	return signer, key
}

func fixtureIdentity(t *testing.T) (*ssh.ServerConfig, []byte, string) {
	host, _ := fixtureKey(t)
	identity, key := fixtureKey(t)
	cfg := &ssh.ServerConfig{PublicKeyCallback: func(m ssh.ConnMetadata, k ssh.PublicKey) (*ssh.Permissions, error) {
		if m.User() != "tester" || !bytes.Equal(k.Marshal(), identity.PublicKey().Marshal()) {
			return nil, fmt.Errorf("wrong identity")
		}
		return nil, nil
	}}
	cfg.AddHostKey(host)
	block, err := ssh.MarshalPrivateKeyWithPassphrase(key, "transient", []byte(testPass))
	if err != nil {
		t.Fatal(err)
	}
	return cfg, pem.EncodeToMemory(block), ssh.FingerprintSHA256(host.PublicKey())
}

// The fixture runs an isolated tmux server, with its own socket and no user
// configuration. No SSH input is passed to a process. Only two literal exec
// messages are recognized. The pane has no interactive shell.
type muxFixture struct {
	path, socket string
	env          []string
}

func (m muxFixture) command(args ...string) *exec.Cmd {
	cmd := exec.Command(m.path, append([]string{"-S", m.socket, "-f", "/dev/null"}, args...)...)
	cmd.Env = m.env
	cmd.Dir = filepath.Dir(m.socket)
	return cmd
}

func newMuxFixture(t *testing.T) (int, []byte, string) {
	t.Helper()
	path, err := exec.LookPath("tmux")
	if err != nil {
		t.Fatal("tmux is required for this integration test")
	}
	dir, err := os.MkdirTemp("", "km-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	m := muxFixture{path, filepath.Join(dir, "mux.sock"), []string{"HOME=" + dir, "TERM=xterm-256color", "LANG=en_US.UTF-8", "SHELL=/bin/sh", "PATH=/usr/bin:/bin", "TERMINFO=" + os.Getenv("TERMINFO")}}
	t.Cleanup(func() { m.command("kill-server").Run() })
	cfg, key, pin := fixtureIdentity(t)
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go m.serve(c, cfg)
		}
	}()
	return ln.Addr().(*net.TCPAddr).Port, key, pin
}

func (m muxFixture) serve(c net.Conn, cfg *ssh.ServerConfig) {
	defer c.Close()
	transport, chans, requests, err := ssh.NewServerConn(c, cfg)
	if err != nil {
		return
	}
	defer transport.Close()
	go ssh.DiscardRequests(requests)
	open, ok := <-chans
	if !ok || open.ChannelType() != "session" {
		return
	}
	ch, reqs, err := open.Accept()
	if err != nil {
		return
	}
	defer ch.Close()
	size := pty.Winsize{Rows: 24, Cols: 80}
	var tty *os.File
	for req := range reqs {
		switch req.Type {
		case "pty-req":
			req.Reply(true, nil)
		case "window-change":
			var dims struct{ W, H, PX, PY uint32 }
			if tty != nil && ssh.Unmarshal(req.Payload, &dims) == nil {
				size.Cols, size.Rows = uint16(dims.W), uint16(dims.H)
				pty.Setsize(tty, &size)
			}
			req.Reply(true, nil)
		case "exec":
			var payload struct{ Command string }
			if ssh.Unmarshal(req.Payload, &payload) != nil || tty != nil {
				return
			}
			var cmd *exec.Cmd
			var label string
			switch payload.Command {
			case "tmux new-session -A -s project":
				label = "START"
				cmd = m.command("new-session", "-A", "-s", "project", "/bin/sh", "-c", `printf 'Kaku  |  project\n\nRemote workspace ready.\n'; exec /bin/sleep 480`)
			case "tmux attach-session -t '=project'":
				label = "RESUME"
				cmd = m.command("attach-session", "-t", "=project")
			default:
				req.Reply(false, nil)
				return
			}
			tty, err = pty.StartWithSize(cmd, &size)
			if err != nil {
				req.Reply(false, nil)
				return
			}
			defer tty.Close()
			go cmd.Wait()
			req.Reply(true, nil)
			go io.Copy(ch, tty)
			go func() {
				// Ignore VT capability replies from the iOS renderer.
				reader := bufio.NewReader(io.LimitReader(ch, 8192))
				for {
					s, err := reader.ReadString('P')
					if err != nil {
						return
					}
					if strings.HasSuffix(s, "DROP") {
						transport.Close()
						return
					}
				}
			}()
			for i := 0; i < 60; i++ {
				time.Sleep(80 * time.Millisecond)
				out, err := m.command("list-clients", "-t", "=project", "-F", "#{client_pid} #{pane_pid}").Output()
				client, pid, ok := strings.Cut(strings.TrimSpace(string(out)), " ")
				if !ok || client != strconv.Itoa(cmd.Process.Pid) {
					continue
				}
				if _, e := strconv.Atoi(pid); err == nil && e == nil {
					m.command("set-option", "-t", "=project:", "status-right", label+"-PID-"+pid).Run()
					break
				}
			}
		default:
			req.Reply(false, nil)
		}
	}
}

func TestTmuxRecovery(t *testing.T) {
	if _, err := exec.LookPath("tmux"); err != nil {
		t.Skip("install tmux to check PTY recovery")
	}
	port, key, pin := newMuxFixture(t)
	const token = "token-project"
	id := "first"
	defer func() { handle(request{Action: "close", ID: id, Token: token}) }()
	handle(request{Action: "open", ID: id, Token: token, Host: "127.0.0.1", User: "tester", Port: port, Tmux: "project", Key: key, Passphrase: []byte(testPass)})
	var output string
	var pid string
	timeout := time.After(25 * time.Second)
	for {
		select {
		case <-timeout:
			t.Fatalf("recovery timed out: %q", output)
		case e := <-events:
			if e.ID != id {
				continue
			}
			switch e.Type {
			case "fingerprint":
				if id != "first" || !strings.HasSuffix(e.Value, pin) {
					t.Fatal("wrong host or fingerprint on resume")
				}
				handle(request{Action: "verify", ID: id, Allow: true})
			case "output":
				output += string(e.Data)
				match := regexp.MustCompile(`START-PID-([0-9]+)[^0-9]`).FindStringSubmatch(output)
				if id == "first" && pid == "" && len(match) == 2 {
					pid = match[1]
					handle(request{Action: "write", ID: id, Data: []byte("DROP")})
				} else if id == "second" && pid != "" && strings.Contains(output, "RESUME-PID-"+pid) {
					t.Logf("Verified same tmux pane PID %s across TCP loss and new key-authenticated SSH connection", pid)
					return
				}
			case "end":
				if id != "first" || !e.Retry || pid == "" {
					t.Fatalf("unexpected disconnect: %s", e.Value)
				}
				output = ""
				id = "second"
				handle(request{Action: "resume", ID: id, Token: token})
			}
		}
	}
}
