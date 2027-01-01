package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
	"tailscale.com/net/netns"
	"tailscale.com/tailcfg"
	"tailscale.com/tsnet"
	"tailscale.com/tstest/integration"
	"tailscale.com/tstest/integration/testcontrol"
	"tailscale.com/types/logger"
)

// Accept only the fixed test exchange. Nothing from this channel is executed.
func serveFixture(conn net.Conn, config *ssh.ServerConfig) {
	defer conn.Close()
	transport, chans, reqs, err := ssh.NewServerConn(conn, config)
	if err != nil {
		return
	}
	defer transport.Close()
	go ssh.DiscardRequests(reqs)
	files := sftp.InMemHandler()
	for opening := range chans {
		if opening.ChannelType() != "session" {
			opening.Reject(ssh.UnknownChannelType, "sessions only")
			continue
		}
		ch, requests, err := opening.Accept()
		if err != nil {
			return
		}
		go serveChannel(ch, requests, files)
	}
}

func serveChannel(ch ssh.Channel, requests <-chan *ssh.Request, files sftp.Handlers) {
	defer ch.Close()
	for req := range requests {
		switch req.Type {
		case "pty-req", "window-change":
			req.Reply(true, nil)
		case "exec":
			var message struct{ Command string }
			want, _ := diffCommand("/home/tester/project", "unstaged")
			if ssh.Unmarshal(req.Payload, &message) != nil || message.Command != want {
				req.Reply(false, nil)
				return
			}
			req.Reply(true, nil)
			fmt.Fprint(ch, "diff --git a/Build.swift b/Build.swift\nindex 827ab66..932c0bd 100644\n--- a/Build.swift\n+++ b/Build.swift\n@@ -4,3 +4,3 @@ struct Build {\n     let name: String\n-    let count: String\n+    let count: Int\n     func summary() -> String {\n")
			ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Status uint32 }{0}))
			return
		case "subsystem":
			var message struct{ Name string }
			if ssh.Unmarshal(req.Payload, &message) != nil || message.Name != "sftp" {
				req.Reply(false, nil)
				return
			}
			req.Reply(true, nil)
			server := sftp.NewRequestServer(ch, files)
			defer server.Close()
			_ = server.Serve()
			return
		case "shell":
			req.Reply(true, nil)
			fmt.Fprint(ch, "\x1b[32mRemote terminal ready\x1b[0m\r\n$ ")
			go func() {
				expect := func(s string) bool {
					buf := make([]byte, len(s))
					_, err := io.ReadFull(ch, buf)
					return err == nil && string(buf) == s
				}
				if !expect("echo kaku\r") {
					return
				}
				fmt.Fprint(ch, "echo kaku\r\n\x1b[35mKAKU-SSH-OK\x1b[0m\r\n$ ")
				if !expect("\x04") || !expect("echo test") || !expect("codex resume") || !expect("claude --continue") {
					return
				}
				fmt.Fprint(ch, "\r\nCLI shortcuts received\r\n\x1b[?2004h")
				if !expect("\x1b[200~if true; then\n\techo 测试\nfi\x1b[201~") {
					return
				}
				if !expect("\x1b[200~检查测试\n第二行\x1b[201~") || !expect("\x1b[200~/diff\x1b[201~") {
					return
				}
				fmt.Fprint(ch, "Draft received\r\n\x1b[?2004l")
				// With forwarding enabled, a draft and slash command must
				// still arrive verbatim. Inspect the subsequent launch as
				// data only, and send a fixed browser request over SSH.
				if !expect("codex/diff") {
					return
				}
				launch, err := bufio.NewReader(io.LimitReader(ch, 2048)).ReadString('\r')
				match := regexp.MustCompile(`\\033]7502;([0-9A-F-]{36});%s`).FindStringSubmatch(launch)
				if err != nil || len(match) != 2 || !strings.HasPrefix(launch, "sh -c ") ||
					!strings.HasSuffix(launch, " codex resume --last\r") || strings.Contains(launch, "\n") {
					return
				}
				fmt.Fprintf(ch, "\x1b]7502;%s;https://example.org/issue/42?a=1&b=2\x07", match[1])
				if !expect("DONE") {
					return
				}
				fmt.Fprint(ch, "\x1b]7501;?\x07\x1b[c")
				if !expect("\x1b]7501;?\x1b\\\x1b[?65") {
					return
				}
				for i := 0; i < 60; i++ {
					var b [1]byte
					if _, err := io.ReadFull(ch, b[:]); err != nil {
						return
					}
					if b[0] == 'c' {
						fmt.Fprint(ch, "Session intact\r\n$ \x1b]7;file://build-mac/home/tester/project\x07")
						fmt.Fprint(ch, "\x1b]7501;state=working:app=claude-code\x07")
						fmt.Fprint(ch, "\x1b]7501;state=blocked:app=claude-code:kind=permission:progress=40:title=UmV2aWV3IGNvZGU=:msg=UmV2aWV3IHRoZSBjaGFuZ2VzPw==\x07")
						if expect("'/work/Build.swift'") && expect("VERIFY") {
							fmt.Fprint(ch, "Path inserted\r\n")
						}
						return
					}
				}
			}()
		default:
			req.Reply(false, nil)
		}
	}
}

