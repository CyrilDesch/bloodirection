package snapshot

import (
	"list"
	"path"
	"strings"
)

// Blood supplies the names, structural hashes and transitive callers.
data: [string]: _
_files:     {for k, v in data {"\(path.Base(k))": v}}
_index:     _files["map.json"] & {skipped: 0}
_defs:      _files["defs.json"] & {ok: true, count: len(_index.outline)}
_graph:     _files["graph.json"] & {ok: true, count: len(_index.outline)}
_namespace: strings.Split(_index.outline[0].name, ".")[0] & =~"^[a-zA-Z_][a-zA-Z0-9_]*$"
_names:     [string, ...string] & [for d in _index.outline {d.name & =~"^\(_namespace)\\.[a-zA-Z_][a-zA-Z0-9_]*$"}]
symbols:    strings.Join(_names, " ")

// Entry points come from the domain. Blood supplies the dependencies below each entry.
_bindings: {for id, rule in _files["cases.json"].contracts {
	"\(_namespace).\(id)": {
		subject:  "\(_namespace).\(rule.shape.subject)"
		contract: rule
	}
}}
_bindings: {for id, request in _files["cases.json"].requests {
	"\(_namespace).\(id)": {subject: "\(_namespace).\(request.entry)", contract: request}
}}
_byName: {for d in _defs.items {"\(d.name)": d}}
_uses:   {for d in _graph.items {"\(d.target)": d.callers}}
_links: {for d in _index.outline {
	let callers = [for c in _uses[d.name] {c.name}]
	"\(d.name)": [for id, p in _bindings if d.name == p.subject || list.Contains(callers, p.subject) {id}]
}}

snapshot: {
	for id, p in _bindings {
		"\(id)": {
			rule:       true
			entry:      p.subject
			file:       _byName[p.subject].file
			trace:      list.SortStrings([for name, ids in _links if list.Contains(ids, id) {name}])
			definition: p.contract
		}
	}
	for d in _index.outline {
		let name = d.name
		"\(name)": {
			rule:  false
			kind:  d.kind
			file:  _byName[name].file
			trace: list.SortStrings(_links[name])
			definition: {
				hash:         _byName[name].hash
				dependencies: list.SortStrings([for d in _names for c in _uses[d] if c.depth == 1 && c.name == name {d}])
				// A hash can omit slot targets. Compare the complete definition.
				source: _byName[name].text
			}
		}
	}
}
