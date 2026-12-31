package verify

import (
	"encoding/json"
	"list"
	"path"
	"regexp"
	"strings"
)

data: [string]: _
_files:    {for k, v in data {"\(path.Base(k))": v}}
_catalog:  _files["spec.json"]
_observed: _files["actual.json"]

// A signature must describe one public argument and a simple result type.
// Reject unsupported forms. Each required service must be in the allowed set.
failures: [
	for id, request in _catalog.requests if request.expect != _observed.examples[id] {
		"\(_catalog.namespace).\(id): expected \(json.Marshal(request.expect)), observed \(json.Marshal(_observed.examples[id]))"
	},
	for id, rule in _catalog.contracts let s = rule.shape if s.needs != _|_
	let sig = [if _observed.signatures[s.subject] != _|_ {_observed.signatures[s.subject]}, "missing"][0]
	let pattern = #"^pub fn \#(s.subject)\(\w+:\s*\#(s.input)\)\s*->\s*\#(s.output)(?:\s+needs\s*\{\s*([\w, ]*)\s*\})?$"#
	let valid = regexp.Match(pattern, sig)
	for message in [
		if !valid {"\(_catalog.namespace).\(id): incompatible signature: \(sig)"},
		if valid for service in strings.Split(regexp.FindSubmatch(pattern, sig)[1], ",")
		let name = strings.TrimSpace(service)
		if name != "" && !list.Contains(s.needs, name) {"\(_catalog.namespace).\(id): unexpected service \(name)"},
	] {message},
]
