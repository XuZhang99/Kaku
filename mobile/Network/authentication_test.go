package main

import (
	"bytes"
	"encoding/pem"
	"net"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
)

func TestKeyFormats(t *testing.T) {
	_, private := fixtureKey(t)
	plain, err := ssh.MarshalPrivateKey(private, "test")
	if err != nil {
		t.Fatal(err)
	}
	encrypted, err := ssh.MarshalPrivateKeyWithPassphrase(private, "test", []byte(testPass))
	if err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name   string
		block  *pem.Block
		phrase string
		ok     bool
	}{
		{"unencrypted", plain, "", true}, {"encrypted", encrypted, testPass, true},
		{"wrong passphrase", encrypted, "incorrect", false}, {"missing passphrase", encrypted, "", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			data, phrase := pem.EncodeToMemory(tc.block), []byte(tc.phrase)
			method, err := credentials(request{Key: data, Passphrase: phrase})
			if (err == nil) != tc.ok || (method != nil) != tc.ok {
				t.Fatal("unexpected authentication result")
			}
			if !bytes.Equal(data, make([]byte, len(data))) || !bytes.Equal(phrase, make([]byte, len(phrase))) {
				t.Fatal("key buffers not cleared")
			}
		})
	}
	for _, invalid := range [][]byte{{}, []byte("ssh-ed25519 invalid"), make([]byte, 128*1024+1)} {
		if method, err := credentials(request{Key: invalid, Password: "do not fall back"}); method != nil || err == nil {
			t.Fatal("bad key accepted")
		}
	}
}

func TestTmuxNames(t *testing.T) {
	for _, name := range []string{"", "-v", "a b", "a;whoami", "a\n", "here:0", "$HOME", "'", "a.b", "*", strings.Repeat("x", 65)} {
		if _, err := tmuxCommand(name, true); err == nil {
			t.Fatalf("accepted %q", name)
		}
	}
	for _, name := range []string{"a", "a-b_1", strings.Repeat("Z", 64)} {
		if _, err := tmuxCommand(name, false); err != nil {
			t.Fatal(err)
		}
	}
}

func nextEvent(t *testing.T, id, kind string) event {
	t.Helper()
	timeout := time.After(8 * time.Second)
	for {
		select {
		case e := <-events:
			if e.ID != id {
				continue
			}
			if e.Type == kind {
				return e
			}
			if e.Type == "end" || e.Type == "fingerprint" {
				t.Fatalf("expected %s, received %s: %s", kind, e.Type, e.Value)
			}
		case <-timeout:
			t.Fatalf("timed out waiting for %s", kind)
		}
	}
}

func TestChangedHostBlocksLogin(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	var logins atomic.Int32
	cfg := func() *ssh.ServerConfig {
		host, _ := fixtureKey(t)
		s := &ssh.ServerConfig{PasswordCallback: func(m ssh.ConnMetadata, b []byte) (*ssh.Permissions, error) {
			logins.Add(1)
			return nil, nil
		}}
		s.AddHostKey(host)
		return s
	}
	first, second := cfg(), cfg()
	go func() {
		for _, s := range []*ssh.ServerConfig{first, second} {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go serveFixture(c, s)
		}
	}()
	const token = "pin-test"
	defer handle(request{Action: "close", ID: "pinB", Token: token})
	handle(request{Action: "open", ID: "pinA", Token: token, User: "tester", Password: "fixture", Host: "127.0.0.1", Port: ln.Addr().(*net.TCPAddr).Port})
	nextEvent(t, "pinA", "fingerprint")
	handle(request{Action: "verify", ID: "pinA", Allow: true})
	nextEvent(t, "pinA", "ready")
	handle(request{Action: "close", ID: "pinA"})
	nextEvent(t, "pinA", "end")
	handle(request{Action: "resume", ID: "pinB", Token: token, Host: "wrong.invalid"})
	result := nextEvent(t, "pinB", "end")
	if logins.Load() != 1 || result.Retry || !strings.Contains(result.Value, "host key changed") {
		t.Fatalf("unexpected sign-in after rotation: %s, logins: %d", result.Value, logins.Load())
	}
	handle(request{Action: "close", ID: "pinB", Token: token})
	handle(request{Action: "resume", ID: "pinC", Token: token})
	if result := nextEvent(t, "pinC", "end"); !strings.Contains(result.Value, "expired") {
		t.Fatal("closed token reused")
	}
}
