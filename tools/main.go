package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

var blocked = errors.New("review blocked")

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}

func printJSON(value any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	return enc.Encode(value)
}

func run(args []string) (err error) {
	mode := ""
	if len(args) > 0 && strings.HasPrefix(args[0], "--") {
		mode, args = args[0], args[1:]
	}
	baseRef, headRef := "HEAD", ""
	if len(args) > 0 {
		baseRef = args[0]
	}
	if len(args) > 1 {
		headRef = args[1]
	}
	var path string
	var p publication
	if len(args) > 2 {
		return errors.New("too many arguments")
	}
	switch mode {
	case "--observe", "--examples", "--catalog":
		if len(args) > 1 {
			return fmt.Errorf("%s accepts one optional revision", mode)
		}
		headRef = ""
		if len(args) == 1 {
			headRef = args[0]
		}
	case "--bundle":
		var data json.RawMessage
		if err := json.NewDecoder(os.Stdin).Decode(&data); err != nil {
			return err
		}
		b, err := pack(data)
		if err != nil {
			return err
		}
		return printJSON(b)
	case "--report":
		baseRef, err = resolve(baseRef)
		if err != nil {
			return err
		}
		var sha string
		sha, err = resolve("HEAD")
		if err != nil {
			return err
		}
		path, headRef = headRef, ""
		if path == "" {
			path = "review.html"
		}
		// Publish a diagnostic artifact even when compilation fails before the diff.
		defer func() {
			if e := writeReport(baseRef, sha, path, p, err); e != nil {
				err = errors.Join(err, e)
			}
		}()
	case "--project":
		if len(args) > 1 {
			return errors.New("--project emits JSON only; use --report BASE for a change review")
		}
		headRef, err = resolve(baseRef)
		if err != nil {
			return err
		}
	case "--trace":
		if len(args) != 1 || args[0] == "" {
			return errors.New("expected a symbol")
		}
	case "", "--plan", "--web":
	default:
		return fmt.Errorf("unknown option %q", mode)
	}
	tmp, err := os.MkdirTemp("", "bloodirection-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmp)
	if headRef != "" {
		headRef, err = resolve(headRef)
		if err != nil {
			return err
		}
	}
	if mode == "--observe" {
		r, err := prepare(filepath.Join(tmp, "head"), headRef)
		if err != nil {
			return err
		}
		rows, err := r.observe()
		if err != nil {
			return err
		}
		return printJSON(rows)
	}
	head, err := load(filepath.Join(tmp, "head"), headRef)
	if err != nil {
		return err
	}
	switch mode {
	case "--catalog":
		return printJSON(head.Cases)
	case "--examples":
		actual, err := head.verify(head)
		if actual != nil {
			if e := printJSON(actual); e != nil {
				return e
			}
		}
		return err
	case "--project", "--trace":
		if err := head.blood("check"); err != nil {
			return err
		}
		data, err := head.inspect()
		if err != nil {
			return err
		}
		if err := os.WriteFile(head.dir+".json", data, 0600); err != nil {
			return err
		}
		if err := head.capture(); err != nil {
			return err
		}
		if err := head.validate(); err != nil {
			return err
		}
		if _, err := head.verify(head); err != nil {
			return err
		}
		if mode == "--trace" {
			var graph map[string]struct{ Trace []string }
			if err := json.Unmarshal(data, &graph); err != nil {
				return err
			}
			node, ok := graph[head.namespace+"."+args[0]]
			if !ok {
				return fmt.Errorf("unknown symbol %s", args[0])
			}
			return printJSON(node.Trace)
		}
		var project map[string]any
		cmd := head.projectArgs()
		if err := readJSON(".", &project, "cue", append(cmd, "-l", "graph:", head.dir+".json", "-e", "project")...); err != nil {
			return err
		}
		return printJSON(project)
	}
	baseRef, err = resolve(baseRef)
	if err != nil {
		return err
	}
	base, err := load(filepath.Join(tmp, "base"), baseRef)
	if err != nil {
		return err
	}
	if err := collectEvidence(tmp, baseRef, headRef, base, head, mode != "--plan"); err != nil {
		return err
	}
	i, err := compare(tmp, base, head)
	if err != nil {
		return err
	}
	switch mode {
	case "--web", "--plan", "--report":
		if len(head.requests) == 0 && head.contracts == 0 {
			return errors.New("target has no constraints or examples")
		}
		cmd := projection("plan", base.dir+".json", head.dir+".json", filepath.Join(tmp, "impact.json"))
		if os.Getenv("GITHUB_ACTIONS") == "" && headRef == "" && mode != "--plan" {
			cmd = append(cmd, "-t", "local=true")
		}
		for _, rev := range []*revision{base, head} {
			file := rev.dir + "-cases.json"
			cmd = append(cmd, file)
		}
		if mode == "--report" {
			err = readJSON(".", &p, "cue", append(cmd, head.dir+"-rows.json", "-e", "publication")...)
		} else {
			cmd = append(cmd, "-e", strings.TrimPrefix(mode, "--"))
			if mode == "--plan" {
				cmd = append(cmd, "--out", "text")
			}
			data, e := output(".", "cue", cmd...)
			if e != nil {
				return e
			}
			_, err = os.Stdout.Write(data)
		}
	default:
		err = printJSON(i.Report)
	}
	if err != nil {
		return err
	}
	if !i.Accepted {
		return blocked
	}
	return nil
}
