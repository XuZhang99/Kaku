package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/pkg/sftp"
)

// A pipe with no listener exercises real filesystem permissions and rename
// semantics, under t.TempDir, without exposing a filesystem to a network.
func fileFixture(t *testing.T) (*sftp.Client, string) {
	t.Helper()
	dir := t.TempDir()
	a, b := net.Pipe()
	srv, err := sftp.NewServer(a, sftp.WithServerWorkingDirectory(dir))
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		defer srv.Close()
		_ = srv.Serve()
	}()
	fs, err := sftp.NewClientPipe(b, b, sftp.UseConcurrentWrites(true))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		fs.Close()
		a.Close()
		b.Close()
	})
	return fs, dir
}

func TestFiles(t *testing.T) {
	fs, dir := fileFixture(t)
	ctx := context.Background()
	must := func(r fileRequest) fileReply {
		t.Helper()
		reply, err := runFile(ctx, fs, r, nil)
		if err != nil {
			t.Fatalf("%s failed: %v", r.Kind, err)
		}
		return reply
	}
	reject := func(r fileRequest) {
		t.Helper()
		if _, err := runFile(ctx, fs, r, nil); err == nil {
			t.Fatalf("unexpectedly allowed %s", r.Kind)
		}
	}
	sub := must(fileRequest{Kind: "mkdir", Path: dir, Name: "dev build"}).Path
	for _, bad := range []string{"", ".", "..", "dev build", "sub/file", "x\ncmd", "x\u202Eexe", "/tmp", strings.Repeat("s", 256)} {
		reject(fileRequest{Kind: "create", Path: dir, Name: bad})
	}
	source := must(fileRequest{Kind: "create", Path: sub, Name: "例子.swift", Data: []byte("print(1)\n")})
	original := source.Path
	if err := os.Chmod(original, 0750); err != nil {
		t.Fatal(err)
	}
	opened := must(fileRequest{Kind: "read", Path: original})
	if string(opened.Data) != "print(1)\n" || opened.Revision != source.Revision {
		t.Fatal("preview lost bytes")
	}
	change := must(fileRequest{Kind: "save", Path: original, Data: []byte("print(2)\n"), Revision: opened.Revision})
	if change.Revision == opened.Revision {
		t.Fatal("file version did not advance")
	}
	reject(fileRequest{Kind: "save", Path: original, Data: []byte("stale"), Revision: opened.Revision})
	reject(fileRequest{Kind: "save", Path: original, Data: []byte("no version")})
	reject(fileRequest{Kind: "create", Path: sub, Name: "例子.swift", Data: []byte("collision")})
	if data, _ := os.ReadFile(original); string(data) != "print(2)\n" {
		t.Fatal("conflict rewrote original")
	}
	if info, err := os.Stat(original); err != nil || info.Mode().Perm() != 0750 {
		t.Fatal("permissions changed")
	}
	renamed := must(fileRequest{Kind: "rename", Path: original, Name: "quoted ' file.swift"}).Path
	if list := must(fileRequest{Kind: "list", Path: sub}); len(list.Entries) != 1 || list.Entries[0].Kind != "file" {
		t.Fatalf("unexpected files after rename %v", list.Entries)
	}
	link := filepath.Join(sub, "link")
	if err := os.Symlink(renamed, link); err != nil {
		t.Fatal(err)
	}
	reject(fileRequest{Kind: "read", Path: link})
	reject(fileRequest{Kind: "save", Path: link, Revision: change.Revision, Data: []byte("unchanged")})
	reject(fileRequest{Kind: "download", Path: renamed, Temp: "../leak"})
	reject(fileRequest{Kind: "read", Path: sub})
	reject(fileRequest{Kind: "create", Path: sub, Name: "binary", Data: []byte{0, 255}})
	reject(fileRequest{Kind: "create", Path: sub, Name: "too big", Data: bytes.Repeat([]byte("a"), maxText+1)})
}

func TestTransfer(t *testing.T) {
	fs, dir := fileFixture(t)
	temporary := func() string {
		name := "kaku-transfer-" + rand.Text()
		local, err := stagingPath(name)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { os.Remove(local) })
		return local
	}
	in, out := temporary(), temporary()
	data := bytes.Repeat([]byte{1, 2, 0, 3, 4, 255, 125}, 170000)
	if err := os.WriteFile(in, data, 0600); err != nil {
		t.Fatal(err)
	}
	progress := int64(0)
	report := func(n, total int64) {
		if total != int64(len(data)) || n <= progress {
			t.Fatal("invalid transfer progress")
		}
		progress = n
	}
	upload := fileRequest{Kind: "upload", Path: dir, Temp: filepath.Base(in), Name: "image file.png"}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	_, err := runFile(ctx, fs, upload, func(_, _ int64) { cancel() })
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("cancel: %v", err)
	}
	if files, _ := os.ReadDir(dir); len(files) != 0 {
		t.Fatalf("partial upload survived: %v", files)
	}
	ctx = context.Background()
	reply, err := runFile(ctx, fs, upload, report)
	if err != nil || progress != int64(len(data)) {
		t.Fatalf("upload: %v %d", err, progress)
	}
	if _, err := runFile(ctx, fs, upload, nil); !errors.Is(err, os.ErrExist) {
		t.Fatal("upload allowed a collision")
	}
	if _, err := runFile(ctx, fs, fileRequest{Kind: "read", Path: reply.Path}, nil); err == nil {
		t.Fatal("previewed oversized binary")
	}
	progress = 0
	download := fileRequest{Kind: "download", Path: reply.Path, Temp: filepath.Base(out)}
	if _, err := runFile(ctx, fs, download, report); err != nil || progress != int64(len(data)) {
		t.Fatalf("download: %v %d", err, progress)
	}
	if got, err := os.ReadFile(out); err != nil || !bytes.Equal(got, data) {
		t.Fatal("download bytes changed")
	}
	if _, err := runFile(ctx, fs, download, nil); err == nil {
		t.Fatal("temporary file collision")
	}
}
