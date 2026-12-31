package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
)

type observer struct {
	Directory string
	Test      string
	Inputs    []string
}

type observationRun struct {
	OK    bool                         `json:"ok"`
	Tests map[string]bool              `json:"tests"`
	Facts map[string]map[string]string `json:"facts"`
}

// Include new files in a local comparison. For two commits, never consult the
// working tree. Git's NUL separator preserves spaces and embedded newlines.
func changedPaths(base, target string, paths ...string) ([]string, error) {
	args := []string{"diff", "--name-only", "-z", "--no-renames", base}
	if target != "" {
		args = append(args, target)
	}
	data, err := output(".", "git", append(append(args, "--"), paths...)...)
	if err != nil {
		return nil, err
	}
	if target == "" {
		other, err := output(".", "git", append([]string{"ls-files", "-z", "--others", "--exclude-standard", "--"}, paths...)...)
		if err != nil {
			return nil, err
		}
		data = append(data, other...)
	}
	files := strings.Split(string(data), "\x00")
	files = files[:len(files)-1]
	slices.Sort(files)
	return slices.Compact(files), nil
}

// The engine knows one protocol: a named Go subtest and one JSON object of
// measured strings per scenario. Only CUE knows what the strings mean.
func collectEvidence(tmp, baseRef, target string, base, head *revision, execute bool) error {
	var sources map[string]observer
	if err := json.Unmarshal(head.Evidence.Observers, &sources); err != nil {
		return err
	}
	bloodFiles, err := changedPaths(baseRef, target, "*.blood")
	if err != nil {
		return err
	}
	result := struct {
		Base, Head evidenceSpec
		Executed   bool
		Changed    []string
		BloodFiles []string
		Runs       map[string]observationRun
	}{base.Evidence, head.Evidence, execute && target == "", []string{}, bloodFiles, map[string]observationRun{}}
	for _, id := range slices.Sorted(maps.Keys(sources)) {
		s := sources[id]
		paths := append([]string{s.Directory, "go.mod"}, s.Inputs...)
		var specs []string
		for _, path := range paths {
			if !filepath.IsLocal(path) || filepath.Clean(path) != path || path == "." || strings.HasPrefix(path, ":") {
				return fmt.Errorf("invalid observer input %q", path)
			}
			specs = append(specs, ":(literal)"+path)
		}
		diff, err := changedPaths(baseRef, target, specs...)
		if err != nil {
			return err
		}
		if len(diff) > 0 {
			result.Changed = append(result.Changed, id)
		}
		if !result.Executed {
			continue
		}
		run, err := s.run(tmp, head.dir, paths)
		if err != nil {
			return fmt.Errorf("observer %s: %w", id, err)
		}
		result.Runs[id] = run
		fmt.Fprintf(os.Stderr, "%s: %d scenario results\n", id, len(run.Tests))
	}
	data, err := json.Marshal(result)
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(tmp, "observations.json"), data, 0600)
}

func (s observer) run(tmp, head string, paths []string) (observationRun, error) {
	run := observationRun{Tests: map[string]bool{}, Facts: map[string]map[string]string{}}
	// Use the same core and CUE files as the compiler.
	dir, err := os.MkdirTemp(tmp, "observer-")
	if err != nil {
		return run, err
	}
	if err := os.CopyFS(dir, os.DirFS(head)); err != nil {
		return run, err
	}
	for _, path := range paths {
		info, err := os.Lstat(path)
		if err != nil {
			return run, err
		}
		dest := filepath.Join(dir, path)
		if info.IsDir() {
			if err := os.CopyFS(dest, os.DirFS(path)); err != nil {
				return run, err
			}
			continue
		}
		if !info.Mode().IsRegular() {
			return run, fmt.Errorf("not a regular input: %s", path)
		}
		if err := os.MkdirAll(filepath.Dir(dest), 0700); err != nil {
			return run, err
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return run, err
		}
		if _, err := os.Lstat(dest); !os.IsNotExist(err) {
			return run, fmt.Errorf("observer input overlaps snapshot: %s", path)
		}
		if err := os.WriteFile(dest, data, 0600); err != nil {
			return run, err
		}
	}
	out, err := os.MkdirTemp(tmp, "facts-")
	if err != nil {
		return run, err
	}
	cmd := exec.Command("go", "test", "-json", "-count=1", "-run", "^"+regexp.QuoteMeta(s.Test)+"$", "./"+s.Directory)
	cmd.Dir, cmd.Stderr = dir, os.Stderr
	cmd.Env = append(cmd.Environ(), "REVIEW_OBSERVATIONS="+out, "GOWORK=off")
	data, runErr := cmd.Output()
	run.OK = runErr == nil
	dec := json.NewDecoder(bytes.NewReader(data))
	for {
		var e struct{ Action, Test, Output string }
		if err := dec.Decode(&e); err == io.EOF {
			break
		} else if err != nil {
			return run, err
		}
		if runErr != nil && e.Output != "" {
			fmt.Fprint(os.Stderr, e.Output)
		}
		name, ok := strings.CutPrefix(e.Test, s.Test+"/")
		if !ok || (e.Action != "pass" && e.Action != "fail" && e.Action != "skip") {
			continue
		}
		if _, duplicate := run.Tests[name]; duplicate {
			return run, fmt.Errorf("duplicate result %q", name)
		}
		run.Tests[name] = e.Action == "pass"
	}
	files, err := os.ReadDir(out)
	if err != nil {
		return run, err
	}
	for _, f := range files {
		name, ok := strings.CutSuffix(f.Name(), ".json")
		if !ok || !f.Type().IsRegular() {
			return run, fmt.Errorf("unexpected observation %q", f.Name())
		}
		data, err := os.ReadFile(filepath.Join(out, f.Name()))
		if err != nil {
			return run, err
		}
		facts, err := decodeFacts(data)
		if err != nil {
			return run, fmt.Errorf("%s: %w", name, err)
		}
		run.Facts[name] = facts
	}
	return run, nil
}

// json.Unmarshal into map[string]string silently converts null to "" and
// overwrites duplicates. An empty string can be a real measurement.
func decodeFacts(data []byte) (map[string]string, error) {
	d := json.NewDecoder(bytes.NewReader(data))
	if token, err := d.Token(); err != nil || token != json.Delim('{') {
		return nil, fmt.Errorf("expected one object of string observations")
	}
	facts := map[string]string{}
	for d.More() {
		key, err := d.Token()
		if err != nil {
			return nil, err
		}
		name, ok := key.(string)
		if _, exists := facts[name]; !ok || exists || name == "" {
			return nil, fmt.Errorf("invalid or repeated field %q", name)
		}
		value, err := d.Token()
		if err != nil {
			return nil, err
		}
		text, ok := value.(string)
		if !ok {
			return nil, fmt.Errorf("expected a string for %s", name)
		}
		facts[name] = text
	}
	if _, err := d.Token(); err != nil {
		return nil, err
	}
	if _, err := d.Token(); err != io.EOF {
		return nil, fmt.Errorf("trailing observation data")
	}
	return facts, nil
}
