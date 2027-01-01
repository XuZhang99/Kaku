package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
)

const (
	maxText     = 512 << 10
	maxTransfer = 256 << 20
	maxEntries  = 10000
)

type fileRequest struct {
	ID       string `json:"id"`
	Kind     string `json:"kind"`
	Path     string `json:"path"`
	Name     string `json:"name,omitempty"`
	Temp     string `json:"temp,omitempty"`
	Revision string `json:"revision,omitempty"`
	Data     []byte `json:"data,omitempty"`
}

type fileEntry struct {
	Name string `json:"name"`
	Kind string `json:"kind"`
	Size int64  `json:"size"`
	Date int64  `json:"date"`
}

type fileReply struct {
	Truncated bool        `json:"truncated,omitempty"`
	ID        string      `json:"id"`
	Error     string      `json:"error,omitempty"`
	Path      string      `json:"path,omitempty"`
	Entries   []fileEntry `json:"entries,omitempty"`
	Revision  string      `json:"revision,omitempty"`
	Data      []byte      `json:"data,omitempty"`
	Bytes     int64       `json:"bytes,omitempty"`
	Total     int64       `json:"total,omitempty"`
}

// Called under state.Lock. Each operation has a separate SSH channel on the
// verified connection. Cancelling a transfer must leave the PTY usable.
func (c *connection) startFile(r *fileRequest) {
	if r == nil || r.ID == "" {
		return
	}
	if _, exists := c.files[r.ID]; exists {
		return
	}
	if c.client == nil || len(c.files) >= 4 {
		go c.send(event{Type: "file", File: &fileReply{ID: r.ID, Error: "SSH unavailable or busy. Try again."}})
		return
	}
	if c.files == nil {
		c.files = make(map[string]context.CancelFunc)
	}
	limit := 30 * time.Second
	if r.Kind == "upload" || r.Kind == "download" {
		limit = 10 * time.Minute
	}
	ctx, cancel := context.WithTimeout(c.ctx, limit)
	c.files[r.ID] = cancel
	client := c.client
	go func() {
		defer func() {
			cancel()
			state.Lock()
			delete(c.files, r.ID)
			state.Unlock()
		}()
		report := func(n, total int64) {
			c.send(event{Type: "transfer", File: &fileReply{ID: r.ID, Bytes: n, Total: total}})
		}
		reply, err := remoteOperation(ctx, client, *r, report)
		if err != nil {
			reply = fileReply{Error: fileMessage(ctx, err)}
		}
		reply.ID = r.ID
		c.send(event{Type: "file", File: &reply})
	}()
}

type problem string

func (p problem) Error() string { return string(p) }

func fileMessage(ctx context.Context, err error) string {
	var detail problem
	switch {
	case errors.Is(ctx.Err(), context.Canceled):
		return "Cancelled."
	case errors.Is(ctx.Err(), context.DeadlineExceeded):
		return "The server took too long to respond."
	case errors.As(err, &detail):
		return detail.Error()
	case errors.Is(err, os.ErrExist):
		return "This name already exists. Choose another name."
	case errors.Is(err, os.ErrNotExist):
		return "File or folder not found."
	case errors.Is(err, os.ErrPermission):
		return "Permission denied."
	default:
		return "The server could not complete the operation. Check the path and permissions."
	}
}

func remoteOperation(ctx context.Context, client *ssh.Client, r fileRequest, report func(int64, int64)) (fileReply, error) {
	session, err := client.NewSession()
	if err != nil {
		return fileReply{}, problem("Could not open another SSH channel.")
	}
	defer session.Close()
	// Give the copy loop time to remove partial files on cancellation. A
	// stalled channel is closed independently of all other channels.
	stop := context.AfterFunc(ctx, func() {
		time.AfterFunc(2*time.Second, func() { session.Close() })
	})
	defer stop()
	if ctx.Err() != nil {
		return fileReply{}, ctx.Err()
	}
	if r.Kind == "diff" {
		return loadDiff(ctx, session, r)
	}
	out, err := session.StdoutPipe()
	if err != nil {
		return fileReply{}, err
	}
	in, err := session.StdinPipe()
	if err != nil {
		return fileReply{}, err
	}
	if err = session.RequestSubsystem("sftp"); err != nil {
		return fileReply{}, problem("This SSH server does not offer SFTP.")
	}
	fs, err := sftp.NewClientPipe(out, in, sftp.UseConcurrentWrites(true), sftp.MaxConcurrentRequestsPerFile(8))
	if err != nil {
		return fileReply{}, problem("Could not start SFTP on this server.")
	}
	defer fs.Close()
	return runFile(ctx, fs, r, report)
}