func TestTailnet(t *testing.T) {
	netns.SetEnabled(false)
	defer netns.SetEnabled(true)
	control := &testcontrol.Server{DERPMap: integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"), DNSConfig: &tailcfg.DNSConfig{Proxied: true}, MagicDNSDomain: "test.ts.net", Logf: logger.Discard}
	control.HTTPTestServer = httptest.NewServer(control)
	defer control.HTTPTestServer.Close()
	url := control.HTTPTestServer.URL
	s := &tsnet.Server{Dir: t.TempDir(), Hostname: "build-mac", ControlURL: url, Ephemeral: true, UserLogf: logger.Discard}
	defer s.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
	defer cancel()
	status, err := s.Up(ctx)
	if err != nil {
		t.Fatal(err)
	}
	host := status.TailscaleIPs[0].String()
	ln, err := s.Listen("tcp", ":2222")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}
	cfg := &ssh.ServerConfig{NoClientAuth: true}
	cfg.AddHostKey(signer)
	pin := ssh.FingerprintSHA256(signer.PublicKey())
	var privateKey []byte
	if os.Getenv("KAKU_SIM_FIXTURE") == "" {
		cfg, privateKey, pin = fixtureIdentity(t)
	}
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			go serveFixture(conn, cfg)
		}
	}()
	if file := os.Getenv("KAKU_SIM_FIXTURE"); file != "" {
		// A remote preview must never request its own external resources.
		sink := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_ = os.WriteFile(file+".fetched", []byte(r.URL.Path), 0600)
			w.WriteHeader(http.StatusNoContent)
		}))
		defer sink.Close()
		port, identity, muxPin := newMuxFixture(t)
		if err := os.WriteFile(file+".key", identity, 0600); err != nil {
			t.Fatal(err)
		}
		passwordPort, passwordPin := newPasswordFixture(t, nil)
		fixture := fmt.Sprintf("%s\n%s\n%s\n%d\n%s\n%d\n%s\n%s\n", url, host, pin, port, muxPin, passwordPort, passwordPin, sink.URL)
		if err := os.WriteFile(file, []byte(fixture), 0600); err != nil {
			t.Fatal(err)
		}
		for i := 0; i < 600; i++ {
			if _, err := os.Stat(file); os.IsNotExist(err) {
				return
			}
			time.Sleep(time.Second)
		}
		return
	}
	t.Setenv("TS_CONTROL_URL", url)
	handle(request{Action: "start", Dir: t.TempDir()})
	defer stopAndWait(t)
	opened, verified := false, false
	for {
		select {
		case e := <-events:
			switch e.Type {
			case "network":
				for _, p := range e.Peers {
					if !opened && p.IP == host && p.Name == "build-mac" {
						t.Log("Tailscale peer discovered")
						opened = true
						handle(request{Action: "open", ID: "1", User: "tester", Key: privateKey, Passphrase: []byte(testPass), Host: p.IP, Tail: true, Port: 2222, Rows: 24, Cols: 80})
					}
				}
			case "fingerprint":
				if !strings.HasSuffix(e.Value, pin) {
					t.Fatal("unexpected host key")
				}
				verified = true
				handle(request{Action: "verify", ID: e.ID, Allow: true})
			case "ready":
				if !verified {
					t.Fatal("SSH ready before verification")
				}
				handle(request{Action: "resize", ID: e.ID, Rows: 32, Cols: 120})
				handle(request{Action: "write", ID: e.ID, Data: []byte("echo kaku\r")})
			case "output":
				if bytes.Contains(e.Data, []byte("KAKU-SSH-OK")) {
					t.Log("Encrypted key authentication and SSH PTY over tsnet verified")
					return
				}
			case "end":
				t.Fatalf("unexpected close: %s", e.Value)
			}
		case <-ctx.Done():
			t.Fatal("timed out")
		}
	}
}

func TestNoFallback(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	for _, host := range []string{"127.0.0.1", "localhost", "100.100.100.101"} {
		_, err := dial(context.Background(), nil, request{Tail: true, Host: host, Port: listener.Addr().(*net.TCPAddr).Port, User: "tester"})
		if err == nil {
			t.Fatal("unexpected direct dial")
		}
	}
}

