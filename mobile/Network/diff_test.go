package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestDiffCommand(t *testing.T) {
	root := t.TempDir()
	project := filepath.Join(root, "build's $(echo literal)")
	if err := os.Mkdir(project, 0700); err != nil {
		t.Fatal(err)
	}
	run := func(cmd string, args ...string) string {
		c := exec.Command(cmd, args...)
		c.Env = []string{"PATH=/usr/bin:/bin", "HOME=" + root, "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null"}
		c.Dir = project
		out, err := c.CombinedOutput()
		if err != nil {
			t.Fatalf("%v: %s", err, out)
		}
		return string(out)
	}
	write := func(text string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(project, "readme.txt"), []byte(text+"\n"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	run("git", "init", "-q")
	write("before")
	run("git", "add", "readme.txt")
	run("git", "-c", "user.name=Fixture", "-c", "user.email=test@example.invalid", "commit", "-q", "-m", "base")
	write("index")
	run("git", "add", "readme.txt")
	write("after")
	for scope, lines := range map[string]string{"unstaged": "-index\n+after", "staged": "-before\n+index", "head": "-before\n+after"} {
		for _, dir := range []string{project, "~/" + filepath.Base(project)} {
			cmd, err := diffCommand(dir, scope)
			if err != nil {
				t.Fatal(err)
			}
			if diff := run("/bin/sh", "-c", cmd); !strings.Contains(diff, lines) {
				t.Errorf("wrong diff for %s: %s", scope, diff)
			}
		}
	}
	if _, err := diffCommand(project, "other"); err == nil {
		t.Fatal("accepted an unknown scope")
	}
	if _, err := diffCommand("a\nb", "staged"); err == nil {
		t.Fatal("accepted a control character")
	}
}