func printable(s string) bool {
	return utf8.ValidString(s) && len(s) <= 4096 && !strings.ContainsFunc(s, func(r rune) bool {
		return unicode.IsControl(r) || unicode.Is(unicode.Bidi_Control, r)
	})
}

func validItem(s string) bool {
	return s != "" && s != "." && s != ".." && !strings.Contains(s, "/") && len(s) <= 255 && printable(s)
}

func resolveRemote(fs *sftp.Client, p string) (string, error) {
	if !printable(p) {
		return "", problem("Invalid remote path.")
	}
	if path.IsAbs(p) {
		return path.Clean(p), nil
	}
	base, err := fs.Getwd()
	if err != nil || !path.IsAbs(base) || !printable(base) {
		return "", problem("The server did not supply a working directory.")
	}
	if p == "~" {
		return base, nil
	}
	return path.Join(base, strings.TrimPrefix(p, "~/")), nil
}

func runFile(ctx context.Context, fs *sftp.Client, r fileRequest, report func(int64, int64)) (fileReply, error) {
	p, err := resolveRemote(fs, r.Path)
	if err != nil {
		return fileReply{}, err
	}
	reply := fileReply{Path: p}
	switch r.Kind {
	case "list":
		entries, err := fs.ReadDirContext(ctx, p)
		if err != nil {
			return fileReply{}, err
		}
		if len(entries) > maxEntries {
			return fileReply{}, problem("This directory has over 10,000 entries. Open a subdirectory by path.")
		}
		for _, item := range entries {
			if !validItem(item.Name()) {
				continue
			}
			kind := "other"
			switch {
			case item.IsDir():
				kind = "folder"
			case item.Mode()&os.ModeSymlink != 0:
				kind = "link"
			case item.Mode().IsRegular():
				kind = "file"
			}
			reply.Entries = append(reply.Entries, fileEntry{
				Name: item.Name(), Kind: kind, Size: item.Size(), Date: item.ModTime().Unix(),
			})
		}
		return reply, nil
	case "read":
		reply.Data, reply.Revision, _, err = readText(fs, p)
	case "save":
		if r.Revision == "" {
			return fileReply{}, problem("Reopen the file before saving.")
		}
		fallthrough
	case "upload", "create", "mkdir", "rename":
		if r.Kind != "save" {
			if !validItem(r.Name) {
				return fileReply{}, problem("Choose a name without slashes or control characters.")
			}
			folder := p
			if r.Kind == "rename" {
				if p == "/" {
					return fileReply{}, problem("Cannot rename the root folder.")
				}
				folder = path.Dir(p)
			}
			reply.Path = path.Join(folder, r.Name)
			if _, statErr := fs.Lstat(reply.Path); !errors.Is(statErr, os.ErrNotExist) {
				if statErr == nil {
					statErr = os.ErrExist
				}
				return fileReply{}, statErr
			}
		}
		switch r.Kind {
		case "mkdir":
			err = fs.Mkdir(reply.Path)
		case "rename":
			err = fs.Rename(p, reply.Path)
		case "save", "create", "upload":
			reply.Revision, err = remoteWrite(ctx, fs, reply.Path, r, report)
		}
	case "download":
		err = download(ctx, fs, p, r.Temp, report)
	default:
		err = problem("Unsupported file operation.")
	}
	return reply, err
}

func regular(fs *sftp.Client, p string, limit int64) (os.FileInfo, error) {
	info, err := fs.Lstat(p)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() {
		return nil, problem("Open a regular file. Links and special files are excluded.")
	}
	if info.Size() < 0 || info.Size() > limit {
		if limit == maxText {
			return nil, problem("Preview supports UTF-8 text up to 512 KB. Use Download for larger files.")
		}
		return nil, problem("Transfers are limited to 256 MB.")
	}
	return info, nil
}

func revision(data []byte) string {
	return fmt.Sprintf("%x", sha256.Sum256(data))
}

func readText(fs *sftp.Client, p string) ([]byte, string, os.FileMode, error) {
	info, err := regular(fs, p, maxText)
	if err != nil {
		return nil, "", 0, err
	}
	f, err := fs.Open(p)
	if err != nil {
		return nil, "", 0, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, maxText+1))
	if err != nil {
		return nil, "", 0, err
	}
	if len(data) > maxText || !utf8.Valid(data) || bytes.IndexByte(data, 0) != -1 {
		return nil, "", 0, problem("Preview supports UTF-8 text up to 512 KB. Use Download for other files.")
	}
	return data, revision(data), info.Mode().Perm(), nil
}

