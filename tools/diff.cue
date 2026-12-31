package diff

import "list"

// Include dependencies that only the previous revision used.
_base:      _files["base.json"]
_head:      _files["head.json"]
_headRules: {for name, node in _head if node.rule {"\(name)": true}}
_all:       {for graph in [_base, _head] for name, _ in graph {"\(name)": true}}
_changed: {for name, _ in _all {
	if _base[name] == _|_ || _head[name] == _|_ {
		"\(name)": true
	}
	if _base[name] != _|_ && _head[name] != _|_ {
		if _base[name].definition != _head[name].definition || _base[name].rule != _head[name].rule {
			"\(name)": true
		}
	}
}}
_affected: {for graph in [_base, _head] for name, node in graph if _changed[name] != _|_ {
	if node.rule {"\(name)": true}
	if !node.rule {for id in node.trace {"\(id)": true}}
}}

let observations = evidence

// The first revision supplies observations, the second supplies constraints.
_current:  bool @tag(current,type=bool)
_previous: bool @tag(previous,type=bool)
_reverse:  bool @tag(reverse,type=bool)
report: {
	evidence:      observations
	resultChanges: _results
	coverage:      _coverage
	checks: {
		if observations.executed && len(observations.sources) > 0 {evidence: _evidenceOK}
		head_with_head: _current && len(_failures.head_with_head) == 0
		head_with_base: _previous && len(_failures.head_with_base) == 0
		base_with_head: _reverse && len(_failures.base_with_head) == 0
	}
	changed:  list.SortStrings([for name, _ in _changed {name}])
	affected: list.SortStrings([for name, _ in _affected {name}])
	removed:  list.SortStrings([for name, node in _base if node.rule if _headRules[name] == _|_ {name}])
}

_removedBindings: [for p in _parameters if p.to == null {p.symbol}]
accepted:         report.checks.head_with_head && report.checks.head_with_base && len(report.removed) == 0 && len(_removedBindings) == 0 && _evidenceOK
