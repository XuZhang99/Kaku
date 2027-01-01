package main

import "C"
import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"sync"
	"time"

	"golang.org/x/crypto/ssh"
	"tailscale.com/ipn"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/ipn/store"
	"tailscale.com/tsnet"
	"tailscale.com/types/logger"
)

func main() {}

type request struct {
	Action, Dir, Host, User, Password, ID string
	Token, Tmux, Pin                      string
	Key, Passphrase                       []byte
	Attach                                bool
	Port, Cols, Rows                      int
	Data                                  []byte
	Tail, Allow, AutoStart                bool
	File                                  *fileRequest
}
type peer struct {
	Name, IP string
	Online   bool
}
type event struct {
	Type  string
	File  *fileReply `json:",omitempty"`
	ID    string     `json:",omitempty"`
	Value string     `json:",omitempty"`
	Data  []byte     `json:",omitempty"`
	Login string     `json:",omitempty"`
	Retry bool       `json:",omitempty"`
	Peers []peer     `json:",omitempty"`
}

var events = make(chan event, 64)
var state struct {
	sync.Mutex
	node     *tsnet.Server
	stopNode context.CancelFunc
	sessions map[string]*connection
	saved    map[string]login
}

//export KakuNext
func KakuNext() *C.char {
	b, _ := json.Marshal(<-events)
	return C.CString(string(b))
}

//export KakuCommand
func KakuCommand(raw *C.char) {
	var r request
	if json.Unmarshal([]byte(C.GoString(raw)), &r) == nil {
		handle(r)
	}
}

func handle(r request) {
	state.Lock()
	defer state.Unlock()
	switch r.Action {
	case "start":
		if state.stopNode != nil || r.Dir == "" {
			return
		}
		node := &tsnet.Server{Dir: r.Dir, Hostname: "kaku-mobile", UserLogf: logger.Discard}
		ctx, stop := context.WithCancel(context.Background())
		state.stopNode = stop
		go monitor(ctx, node, r.AutoStart)
	case "stop":
		for _, c := range state.sessions {
			if c.tail {
				c.cancel()
			}
		}
		for token, l := range state.saved {
			if l.tail {
				delete(state.saved, token)
			}
		}
		if state.stopNode != nil {
			state.stopNode()
		}
	case "open", "resume":
		if r.ID == "" || state.sessions[r.ID] != nil {
			return
		}
		if state.sessions == nil {
			state.sessions = make(map[string]*connection)
			state.saved = make(map[string]login)
		}
		var l login
		if r.Action == "resume" {
			// Restoring only takes a token and dimensions, never a new destination.
			l = state.saved[r.Token]
			r.Host, r.User, r.Port, r.Tail = l.host, l.user, l.port, l.tail
			r.Tmux, r.Pin, r.Attach = l.tmux, l.pin, l.tmux != ""
		}
		ctx, cancel := context.WithCancel(context.Background())
		c := &connection{ctx: ctx, cancel: cancel, id: r.ID, tail: r.Tail, verify: make(chan bool, 1), input: make(chan request, 128), probe: make(chan struct{}, 1)}
		state.sessions[r.ID] = c
		go c.run(r, state.node, l)
	default:
		if r.Action == "close" {
			delete(state.saved, r.Token)
		}
		c := state.sessions[r.ID]
		if c == nil {
			return
		}
		switch r.Action {
		case "file":
			c.startFile(r.File)
		case "cancelFile":
			if r.File != nil {
				if cancel := c.files[r.File.ID]; cancel != nil {
					cancel()
				}
			}
		case "probe":
			select {
			case c.probe <- struct{}{}:
			default:
			}
		case "verify":
			select {
			case c.verify <- r.Allow:
			default:
			}
		case "close":
			c.cancel()
		case "write", "resize":
			// Never stall the UI or silently lose keystrokes on a wedged socket.
			select {
			case c.input <- r:
			default:
				c.cancel()
			}
		}
	}
}

func listPeers(st *ipnstate.Status) []peer {
	var out []peer
	for _, p := range st.Peer {
		if len(p.TailscaleIPs) == 0 || p.Expired {
			continue
		}
		out = append(out, peer{p.HostName, p.TailscaleIPs[0].String(), p.Online})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Online != out[j].Online {
			return out[i].Online
		}
		if out[i].Name != out[j].Name {
			return out[i].Name < out[j].Name
		}
		return out[i].IP < out[j].IP
	})
	return out
}

