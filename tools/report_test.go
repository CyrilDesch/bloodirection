package main

import (
	"os"
	"strings"
	"testing"
)

func TestReviewDiff(t *testing.T) {
	t.Chdir(t.TempDir())
	git := func(args ...string) {
		t.Helper()
		if _, err := output(".", "git", args...); err != nil {
			t.Fatal(err)
		}
	}
	write := func(file, body string) {
		t.Helper()
		if err := os.WriteFile(file, []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
	}
	git("init", "-q")
	if err := os.Mkdir("src", 0700); err != nil {
		t.Fatal(err)
	}
	const unusual = "src/a\tb\nc.blood"
	write(unusual, "before\n")
	write("deleted", "removed\n")
	git("add", ".")
	git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.org", "-c", "core.hooksPath=/dev/null", "commit", "-qm", "base", "--no-gpg-sign")
	write(unusual, "diff --git fake\nlast")
	write("binary", "\x00\x01")
	git("add", "binary")
	if err := os.Remove("deleted"); err != nil {
		t.Fatal(err)
	}
	write("src/new.blood", "new\n")
	write("unrelated", "private\n")
	files, err := reviewDiff("HEAD", "", nil)
	if err != nil || len(files) != 4 {
		t.Fatalf("working diff: %v %v", files, err)
	}
	want := map[string]string{
		unusual:  "-before\n+diff --git fake\n+last\n\\ No newline",
		"binary": "Binary files", "deleted": "-removed", "src/new.blood": "+new",
	}
	for _, file := range files {
		if want[file.Path] == "" || !strings.Contains(file.Patch, want[file.Path]) {
			t.Errorf("incorrect patch: %+v", file)
		}
		delete(want, file.Path)
	}
	if files, err := reviewDiff("HEAD", "HEAD", nil); err != nil || len(files) != 0 {
		t.Fatalf("commit diff includes local changes: %v %v", files, err)
	}
}
