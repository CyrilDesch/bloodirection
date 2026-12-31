package main

import (
	"os"
	"testing"
)

func TestDecodeFacts(t *testing.T) {
	for _, data := range []string{`null`, `[]`, `{"a":null}`, `{"a":1}`, `{"a":"first","a":"second"}`, `{} {}`, `{"a":"x"`} {
		if _, err := decodeFacts([]byte(data)); err == nil {
			t.Errorf("accepted %s", data)
		}
	}
	if facts, err := decodeFacts([]byte(`{"a":""}`)); err != nil || len(facts) != 1 || facts["a"] != "" {
		t.Fatalf("empty observation: %v, %v", facts, err)
	}
}

// A second producer reads a file from the frozen candidate. It has no
// network, Blood or proxy-specific dependencies.
func TestFileObserver(t *testing.T) {
	t.Chdir(t.TempDir())
	for _, dir := range []string{"snapshot", "inventory"} {
		if err := os.Mkdir(dir, 0700); err != nil {
			t.Fatal(err)
		}
	}
	for path, text := range map[string]string{
		"go.mod":            "module example.org/inventory\n\ngo 1.24\n",
		"snapshot/manifest": "frozen",
		"manifest":          "changed",
		"inventory/read_test.go": `package inventory
import ("os"; "testing"; "encoding/json"; "path/filepath")
func TestRead(t *testing.T) {
    t.Run("VERSION", func(t *testing.T) {
        data, err := os.ReadFile("../manifest")
        if err != nil { t.Fatal(err) }
        facts, _ := json.Marshal(map[string]string{"version": string(data)})
        if err := os.WriteFile(filepath.Join(os.Getenv("REVIEW_OBSERVATIONS"), "VERSION.json"), facts, 0600); err != nil { t.Fatal(err) }
    })
}`,
	} {
		if err := os.WriteFile(path, []byte(text), 0600); err != nil {
			t.Fatal(err)
		}
	}
	s := observer{Directory: "inventory", Test: "TestRead"}
	run, err := s.run(t.TempDir(), "snapshot", []string{"go.mod", s.Directory})
	if err != nil || !run.OK || !run.Tests["VERSION"] || run.Facts["VERSION"]["version"] != "frozen" {
		t.Fatalf("unexpected observation: %+v (%v)", run, err)
	}
}
