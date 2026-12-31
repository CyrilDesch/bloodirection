package main

import (
	"bytes"
	"compress/gzip"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"strconv"
	"strings"
)

const pages = "https://cyrildesch.github.io/bloodirection/"

type bundle struct {
	HTML     string `json:"html"`
	Fragment string `json:"fragment"`
}

func pack(report any) (bundle, error) {
	page, err := os.ReadFile("web/index.html")
	if err != nil {
		return bundle{}, err
	}
	const marker = "const embedded = '';"
	if bytes.Count(page, []byte(marker)) != 1 {
		return bundle{}, fmt.Errorf("missing or ambiguous report placeholder")
	}
	var buf bytes.Buffer
	w := gzip.NewWriter(&buf)
	if err := json.NewEncoder(w).Encode(report); err != nil {
		return bundle{}, err
	}
	if err := w.Close(); err != nil {
		return bundle{}, err
	}
	encoded := base64.RawURLEncoding.EncodeToString(buf.Bytes())
	b := bundle{HTML: strings.Replace(string(page), marker, "const embedded = '"+encoded+"';", 1)}
	if len(encoded) <= 12000 {
		b.Fragment = "v1." + encoded
	}
	return b, nil
}

func appendCI(variable, text string) error {
	path := os.Getenv(variable)
	if path == "" {
		return nil
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = f.WriteString(text)
	return err
}

type publication struct {
	View        map[string]any
	Counts      string
	Directories []string
}

type fileDiff struct {
	Path  string `json:"path"`
	Add   string `json:"add"`
	Del   string `json:"del"`
	Patch string `json:"patch"`
}

func reviewDiff(base, target string, directories []string) ([]fileDiff, error) {
	flags := []string{"diff", "--no-renames", "--no-color", "--no-ext-diff", "--no-textconv",
		"--submodule=short", "--unified=3", "--numstat", "-z", "--patch"}
	args := append(flags, base)
	if target != "" {
		args = append(args, target)
	}
	data, err := output(".", "git", append(args, "--")...)
	if err != nil {
		return nil, err
	}
	files := []fileDiff{}
	// Git emits numstat and patches in the same order. Paths come from
	// NUL-delimited records, never from the quoted diff headers.
	if len(data) > 0 {
		stats, patches, ok := strings.Cut(string(data), "\x00\x00")
		rows := strings.Split(stats, "\x00")
		parts := strings.Split(patches, "\ndiff --git ")
		if !ok || len(rows) != len(parts) {
			return nil, fmt.Errorf("git returned inconsistent patch and numstat records")
		}
		for i, row := range rows {
			fields := strings.SplitN(row, "\t", 3)
			if len(fields) != 3 {
				return nil, fmt.Errorf("invalid git numstat")
			}
			patch := parts[i]
			if i > 0 {
				patch = "diff --git " + patch
			}
			if i+1 < len(parts) {
				patch += "\n"
			}
			files = append(files, fileDiff{fields[2], fields[0], fields[1], patch})
		}
	}
	if target != "" {
		return files, nil
	}

	// Local checks also read new Blood sources. Limit untracked content to
	// those sources so a report cannot sweep up unrelated working files.
	specs := []string{"ls-files", "--others", "--exclude-standard", "-z", "--", "src/*.blood"}
	for _, dir := range directories {
		specs = append(specs, ":(literal)"+dir)
	}
	other, err := output(".", "git", specs...)
	if err != nil {
		return nil, err
	}
	for _, name := range strings.Split(string(other), "\x00") {
		if !strings.HasSuffix(name, ".blood") {
			continue
		}
		info, err := os.Lstat(name)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		data, err := output(".", "git", append(flags, "--no-index", "--", os.DevNull, name)...)
		var exit *exec.ExitError
		if !errors.As(err, &exit) || exit.ExitCode() != 1 {
			return nil, fmt.Errorf("diff %s: %v", name, err)
		}
		stats, patch, ok := strings.Cut(string(data), "\x00\x00")
		fields := strings.SplitN(stats, "\t", 3)
		if !ok || len(fields) != 3 {
			return nil, fmt.Errorf("invalid git diff for %s", name)
		}
		files = append(files, fileDiff{name, fields[0], fields[1], patch})
	}
	return files, nil
}

func writeReport(base, head, path string, p publication, verdict error) error {
	target := head
	if os.Getenv("GITHUB_ACTIONS") == "" {
		target = ""
	}
	diffs, err := reviewDiff(base, target, p.Directories)
	if err != nil {
		return err
	}
	pr, _ := strconv.Atoi(os.Getenv("PR_NUMBER"))
	runID, _ := strconv.Atoi(os.Getenv("GITHUB_RUN_ID"))
	incomplete := verdict != nil && !errors.Is(verdict, blocked)
	if incomplete {
		p.View = map[string]any{"incomplete": true, "scenarios": []any{}, "features": map[string]any{},
			"changed": []string{}, "affected": []string{}, "removed": []string{}, "unmapped": []string{}, "checks": map[string]bool{}}
		p.Counts = "Review incomplete"
	}
	if p.View == nil || strings.ContainsAny(p.Counts, "\r\n") {
		return fmt.Errorf("invalid publication")
	}
	p.View["base"], p.View["head"], p.View["diffs"] = base, head, diffs
	p.View["workingTree"] = os.Getenv("GITHUB_ACTIONS") == ""
	p.View["pr"], p.View["run"], p.View["accepted"] = pr, runID, verdict == nil
	if title := strings.TrimSpace(os.Getenv("PR_TITLE")); title != "" {
		p.View["prTitle"] = title
	}
	b, err := pack(p.View)
	if err != nil {
		return err
	}
	if err := os.WriteFile(path, []byte(b.HTML), 0644); err != nil {
		return err
	}
	counts := p.Counts
	status := "Review blocked"
	if incomplete {
		status = "Review incomplete"
	} else if verdict == nil {
		status = "Local checks passed"
	}
	fmt.Println(status, "·", counts)
	if err := appendCI("GITHUB_OUTPUT", fmt.Sprintf("fragment=%s\ncounts=%s\nstatus=%s\n", b.Fragment, counts, status)); err != nil {
		return err
	}
	link := "Download the HTML artifact for this run."
	if b.Fragment != "" {
		link = "[Open interactive review](" + pages + "#" + b.Fragment + ")"
	}
	return appendCI("GITHUB_STEP_SUMMARY", fmt.Sprintf("### %s\n\n%s\n\n%s\n", status, counts, link))
}
