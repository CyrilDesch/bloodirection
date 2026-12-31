package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"slices"
)

type observation struct {
	Subject string          `json:"subject"`
	Values  json.RawMessage `json:"values"`
	Result  bool            `json:"result"`
}

// Both revisions use the same checked-in observer. It receives inputs only
// and returns one JSON value per input, in order.
func (r *revision) measure(program string, count int, args []string) ([]json.RawMessage, error) {
	if count == 0 {
		return nil, nil
	}
	dir := r.dir + "-" + program
	if _, err := os.Stat(dir); os.IsNotExist(err) {
		if err := os.CopyFS(dir, os.DirFS("tools/adapters/workspace")); err != nil {
			return nil, err
		}
		if err := os.CopyFS(filepath.Join(dir, "core/src"), os.DirFS(filepath.Join(r.dir, "src"))); err != nil {
			return nil, err
		}
		if err := os.WriteFile(filepath.Join(dir, "core/package.blood"), r.manifest, 0600); err != nil {
			return nil, err
		}
		if err := os.CopyFS(filepath.Join(dir, "observer"), os.DirFS(filepath.Join(r.adapter, program))); err != nil {
			return nil, err
		}
	}
	data, err := output(filepath.Join(dir, "observer"), "blood", append([]string{"run", "--"}, args...)...)
	if err != nil {
		return nil, fmt.Errorf("observe %s: %w", program, err)
	}
	lines := bytes.Split(bytes.TrimSpace(data), []byte("\n"))
	if len(lines) != count {
		return nil, fmt.Errorf("%s: expected %d results, received %d", program, count, len(lines))
	}
	results := make([]json.RawMessage, count)
	for i, line := range lines {
		if !json.Valid(line) || bytes.Equal(line, []byte("null")) {
			return nil, fmt.Errorf("%s: invalid result at row %d", program, i)
		}
		results[i] = line
	}
	return results, nil
}

func (r *revision) observe() ([]observation, error) {
	var rows []observation
	cmd := append([]string{"export", "tools/observe.cue"}, r.files...)
	if err := readJSON(".", &rows, "cue", append(cmd, "-e", "rows")...); err != nil {
		return nil, err
	}
	var args []string
	for _, row := range rows {
		args = append(args, row.Subject, string(row.Values))
	}
	results, err := r.measure("predicates", len(rows), args)
	if err != nil {
		return nil, err
	}
	for i, result := range results {
		if err := json.Unmarshal(result, &rows[i].Result); err != nil {
			return nil, err
		}
	}
	return rows, nil
}

type request struct {
	Entry  string
	Input  json.RawMessage
	Expect json.RawMessage
}

func (r *revision) examples(spec *revision) (map[string]json.RawMessage, error) {
	ids := slices.Sorted(maps.Keys(spec.requests))
	var args []string
	for _, id := range ids {
		args = append(args, string(spec.requests[id].Input))
	}
	results, err := r.measure("examples", len(ids), args)
	if err != nil {
		return nil, err
	}
	actual := make(map[string]json.RawMessage)
	for i, result := range results {
		actual[ids[i]] = result
	}
	return actual, nil
}