// savedProfile opens tsnet's existing store without starting a node. The state
// file alone can also be left by an unfinished browser sign-in.
func savedProfile(dir string) (ipn.StateStore, error) {
	path := filepath.Join(dir, "tailscaled.state")
	info, err := os.Stat(path)
	if errors.Is(err, os.ErrNotExist) || err == nil && info.Size() == 0 {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	db, err := store.New(logger.Discard, path)
	if err != nil {
		return nil, err
	}
	profile, err := db.ReadState(ipn.CurrentProfileStateKey)
	if errors.Is(err, ipn.ErrStateNotExist) || err == nil && len(profile) == 0 {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	data, err := db.ReadState(ipn.StateKey(profile))
	if err != nil {
		return nil, err
	}
	var prefs ipn.Prefs
	if err := ipn.PrefsFromBytes(data, &prefs); err != nil {
		return nil, err
	}
	if prefs.LoggedOut || prefs.Persist == nil || prefs.Persist.NodeID == "" {
		return nil, nil
	}
	return db, nil
}

func monitor(ctx context.Context, node *tsnet.Server, automatic bool) {
	end := "Off"
	defer func() {
		node.Close()
		state.Lock()
		if ctx.Err() != nil {
			end = "Off"
		}
		state.node = nil
		state.stopNode = nil
		state.Unlock()
		events <- event{Type: "network", Value: end}
	}()
	if automatic {
		db, err := savedProfile(node.Dir)
		if err != nil {
			end = "Could not read Tailscale profile"
			return
		}
		if db == nil || ctx.Err() != nil {
			return
		}
		node.Store = db
	}
	client, err := node.LocalClient()
	if err != nil {
		end = "Could not start Tailscale"
		return
	}
	// Do not expose a partially initialized server to SSH dialers.
	state.Lock()
	state.node = node
	state.Unlock()
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for {
		probe, cancel := context.WithTimeout(ctx, 5*time.Second)
		st, err := client.Status(probe)
		cancel()
		if ctx.Err() != nil {
			return
		}
		e := event{Type: "network", Value: "Reconnecting"}
		if err == nil {
			e.Value = st.BackendState
			if st.BackendState == "NeedsLogin" {
				e.Login = st.AuthURL
			}
			if st.BackendState == "Running" {
				e.Peers = listPeers(st)
			}
		}
		select {
		case events <- e:
		case <-ctx.Done():
			return
		}
		select {
		case <-ticker.C:
		case <-ctx.Done():
			return
		}
	}
}

func dial(ctx context.Context, node *tsnet.Server, r request) (net.Conn, error) {
	if r.Host == "" || r.User == "" || r.Port < 1 || r.Port > 65535 {
		return nil, errors.New("Invalid SSH destination")
	}
	address := net.JoinHostPort(r.Host, strconv.Itoa(r.Port))
	if !r.Tail {
		return (&net.Dialer{}).DialContext(ctx, "tcp", address)
	}
	// Revalidate against the live peer list. Do not resolve a typed public
	// name or fall back to the host interface on this path.
	ip, err := netip.ParseAddr(r.Host)
	if err != nil || node == nil {
		return nil, errors.New("Select a Tailscale peer")
	}
	client, err := node.LocalClient()
	if err != nil {
		return nil, err
	}
	st, err := client.Status(ctx)
	if err != nil {
		return nil, err
	}
	if st.BackendState == "Running" {
		for _, p := range listPeers(st) {
			if p.IP == ip.String() {
				return node.Dial(ctx, "tcp", address)
			}
		}
	}
	return nil, errors.New("Peer no longer available")
}

type connection struct {
	ctx    context.Context
	cancel context.CancelFunc
	id     string
	tail   bool
	verify chan bool
	input  chan request
	probe  chan struct{}
	client *ssh.Client
	files  map[string]context.CancelFunc
}

func (c *connection) send(e event) bool {
	e.ID = c.id
	select {
	case events <- e:
		return true
	case <-c.ctx.Done():
		return false
	}
}

func (c *connection) Write(p []byte) (int, error) {
	if !c.send(event{Type: "output", Data: append([]byte(nil), p...)}) {
		return 0, io.ErrClosedPipe
	}
	return len(p), nil
}
