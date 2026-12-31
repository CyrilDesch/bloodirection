package diff

import (
	"list"
	"path"
	"strings"
)

data: [string]: _
_files: {for k, v in data {"\(path.Base(k))": v}}

// Index by function and concrete field values, never by the producer's order.
// Contract inputs and measured inputs use the same key, including false values.
#Key: {
	subject: string
	values: [string]: bool
	key: strings.Join([subject, for k in list.SortStrings([for f, _ in values {f}]) {"\(k)=\(values[k])"}], ":")
}
_tables: {for side in ["base", "head"] {
	let catalog = _files["\(side)-cases.json"]
	"\(side)": {
		rows: {for row in _files["\(side)-rows.json"] {
			let index = #Key & {subject: row.subject, values: row.values}
			"\(index.key)": row
		}}
		rules: {for id, rule in catalog.contracts if rule.shape.expect != _|_ for input in rule.inputs {
			let index = #Key & {subject: rule.shape.subject, values: input}
			"\(index.key)": "\(id)": rule.shape.expect
		}}
	}
}}

// Cross-check both revisions even when only a constraint changed. Missing
// observations fail the same obligations as contradictory results.
_failures: {for code in ["base", "head"] for spec in ["base", "head"] {
	"\(code)_with_\(spec)": [for key, rules in _tables[spec].rules for id, expected in rules
	let row = _tables[code].rows[key]
	if row == _|_ || (row.result & expected) == _|_ {
		constraint: id
		input:      key
		expect:     expected
		if row != _|_ {observed: row.result}
		if row == _|_ {observed: null}
	}]
}}

let old = _tables.base
let now = _tables.head
_keysObserved: {for table in [old, now] for key, _ in table.rows {"\(key)": true}}
_results: [for key in list.SortStrings([for k, _ in _keysObserved {k}])
let prior = old.rows[key]
let currentRow = now.rows[key]
let before = [if prior != _|_ {prior.result}, null][0]
let after = [if currentRow != _|_ {currentRow.result}, null][0]
let previousRules = [if old.rules[key] != _|_ {old.rules[key]}, {}][0]
let currentRules = [if now.rules[key] != _|_ {now.rules[key]}, {}][0]
let failed = list.SortStrings([for id, want in currentRules if after != want {id}])
let lost = list.SortStrings([for id, want in previousRules if after != want {id}])
if before != after || len(failed)+len(lost) > 0 {
	let row = [if currentRow != _|_ {currentRow}, prior][0]
	let side = [if currentRow != _|_ {"head"}, "base"][0]
	let names = _files["\(side)-cases.json"].descriptions[row.subject]
	subject:          row.subject
	values:           row.values
	from:             before
	to:               after
	matches:          list.SortStrings([for id, _ in currentRules {id}])
	violates:         failed
	violatesPrevious: lost
	if names != _|_ {
		condition: strings.Join([for k, v in row.values {names.fields[k]["\(v)"]}], ", ")
		if before != null {fromText: names.results["\(before)"]}
		if after != null {toText: names.results["\(after)"]}
	}
}]

_subjects: {for table in [old, now] for row in table.rows {"\(row.subject)": true}}
_coverage: [for name in list.SortStrings([for k, _ in _subjects {k}]) {
	let counts = [for table in [old, now] {
		observed: len([for row in table.rows if row.subject == name {true}])
		covered:  len([for key, row in table.rows if row.subject == name if table.rules[key] != _|_ {true}])
	}]
	subject: name
	counts[1]
	if counts[0] != counts[1] {previous: counts[0]}
}]