func TestAutoStartWithoutLogin(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "tailscaled.state")
	for _, tc := range []struct{ state, want string }{
		{"", "Off"},
		{"{}", "Off"},
		{"invalid", "Could not read Tailscale profile"},
	} {
		if tc.state != "" {
			if err := os.WriteFile(path, []byte(tc.state), 0600); err != nil {
				t.Fatal(err)
			}
		}
		handle(request{Action: "start", Dir: dir, AutoStart: true})
		select {
		case e := <-events:
			if e.Type != "network" || e.Value != tc.want || e.Login != "" {
				t.Fatalf("unexpected startup event %q %q", e.Type, e.Value)
			}
		case <-time.After(5 * time.Second):
			t.Fatal("startup did not settle")
		}
		data, err := os.ReadFile(path)
		if tc.state == "" && !os.IsNotExist(err) || string(data) != tc.state {
			t.Fatal("startup changed unconfigured state")
		}
	}
}

func TestLogin(t *testing.T) {
	control := &testcontrol.Server{RequireAuth: true, DERPMap: integration.RunDERPAndSTUN(t, logger.Discard, "127.0.0.1"), Logf: logger.Discard}
	control.HTTPTestServer = httptest.NewServer(control)
	defer control.HTTPTestServer.Close()
	url := control.HTTPTestServer.URL
	t.Setenv("TS_CONTROL_URL", url)
	dir := t.TempDir()
	handle(request{Action: "start", Dir: dir})
	defer func() {
		state.Lock()
		started := state.stopNode != nil
		state.Unlock()
		if started {
			stopAndWait(t)
		}
	}()
	approved, restarted := false, false
	timer := time.NewTimer(30 * time.Second)
	defer timer.Stop()
	for {
		select {
		case e := <-events:
			if e.Type != "network" {
				continue
			}
			if restarted && (e.Login != "" || e.Value == "Off" || strings.HasPrefix(e.Value, "Could not")) {
				t.Fatalf("automatic reconnect failed in state %q", e.Value)
			}
			if !approved && strings.HasPrefix(e.Login, url+"/auth/") {
				if db, err := savedProfile(dir); err != nil || db != nil {
					t.Fatal("unfinished login was treated as a saved device")
				}
				approved = control.CompleteAuth(e.Login)
			}
			if e.Value == "Running" {
				if !approved {
					t.Fatal("missing interactive login")
				}
				if !restarted {
					stopAndWait(t)
					restarted = true
					handle(request{Action: "start", Dir: dir, AutoStart: true})
					continue
				}
				t.Log("Reconnected with the saved Tailscale identity without another sign-in")
				return
			}
		case <-timer.C:
			t.Fatal("login timeout")
		}
	}
}

func stopAndWait(t *testing.T) {
	t.Helper()
	handle(request{Action: "stop"})
	timer := time.NewTimer(12 * time.Second)
	defer timer.Stop()
	for {
		select {
		case e := <-events:
			if e.Type == "network" && e.Value == "Off" {
				return
			}
		case <-timer.C:
			t.Fatal("Tailscale failed to stop")
		}
	}
}

func newPasswordFixture(t *testing.T, received chan<- struct{}) (int, string) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	_, key, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}
	cfg := &ssh.ServerConfig{PasswordCallback: func(m ssh.ConnMetadata, b []byte) (*ssh.Permissions, error) {
		if m.User() != "tester" || string(b) != "test-only" {
			return nil, fmt.Errorf("bad test credentials")
		}
		if received != nil {
			received <- struct{}{}
		}
		return nil, nil
	}}
	cfg.AddHostKey(signer)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go serveFixture(c, cfg)
		}
	}()
	return ln.Addr().(*net.TCPAddr).Port, ssh.FingerprintSHA256(signer.PublicKey())
}

func TestDirectPassword(t *testing.T) {
	received := make(chan struct{}, 2)
	port, pin := newPasswordFixture(t, received)
	for _, allow := range []bool{false, true} {
		id := fmt.Sprint("direct-", allow)
		handle(request{Action: "open", ID: id, User: "tester", Password: "test-only", Host: "127.0.0.1", Port: port, Rows: 24, Cols: 80})
		timeout := time.After(10 * time.Second)
		ready := false
		done := false
		for !done {
			select {
			case <-timeout:
				t.Fatal("direct SSH timeout")
			case e := <-events:
				if e.ID != id {
					continue
				}
				switch e.Type {
				case "fingerprint":
					if !strings.HasSuffix(e.Value, pin) {
						t.Fatal("unexpected key")
					}
					handle(request{Action: "verify", ID: id, Allow: allow})
				case "ready":
					ready = true
					handle(request{Action: "close", ID: id})
				case "end":
					done = true
				}
			}
		}
		if ready != allow || (len(received) > 0) != allow {
			t.Fatal("host verification did not gate authentication")
		}
	}
}
