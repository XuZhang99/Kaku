package main

import (
	"context"
	"io"
	"strings"

	"golang.org/x/crypto/ssh"
)

func shellQuote(s string) string { return "'" + strings.ReplaceAll(s, "'", "'\\''") + "'" }

// The only writable string in this fixed command is a quoted directory.
func diffCommand(dir, scope string) (string, error) {
	if !printable(dir) || dir == "" {
		return "", problem("Enter a project directory.")
	}
	folder := shellQuote(dir)
	if dir == "~" {
		folder = "\"$HOME\""
	} else if strings.HasPrefix(dir, "~/") {
		folder = "\"$HOME\"/" + shellQuote(dir[2:])
	}
	args, ok := map[string]string{"unstaged": "", "staged": " --cached", "head": " HEAD"}[scope]
	if !ok {
		return "", problem("Select a Git comparison.")
	}
	return "git --no-pager -C " + folder + " -c core.fsmonitor=false -c core.hooksPath=/dev/null" +
		" diff --no-color --no-ext-diff --no-textconv --ignore-submodules=all" + args + " --", nil
}

func loadDiff(ctx context.Context, session *ssh.Session, r fileRequest) (fileReply, error) {
	cmd, err := diffCommand(r.Path, r.Name)
	if err != nil {
		return fileReply{}, err
	}
	out, err := session.StdoutPipe()
	if err != nil {
		return fileReply{}, err
	}
	if err = session.Start(cmd); err != nil {
		return fileReply{}, problem("The server refused a separate Git command.")
	}
	data, err := io.ReadAll(io.LimitReader(out, maxText+1))
	if err != nil {
		return fileReply{}, err
	}
	if ctx.Err() != nil {
		return fileReply{}, ctx.Err()
	}
	if len(data) > maxText {
		return fileReply{Path: r.Path, Data: data[:maxText], Truncated: true}, nil
	}
	if err = session.Wait(); err != nil {
		return fileReply{}, problem("Git diff failed. Check Git, the SSH project directory, permissions and selected base.")
	}
	return fileReply{Path: r.Path, Data: data}, nil
}
