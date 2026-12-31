package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"maps"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
)

func output(dir, command string, args ...string) ([]byte, error) {
	c := exec.Command(command, args...)
	c.Dir, c.Stderr = dir, os.Stderr
	return c.Output()
}

func readJSON(dir string, dst any, command string, args ...string) error {
	data, err := output(dir, command, args...)
	if err != nil {
		return fmt.Errorf("%s: %w", command, err)
	}
	if err := json.Unmarshal(data, dst); err != nil {
		return fmt.Errorf("%s: %w", command, err)
	}
	return nil
}

func resolve(ref string) (string, error) {
	data, err := output(".", "git", "rev-parse", "--verify", "--end-of-options", ref+"^{commit}")
	return strings.TrimSpace(string(data)), err
}

func checkout(dir, ref string) error {
	if ref == "" {
		if err := os.CopyFS(filepath.Join(dir, "src"), os.DirFS("src")); err != nil {
			return err
		}
		files, err := filepath.Glob("*.cue")
		if err != nil {
			return err
		}
		for _, file := range append(files, "package.blood") {
			data, err := os.ReadFile(file)
			if err != nil {
				return err
			}
			if err = os.WriteFile(filepath.Join(dir, file), data, 0600); err != nil {
				return err
			}
		}
		return nil
	}
	sha, err := resolve(ref)
	if err != nil {
		return err
	}
	archive, err := output(".", "git", "archive", sha, "package.blood", "src", ":(top,glob)*.cue")
	if err != nil {
		return err
	}
	cmd := exec.Command("tar", "-xf", "-", "-C", dir)
	cmd.Stdin, cmd.Stderr = bytes.NewReader(archive), os.Stderr
	return cmd.Run()
}

type revision struct {
	dir        string
	manifest   []byte
	files      []string
	namespace  string
	adapter    string
	requests   map[string]request
	contracts  int
	signatures map[string]string
	artifacts
}

// Keep the model opaque. Each revision supplies its own Blood source and examples.
type artifacts struct {
	Cases    json.RawMessage
	Evidence evidenceSpec
}

type evidenceSpec struct {
	Observers    json.RawMessage `json:"observers"`
	Requirements json.RawMessage `json:"requirements"`
}

func prepare(dir, ref string) (*revision, error) {
	if err := os.Mkdir(dir, 0700); err != nil {
		return nil, err
	}
	if err := checkout(dir, ref); err != nil {
		return nil, err
	}
	manifest, err := os.ReadFile(filepath.Join(dir, "package.blood"))
	if err != nil {
		return nil, err
	}
	files, err := filepath.Glob(filepath.Join(dir, "*.cue"))
	if err != nil {
		return nil, err
	}
	index, err := output(dir, "blood", "--json", "map", "--outline", "src")
	if err != nil {
		return nil, err
	}
	var tree struct {
		Skipped int
		Outline []struct{ Name, Sig string }
	}
	if err := json.Unmarshal(index, &tree); err != nil || tree.Skipped != 0 || len(tree.Outline) == 0 {
		return nil, fmt.Errorf("incomplete Blood outline: %v", err)
	}
	ns, _, ok := strings.Cut(tree.Outline[0].Name, ".")
	if !ok || !regexp.MustCompile(`^[A-Za-z_][A-Za-z_0-9]*$`).MatchString(ns) {
		return nil, fmt.Errorf("invalid namespace %q", ns)
	}
	if err := os.WriteFile(filepath.Join(dir, "map.json"), index, 0600); err != nil {
		return nil, err
	}
	r := &revision{dir: dir, manifest: manifest, files: files, namespace: ns,
		adapter: filepath.Join("tools", "adapters", ns), signatures: map[string]string{}}
	for _, d := range tree.Outline {
		r.signatures[strings.TrimPrefix(d.Name, ns+".")] = d.Sig
	}
	return r, nil
}

func (r *revision) projectArgs() []string {
	return append([]string{"export", "tools/project.cue", filepath.Join(r.adapter, "catalog.cue"), "-t", "namespace=" + r.namespace}, r.files...)
}

func load(dir, ref string) (*revision, error) {
	r, err := prepare(dir, ref)
	if err != nil {
		return nil, err
	}
	args := r.projectArgs()
	if err := readJSON(".", &r.artifacts, "cue", append(args, "-e", "artifacts")...); err != nil {
		return nil, err
	}
	var catalog struct {
		Requests  map[string]request
		Contracts map[string]json.RawMessage
	}
	if err := json.Unmarshal(r.Cases, &catalog); err != nil {
		return nil, err
	}
	r.requests = catalog.Requests
	r.contracts = len(catalog.Contracts)
	return r, nil
}

func (r *revision) blood(command string) error {
	c := exec.Command("blood", command)
	c.Dir, c.Stdout, c.Stderr = r.dir, os.Stderr, os.Stderr
	if command == "check" && filepath.Base(r.dir) == "base" && os.Getenv("VERBOSE") != "1" {
		var log bytes.Buffer
		c.Stdout, c.Stderr = &log, &log
		err := c.Run()
		if err != nil {
			fmt.Fprintln(os.Stderr, strings.SplitN(log.String(), "\n", 2)[0])
		}
		return err
	}
	return c.Run()
}

