package snapshot

import (
	"list"
	"path"
	"strings"
)

// Blood supplies the names, structural hashes and transitive callers.
data: [string]: _
_files:  {for k, v in data {"\(path.Base(k))": v}}
_index:  _files["map.json"] & {skipped: 0}
_defs:   _files["defs.json"] & {ok: true, count: len(_index.outline)}
_graph:  _files["graph.json"] & {ok: true, count: len(_index.outline)}
_names:  [string, ...string] & [for d in _index.outline {d.name & =~"^bloodirection\\.[a-zA-Z_][a-zA-Z0-9_]*$"}]
symbols: strings.Join(_names, " ")

// A generated constant is the compiler's link to a CUE decision.
_rules:  [string, ...string] & [for d in _index.outline if d.kind == "const" && d.file == "src/probes.gen.blood" {d.name}]
_hashes: {for d in _defs.items {"\(d.name)": d.hash}}
_uses:   {for d in _graph.items {"\(d.target)": d.callers}}

// Keep both directions of each link. Exclude generated support types from traces.
snapshot: {
	for name in _names {
		let callers = _uses[name]
		let isRule = list.Contains(_rules, name)
		"\(name)": {
			hash: _hashes[name]
			rule: isRule
			if !isRule {
				trace: list.SortStrings([for c in callers if list.Contains(_rules, c.name) {c.name}])
			}
			if isRule {
				trace: list.SortStrings([for d in _index.outline if d.file != "src/probes.gen.blood" for c in _uses[d.name] if c.name == name {d.name}])
			}
			dependencies: list.SortStrings([for d in _names for c in _uses[d] if c.depth == 1 && c.name == name {d}])
		}
	}
}

// The command line supplies the short name of a function or decision.
symbol: string @tag(symbol)
trace:  snapshot["bloodirection.\(symbol)"].trace
