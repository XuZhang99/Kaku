package main

import (
	"context"
	"errors"
	"io"
	"net"
	"regexp"
	"strconv"
	"time"

	"golang.org/x/crypto/ssh"
	"tailscale.com/tsnet"
)

// Each tab gets an opaque token for the lifetime of the tab. The signer or
// password stays in process, scoped to the destination and verified host key.
type login struct {
	host, user, tmux, pin string
	port                  int
	tail                  bool
	auth                  ssh.AuthMethod
}

var tmuxName = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$`)

func tmuxCommand(name string, attach bool) (string, error) {
	if !tmuxName.MatchString(name) {
		return "", errors.New("Invalid tmux session name.")
	}
	if attach {
		return "tmux attach-session -t '=" + name + "'", nil
	}
	return "tmux new-session -A -s " + name, nil
}

func credentials(r request) (ssh.AuthMethod, error) {
	if r.Key != nil {
		defer clear(r.Key)
		defer clear(r.Passphrase)
		if len(r.Key) == 0 || len(r.Key) > 128*1024 || r.Password != "" {
			return nil, errors.New("Choose a valid private key up to 128 KB.")
		}
		signer, err := ssh.ParsePrivateKey(r.Key)
		var missing *ssh.PassphraseMissingError
		if errors.As(err, &missing) {
			if len(r.Passphrase) == 0 {
				return nil, errors.New("This private key requires a passphrase.")
			}
			signer, err = ssh.ParsePrivateKeyWithPassphrase(r.Key, r.Passphrase)
			if err != nil {
				return nil, errors.New("Could not unlock the key. Check its passphrase and format.")
			}
		}
		if err != nil {
			return nil, errors.New("Unsupported private key. Select an OpenSSH or PEM private key, not a .pub file.")
		}
		return ssh.PublicKeys(signer), nil
	}
	if r.Password != "" {
		return ssh.Password(r.Password), nil
	}
	return nil, nil
}

func (c *connection) run(r request, node *tsnet.Server, l login) {
	var result event
	if r.Action == "resume" {
		if l.pin == "" {
			result.Value = "Session credentials expired. Sign in again."
		}
	} else {
		auth, err := credentials(r)
		if err != nil {
			result.Value = err.Error()
		}
		l = login{host: r.Host, user: r.User, tmux: r.Tmux, pin: r.Pin, port: r.Port, tail: r.Tail, auth: auth}
	}
	r.Password, r.Key, r.Passphrase = "", nil, nil
	if result.Value == "" {
		result = c.shell(r, node, l)
	}
	state.Lock()
	if c.ctx.Err() != nil {
		result = event{Value: "Disconnected"}
	}
	c.cancel()
	delete(state.sessions, c.id)
	state.Unlock()
	result.Type, result.ID = "end", c.id
	events <- result
}

func (c *connection) shell(r request, node *tsnet.Server, l login) event {
	var exec string
	if r.Tmux != "" || r.Attach {
		var err error
		exec, err = tmuxCommand(r.Tmux, r.Attach)
		if err != nil {
			return event{Value: err.Error()}
		}
	}
	timeout, stop := context.WithTimeout(c.ctx, 20*time.Second)
	raw, err := dial(timeout, node, r)
	stop()
	if err != nil {
		return event{Value: "Cannot reach the SSH server. Check the host, port and network.", Retry: true}
	}
	defer raw.Close()
	stopClose := context.AfterFunc(c.ctx, func() { raw.Close() })
	defer stopClose()
	raw.SetDeadline(time.Now().Add(100 * time.Second))
	var rejected string
	config := &ssh.ClientConfig{User: r.User, HostKeyCallback: func(_ string, _ net.Addr, key ssh.PublicKey) error {
		pin := key.Type() + "\n" + ssh.FingerprintSHA256(key)
		if l.pin != "" {
			if l.pin == pin {
				return nil
			}
			rejected = "SSH host key changed. Verify the server independently before opening a new session."
			return errors.New(rejected)
		}
		c.send(event{Type: "fingerprint", Value: pin})
		select {
		case allow := <-c.verify:
			if allow {
				l.pin = pin
				return nil
			}
		case <-c.ctx.Done():
		case <-time.After(75 * time.Second):
		}
		rejected = "SSH host key was not accepted."
		return errors.New(rejected)
	}}
	if l.auth != nil {
		config.Auth = []ssh.AuthMethod{l.auth}
	}
	address := net.JoinHostPort(r.Host, strconv.Itoa(r.Port))
	transport, chans, reqs, err := ssh.NewClientConn(raw, address, config)
	if err != nil {
		if rejected != "" {
			return event{Value: rejected}
		}
		var network net.Error
		return event{Value: "SSH handshake or sign-in failed.", Retry: errors.As(err, &network) || errors.Is(err, io.EOF)}
	}
	client := ssh.NewClient(transport, chans, reqs)
	defer client.Close()
	session, err := client.NewSession()
	if err != nil {
		return event{Value: "Cannot open a session."}
	}
	defer session.Close()
	session.Stdout, session.Stderr = c, c
	in, err := session.StdinPipe()
	if err != nil {
		return event{Value: "SSH input unavailable."}
	}
	if session.RequestPty("xterm-256color", max(r.Rows, 2), max(r.Cols, 10), ssh.TerminalModes{ssh.ECHO: 1}) != nil {
		return event{Value: "The server refused the terminal."}
	}
	if exec != "" {
		if err = session.Start(exec); err != nil {
			return event{Value: "Server refused tmux. Check the remote installation."}
		}
	} else if session.Shell() != nil {
		return event{Value: "The server refused the shell."}
	}
	raw.SetDeadline(time.Time{})
	state.Lock()
	if c.ctx.Err() == nil {
		c.client = client
		if r.Token != "" {
			state.saved[r.Token] = l
		}
	}
	state.Unlock()
	c.send(event{Type: "ready", Value: l.pin})
	done := make(chan error, 1)
	go func() { done <- session.Wait() }()
	ctx, cancel := context.WithCancel(c.ctx)
	defer cancel()
	go keepAlive(ctx, c.probe, client, raw)
	lost := event{Value: "Connection lost.", Retry: true}
	for {
		select {
		case <-c.ctx.Done():
			return event{Value: "Disconnected"}
		case err := <-done:
			if err == nil {
				return event{Value: "Session ended"}
			}
			var exit *ssh.ExitError
			if !errors.As(err, &exit) {
				return lost
			}
			if r.Tmux != "" {
				return event{Value: "tmux exited. Check that tmux is installed and the named session still exists."}
			}
			return event{Value: "Remote shell exited."}
		case msg := <-c.input:
			if msg.Action == "resize" {
				err = session.WindowChange(max(msg.Rows, 2), max(msg.Cols, 10))
			} else {
				_, err = in.Write(msg.Data)
			}
			if err != nil {
				return lost
			}
		}
	}
}

// A negative reply also proves the server is alive. Close the underlying
// socket on timeout to unblock Wait, SendRequest and any pending writes.
func keepAlive(ctx context.Context, probe <-chan struct{}, client *ssh.Client, raw net.Conn) {
	tick := time.NewTicker(25 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-probe:
		case <-tick.C:
		}
		deadline := time.AfterFunc(10*time.Second, func() { raw.Close() })
		_, _, err := client.SendRequest("keepalive@openssh.com", true, nil)
		deadline.Stop()
		if err != nil {
			raw.Close()
			return
		}
	}
}