func (r *revision) capture() error {
	rows, err := r.observe()
	if err != nil {
		return err
	}
	data, err := json.Marshal(rows)
	if err != nil {
		return err
	}
	if err := os.WriteFile(r.dir+"-rows.json", data, 0600); err != nil {
		return err
	}
	return os.WriteFile(r.dir+"-cases.json", r.Cases, 0600)
}

func (r *revision) validate() error {
	args := projection("results", r.dir+"-cases.json", r.dir+"-rows.json")
	side := filepath.Base(r.dir)
	var failures []json.RawMessage
	if err := readJSON(".", &failures, "cue", append(args, "-e", "_failures."+side+"_with_"+side)...); err != nil {
		return err
	}
	if len(failures) != 0 {
		return fmt.Errorf("%s violates result constraints: %s", side, failures)
	}
	return nil
}

func (r *revision) verify(spec *revision) (map[string]json.RawMessage, error) {
	for _, id := range slices.Sorted(maps.Keys(spec.requests)) {
		req := spec.requests[id]
		if _, ok := r.signatures[req.Entry]; !ok {
			return nil, fmt.Errorf("missing entry %s", req.Entry)
		}
	}
	actual, err := r.examples(spec)
	if err != nil {
		return nil, err
	}
	data, err := json.Marshal(map[string]any{"examples": actual, "signatures": r.signatures})
	if err != nil {
		return nil, err
	}
	specFile, actualFile := filepath.Join(r.dir, "spec.json"), filepath.Join(r.dir, "actual.json")
	if err := os.WriteFile(specFile, spec.Cases, 0600); err != nil {
		return nil, err
	}
	if err := os.WriteFile(actualFile, data, 0600); err != nil {
		return nil, err
	}
	var failures []string
	args := projection("verify", specFile, actualFile)
	if err := readJSON(".", &failures, "cue", append(args, "-e", "failures")...); err != nil {
		return nil, err
	}
	if len(failures) > 0 {
		return actual, fmt.Errorf("%s", strings.Join(failures, "\n"))
	}
	return actual, nil
}

// CUE binds each JSON input by its file name. All intermediates stay in the temporary tree.
func projection(model string, files ...string) []string {
	return append([]string{"export", "tools/" + model + ".cue", "--with-context", "-l", "data:", "-l", "filename"}, files...)
}

func (r *revision) inspect() ([]byte, error) {
	save := func(file string, args ...string) error {
		data, err := output(r.dir, "blood", append([]string{"--json"}, args...)...)
		if err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(r.dir, file), data, 0600)
	}
	args := projection("snapshot", filepath.Join(r.dir, "map.json"))
	data, err := output(".", "cue", append(args, "-e", "symbols", "--out", "text")...)
	if err != nil {
		return nil, err
	}
	names := strings.Fields(string(data))
	if err := save("defs.json", append([]string{"show"}, names...)...); err != nil {
		return nil, err
	}
	if err := save("graph.json", append([]string{"show", "--callers", "--all"}, names...)...); err != nil {
		return nil, err
	}
	cases := filepath.Join(r.dir, "cases.json")
	if err := os.WriteFile(cases, r.Cases, 0600); err != nil {
		return nil, err
	}
	args = append(args, filepath.Join(r.dir, "defs.json"), filepath.Join(r.dir, "graph.json"), cases)
	return output(".", "cue", append(args, "-e", "snapshot")...)
}

type comparison struct {
	Report   json.RawMessage
	Accepted bool
}

func compare(tmp string, base, head *revision) (comparison, error) {
	var result comparison
	if !bytes.Equal(base.manifest, head.manifest) {
		return result, fmt.Errorf("package.blood changed")
	}
	for _, rev := range []*revision{base, head} {
		if err := rev.blood("check"); err != nil {
			return result, err
		}
		data, err := rev.inspect()
		if err != nil {
			return result, err
		}
		if err := os.WriteFile(rev.dir+".json", data, 0600); err != nil {
			return result, err
		}
	}
	tests := head.blood("test") == nil
	for _, rev := range []*revision{base, head} {
		if err := rev.capture(); err != nil {
			return result, err
		}
	}
	if err := base.validate(); err != nil {
		return result, err
	}
	if _, err := base.verify(base); err != nil {
		return result, err
	}
	check := func(code, spec *revision) bool {
		if _, err := code.verify(spec); err != nil {
			fmt.Fprintf(os.Stderr, "%s with %s: %v\n", filepath.Base(code.dir), filepath.Base(spec.dir), err)
			return false
		}
		return true
	}
	current := check(head, head)
	previous, reverse := current, true
	if !bytes.Equal(base.Cases, head.Cases) {
		previous = check(head, base)
		reverse = check(base, head)
	}
	current = current && tests
	args := projection("diff", "tools/results.cue", "tools/evidence.cue", "tools/semantic.cue",
		base.dir+"-rows.json", head.dir+"-rows.json", base.dir+".json", head.dir+".json",
		base.dir+"-cases.json", head.dir+"-cases.json", filepath.Join(tmp, "observations.json"))
	args = append(args, "-t", fmt.Sprintf("current=%t", current), "-t", fmt.Sprintf("previous=%t", previous),
		"-t", fmt.Sprintf("reverse=%t", reverse), "-e", `{Report: report, Accepted: accepted, Validation: validation}`)
	if err := readJSON(".", &result, "cue", args...); err != nil {
		return result, err
	}
	return result, os.WriteFile(filepath.Join(tmp, "impact.json"), result.Report, 0600)
}
