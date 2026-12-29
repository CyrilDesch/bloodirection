package diff

import (
	"list"
	"path"
)

// Compare both graphs so a removed edge still affects the previous decision.
data: [string]: _
_files: {for k, v in data {"\(path.Base(k))": v}}
_base:  _files["base.json"]
_head:  _files["head.json"]
_all:   {for graph in [_base, _head] for name, _ in graph {"\(name)": true}}
_changed: {for name, _ in _all {
	if _base[name] == _|_ || _head[name] == _|_ {
		"\(name)": true
	}
	if _base[name] != _|_ && _head[name] != _|_ {
		if _base[name].hash != _head[name].hash || _base[name].dependencies != _head[name].dependencies {
			"\(name)": true
		}
	}
}}
_affected: {for graph in [_base, _head] for name, node in graph if _changed[name] != _|_ {
	if node.rule {"\(name)": true}
	if !node.rule {for id in node.trace {"\(id)": true}}
}}

// A removed decision requires review even if the remaining checks pass.
report: {
	changed:  list.SortStrings([for name, _ in _changed {name}])
	affected: list.SortStrings([for name, _ in _affected {name}])
	removed:  list.SortStrings([for name, node in _base if node.rule if _head[name] == _|_ {name}])
}