// Only the app generates these names. The server supplies no local path.
func stagingPath(name string) (string, error) {
	if !validItem(name) || !strings.HasPrefix(name, "kaku-transfer-") || len(name) < 30 {
		return "", problem("Invalid transfer location.")
	}
	return filepath.Join(os.TempDir(), name), nil
}

func download(ctx context.Context, fs *sftp.Client, p, temp string, report func(int64, int64)) error {
	target, err := stagingPath(temp)
	if err != nil {
		return err
	}
	info, err := regular(fs, p, maxTransfer)
	if err != nil {
		return err
	}
	in, err := fs.Open(p)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(target, os.O_CREATE|os.O_WRONLY|os.O_EXCL, 0600)
	if err != nil {
		return problem("Cannot create a temporary file on this device.")
	}
	err = copyFile(ctx, out, in, info.Size(), report)
	if closeErr := out.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		os.Remove(target)
	}
	return err
}

func remoteWrite(ctx context.Context, fs *sftp.Client, p string, r fileRequest, report func(int64, int64)) (string, error) {
	var in io.Reader
	var size int64
	mode := os.FileMode(0600)
	if r.Kind == "upload" {
		local, err := stagingPath(r.Temp)
		if err != nil {
			return "", err
		}
		info, err := os.Lstat(local)
		if err != nil || !info.Mode().IsRegular() || info.Size() > maxTransfer {
			return "", problem("Choose a local file up to 256 MB.")
		}
		f, err := os.Open(local)
		if err != nil {
			return "", problem("Cannot open the local file.")
		}
		defer f.Close()
		size, in = info.Size(), f
	} else {
		if len(r.Data) > maxText || !utf8.Valid(r.Data) || bytes.IndexByte(r.Data, 0) != -1 {
			return "", problem("Editing requires UTF-8 text up to 512 KB.")
		}
		size, in = int64(len(r.Data)), bytes.NewReader(r.Data)
	}
	if r.Kind == "save" {
		if _, ok := fs.HasExtension("posix-rename@openssh.com"); !ok {
			return "", problem("Atomic replacement unavailable on this server. Save a copy instead.")
		}
		info, err := regular(fs, p, maxText)
		if err != nil {
			return "", err
		}
		mode = info.Mode().Perm()
	}
	tmp := path.Join(path.Dir(p), ".kaku-"+rand.Text()+".tmp")
	f, err := fs.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_EXCL)
	if err != nil {
		return "", err
	}
	published := false
	defer func() {
		if !published {
			fs.Remove(tmp)
		}
	}()
	if err = fs.Chmod(tmp, 0600); err == nil {
		err = copyFile(ctx, f, in, size, report)
	}
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return "", err
	}
	if r.Kind == "save" {
		// Compare again immediately before replacement, after the upload.
		_, version, currentMode, err := readText(fs, p)
		if err != nil {
			return "", err
		}
		if version != r.Revision || currentMode != mode {
			return "", problem("The file changed on the server. Reload it or save your edits as a copy.")
		}
		if err = fs.Chmod(tmp, mode); err != nil {
			return "", err
		}
		if err = ctx.Err(); err == nil {
			err = fs.PosixRename(tmp, p)
		}
	} else if err = ctx.Err(); err == nil {
		// SFTP v3 RENAME fails on name collisions. Never overwrite an upload.
		err = fs.Rename(tmp, p)
	}
	if err != nil {
		return "", err
	}
	published = true
	if r.Kind == "upload" {
		return "", nil
	}
	return revision(r.Data), nil
}

func copyFile(ctx context.Context, dst io.Writer, src io.Reader, total int64, report func(int64, int64)) error {
	var count int64
	var last time.Time
	buf := make([]byte, 256<<10)
	for {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		n, err := src.Read(buf)
		count += int64(n)
		if count > total || count > maxTransfer {
			return problem("The file size changed during transfer.")
		}
		if n != 0 {
			if written, werr := dst.Write(buf[:n]); werr != nil {
				return werr
			} else if written != n {
				return io.ErrShortWrite
			}
			if report != nil && (time.Since(last) > 160*time.Millisecond || count == total) {
				report(count, total)
				last = time.Now()
			}
		}
		if err == io.EOF {
			if count != total {
				return problem("The file size changed during transfer.")
			}
			return nil
		}
		if err != nil {
			return err
		}
		if n == 0 {
			return io.ErrNoProgress
		}
	}
}
