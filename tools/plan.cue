package bloodirection

import (
	"list"
	"path"
	"strings"
)

// The two snapshots contain compiler-derived links from code to examples.
data: [string]: _
_files:    {for k, v in data {"\(path.Base(k))": v}}
_impact:   _files["impact.json"]
_delta:    _impact.semantic
_previous: _files["base-cases.json"]
_current:  _files["head-cases.json"]
_catalog:  _current.features
let prefix = "\(_current.namespace)."
let examples = _current.scenarios
context:     _current.context
_ids:        [for id, _ in examples {prefix + id}]
_invariants: [for _, group in _catalog for id in group.invariants {prefix + id}]
_recheck: [for feature, group in _catalog for id in group.invariants
if list.Contains(_impact.changed, prefix+id) {feature}]
_evidence: _impact.evidence
_problems: [for state in ["mismatch", "missing", "test_failed"] for i, m in _evidence.measurements if m.status == state {i}]
_issues:   [for i in _problems {_evidence.measurements[i].scenario}]
_effects: {for i, rev in [_current, _previous] for id, ex in rev.scenarios
if i == 0 || examples[id] == _|_ {
	"\(id)": [if ex.matches != _|_ for key in ex.matches {rev.context.constraints[key].effect}]
}}
_focus: [if _delta.change != _|_ for ref in _delta.change.scenarios
let ex = [for rev in [_current, _previous] if rev.scenarios[ref.name] != _|_ {rev.scenarios[ref.name]}][0] {
	name:   ref.name
	status: ref.status
	if ex.title != _|_ {title: ex.title}
	given:   ex.given
	when:    ex.when
	then:    ex.then
	effects: _effects[ref.name]
}]
_named: [for s in _focus {s.name}]
_unmapped: [for file in _delta.unknownFiles {file}, for _, source in _evidence.sources if source.changed {"\(source.label) (\(source.directory)/)"}, for name in _impact.changed if !list.Contains(_ids, name) && !list.Contains(_invariants, name)
let nodes = [for g in [_files["base.json"], _files["head.json"]] if g[name] != _|_ {g[name]}]
if len([for n in nodes if !n.rule for id in n.trace if list.Contains(_ids, id) {id}]) == 0 {name}]

// An untraced change widens the run. A missing example still fails review.
_revised: [for s in _delta.scenarios {s.name}, for r in _delta.addedRequirements {r.scenario}, for r in _delta.lostRequirements {r.scenario}]
_selected: [for id, ex in examples
if ex.always || len(_unmapped) > 0 || list.Contains(_named, id) || list.Contains(_revised, id) || list.Contains(_issues, id) || list.Contains(_recheck, ex.featureName) || list.Contains(_impact.affected, prefix+id) {id}]

_edits: _delta.context

// Use the same words for both results. An unchanged result can violate an
// edited constraint. An uncovered result can change without violating one.
_results: [for row in _impact.resultChanges {
	row
	let symbol = prefix + row.subject
	let prior = [if row.from == null {"Not observed"}, if row.fromText != _|_ {row.fromText}, "\(row.from)"][0]
	let current = [if row.to == null {"Not observed"}, if row.toText != _|_ {row.toText}, "\(row.to)"][0]
	let inputs = strings.Join([for k, v in row.values {"\(k)=\(v)"}], ", ")
	let description = [if row.condition != _|_ {row.condition}, inputs][0]
	let previousOnly = [for id in row.violatesPrevious if !list.Contains(row.violates, id) {id}]
	text:   "\(description): \(prior) → \(current)"
	source: symbol
	status: strings.Join([
		if len(row.violates) > 0 {"Violates \(strings.Join(row.violates, ", "))"},
		if len(previousOnly) > 0 {"Violates previous \(strings.Join(previousOnly, ", "))"},
		if row.to == null {"Observation removed"},
		if row.to != null && len(row.matches) == 0 {"No current constraint"},
		if len(row.matches) > 0 && len(row.violates) == 0 {"Satisfies \(strings.Join(row.matches, ", "))"},
	], ". ")
	let rules = {for id in row.matches {"\(id)": true}, for id in row.violatesPrevious {"\(id)": true}}
	reasons: [for id, _ in rules
	let model = [if list.Contains(row.matches, id) {context}, _previous.context][0]
	if model.constraints[id].effect != _|_ {model.constraints[id].effect}]
	dependencies: [for name in _impact.changed if name == symbol ||
		len([for id, _ in rules for side in ["base", "head"]
		let graph = _files["\(side).json"]
		if graph[prefix+id] != _|_ if list.Contains(graph[prefix+id].trace, name) {true}]) > 0 {name}]
}]

// A change in a dependency is a reason to run a test, not proof of a failure.
// Keep every blocker and uncertainty visible even when the plan is grouped.
_alerts: [
	for p in _delta.parameters if p.to == null {"BLOCK: removed parameter binding for \(p.symbol)"},
	for _, source in _evidence.sources if _evidence.executed if !source.passed {"BLOCK: \(source.label) failed or returned incomplete observations"},
	for req in _evidence.lost {"BLOCK: removed or changed evidence for \(req.assumption) in \(req.scenario) (\(req.observer).\(req.field))"},
	if !_impact.checks.head_with_head {"BLOCK: candidate checks failed"},
	if !_impact.checks.head_with_base {"BLOCK: candidate failed previous checks"},
	for id in _impact.removed {"BLOCK: removed \(id)"},
	if len(_unmapped) > 0 {"Full run: no scenario trace for \(strings.Join(_unmapped, ", "))"},
	if len(_previous.context) == 0 && len(context) > 0 {"No previous context to compare."},
	if len(_previous.context) > 0 && len(context) == 0 {"Candidate has no context graph."},
]

// One ordered set of facts for the CLI and the first screen of the report.
// Only an existing binding on both sides establishes a previous value.
_summary: [
	for p in _delta.parameters {
		let ref = [if p.to != null {p.to}, p.from][0]
		group:   "Parameters"
		source:  "\(ref.file) · \(p.symbol)"
		feature: ref.feature
		symbol:  p.symbol
		if p.to == null {text: "\(ref.label): tracking removed"}
		if p.to != null {
			related: p.related
			let value = "\(p.to.value) \(p.to.unit)"
			if p.from == null {text: "\(p.to.label): \(value) (newly tracked)"}
			if p.from != null {
				if p.from.value != p.to.value || p.from.unit != p.to.unit {
					text: "\(p.to.label): \(p.from.value) \(p.from.unit) → \(value)"
				}
				if p.from.value == p.to.value && p.from.unit == p.to.unit {text: "\(p.to.label): binding changed, still \(value)"}
			}
		}
	},
	for c in _delta.constraints {
		group:      "Constraints"
		source:     "constraints.\(c.name)"
		constraint: c.name
		let model = [if c.to != null {context}, _previous.context][0]
		if model.constraints[c.name] != _|_ {effect: model.constraints[c.name].effect}
		let details = [
			if c.from == null {"new constraint"}, if c.to == null {"constraint removed"},
			if c.from != null && c.to != null && c.from != c.to {"contract changed"},
			if len(c.removedInputs) > 0 {"inputs no longer covered: \(len(c.removedInputs))"},
			if len(c.addedInputs) > 0 {"new inputs covered: \(len(c.addedInputs))"},
		]
		text: "\(c.name): \(strings.Join(details, ", "))"
	},
	for s in _delta.scenarios {
		if _delta.change == _|_ {group: "Scenarios"}
		if _delta.change != _|_ {
			if list.Contains(_named, s.name) {group: "Scenarios in the intent"}
			if !list.Contains(_named, s.name) {group: "Other scenario changes"}
		}
		source:   "examples.\(s.name)"
		scenario: s.name
		let ex = [for rev in [_current, _previous] if rev.scenarios[s.name] != _|_ {rev.scenarios[s.name]}][0]
		let label = [if ex.title != _|_ {ex.title}, s.name][0]
		if s.from == null {text: "\(label): new scenario, \(s.to.then)"}
		if s.to == null {text: "\(label): scenario removed, previously \(s.from.then)"}
		if s.from != null && s.to != null {
			let fields = [for key in s.fields {
				if s.from[key] != s.to[key] {"\(key): \(s.from[key]) → \(s.to[key])"}
				if s.from[key] == s.to[key] {"\(key) changed (same description)"}
			}]
			text: "\(label): \(strings.Join(fields, ", "))"
		}
	},
	for edit in _edits {
		group:  "Context"
		source: "\(edit.category).\(edit.name)"
		if edit.category == "constraints" {
			constraint: edit.name
			for e in edit.changes if e.field == "effect" && e.to != null {effect: e.to}
		}
		text: "Changed \(edit.category): \(edit.name) (\(strings.Join([for change in edit.changes {change.field}], ", ")))"
	},
	for r in _delta.lostRequirements {group: "Evidence", source: "\(r.observer).\(r.field)", text: "\(r.assumption): previous evidence lost for \(r.scenario)"},
	for r in _delta.addedRequirements {group: "Evidence", source: "\(r.observer).\(r.field)", text: "\(r.assumption): evidence now required for \(r.scenario)"},
]

plan: strings.Join([
	"\(_current.namespace) · \(len(_selected))/\(len(_ids)) scenarios",
	if _delta.change != _|_ {"Intent: \(_delta.change.intent)"},
	for r in _results {"\(r.source) · \(r.text) · \(r.status)"},
	for r in _results for effect in r.reasons {effect},
	for c in _impact.coverage {
		let prior = [if c.previous != _|_ {"\(c.previous.covered)/\(c.previous.observed) → "}, ""][0]
		"\(c.subject): \(prior)\(c.covered)/\(c.observed) observed inputs covered by constraints"
	},
	for s in _focus {"\(s.name) [\(s.status)] · Given \(s.given) · When \(s.when) · Then \(s.then)"},
	for s in _focus for effect in s.effects {"\(s.name) · \(effect)"},
	for message in _alerts {message},
	for item in _summary {"\(item.text) (\(item.source))"},
	for item in _summary if item.related != _|_ for bound in item.related {"\(bound.text) (\(bound.source))"},
	for item in _summary if item.effect != _|_ {item.effect},
	for feature, group in _catalog
	let ids = [for id in _selected if examples[id].featureName == feature {id}]
	if len(ids) > 0 {"\(feature) (\(len(ids))): \(strings.Join(ids, ", "))"},
], "\n")

publication: {
	view:        web & {samples: _files["head-rows.json"]}
	directories: [for _, src in _evidence.sources {src.directory}]
	counts:      "\(len(_results)) result changes · \(len(_problems)) test issues · \(len(_impact.removed)) removed checks"
}

// Only local reports include full definitions outside the Git diff.
_local: *false | bool @tag(local,type=bool)
let baseline = _files["base.json"]
let candidate = _files["head.json"]

// A new test for an existing entry point does not establish new behavior.
// Describe a previous capability only when the new entry reuses the
// unchanged implementation and both revisions returned the same results.
_newEntries: {for id, request in _current.requests
let entry = prefix + request.entry if baseline[entry] == _|_ {
	"\(examples[id].featureName)": "\(entry)": candidate[entry].definition.dependencies
}}
_reused: {for _, entries in _newEntries for _, deps in entries for name in deps
if baseline[name] != _|_ if !list.Contains(_impact.changed, name)
let subject = strings.TrimPrefix(name, prefix)
if _current.descriptions[subject].capability != _|_
if len([for row in _results if row.source == name {true}]) == 0 {
	"\(subject)": _current.descriptions[subject].capability
}}
_deleted: [for name in _impact.changed if candidate[name] == _|_ {name}]
_code: {for side in ["head", if len(_deleted) > 0 {"base"}] {
	let graph = _files["\(side).json"]
	"\(side)": {
		symbols: {for name, node in graph if !node.rule {
			"\(name)": {file: node.file, kind: node.kind, calls: node.definition.dependencies}
		}}
		entries: {for name, node in graph if node.rule {
			"\(strings.TrimPrefix(name, prefix))": node.entry
		}}
		if _local {localSources: {for name, node in graph if !node.rule {"\(name)": node.definition.source}}}
	}
}}
web: {
	_code.head
	if len(_deleted) > 0 {previousCode: _code.base}
	behavior: {
		before: [for name in list.SortStrings([for key, _ in _reused {key}]) {_reused[name]}]
		now:    [for name, group in _catalog if _newEntries[name] != _|_ {group.why}]
	}
	removedExamples: [for s in _delta.scenarios if s.to == null {
		name:    s.name
		effects: _effects[s.name]
		if _previous.scenarios[s.name].title != _|_ {title: _previous.scenarios[s.name].title}
		s.from
	}]
	resultChanges: _results
	coverage:      _impact.coverage
	if _delta.change != _|_ {
		change: {
			if _delta.change.title != _|_ {title: _delta.change.title}
			intent:         _delta.change.intent
			scenarios:      _focus
			otherScenarios: _delta.change.otherScenarios
			// Only removed examples lack a current entry in web.scenarios.
			removedScenarios: [for s in _delta.scenarios if s.to == null if !list.Contains(_named, s.name) {
				let ex = _previous.scenarios[s.name]
				name:    s.name
				effects: _effects[s.name]
				if ex.title != _|_ {title: ex.title}
				s.from
			}]
		}
	}
	brief: {
		changes: _summary
		if len(_problems) > 0 {issueIndex: _problems[0]}

		// A single edit can name the change. For a larger diff, show the
		// capabilities of the features with revised scenarios together.
		if len(_delta.scenarios) > 1 {
			let areas = [for name, _ in _catalog
			if len([for s in _delta.scenarios if s.to != null if s.to.feature == name {true}]) > 0 {name}]
			if len(areas) > 0 {
				headline:     "Changes to \(strings.Join(areas, " and "))"
				capabilities: [for name in areas {_catalog[name].why}]
			}
		}
		unknownFiles:    _delta.unknownFiles
		unverified:      [if context.assumptions != _|_ for id, a in context.assumptions if a.requires == _|_ {id}]
		withoutObserver: [for id, _ in examples if len([for m in _evidence.measurements if m.scenario == id {true}]) == 0 {id}]
		// A mismatch takes precedence over a missing observation, then edits,
		// then the examples that illustrate a required measurement.
		priority: [
			for id in _issues {id},
			for id in _named {id},
			for id in _revised {id},
			for m in _evidence.measurements if len(m.assumptions) > 0 {m.scenario},
			for s in scenarios if s.always {s.name},
			for id in _selected {id},
			for s in scenarios {s.name},
		]
	}
	evidence:          _evidence
	constraintChanges: _delta.constraints
	parameterChanges:  _delta.parameters
	context:           _current.context
	contextChanges:    _edits
	alerts:            _alerts
	checks:            _impact.checks
	removed:           _impact.removed
	unmapped:          _unmapped
	affected:          _impact.affected
	changed:           _impact.changed
	features:          _catalog
	scenarios: [for id, ex in examples {
		let symbol = prefix + id
		let old = _previous.scenarios
		let priorTrace = [for key, node in _files["base.json"] if key == symbol for dep in node.trace {dep}]
		name: id
		if ex.title != _|_ {title: ex.title}
		feature: ex.featureName
		given:   ex.given
		when:    ex.when
		then:    ex.then
		always:  ex.always
		if ex.matches != _|_ {matches: ex.matches}
		effects:  _effects[id]
		selected: list.Contains(_selected, id)
		added:    old[id] == _|_
		for edit in _delta.scenarios if edit.name == id && edit.from != null {
			changedFields: edit.fields
			before:        {for key in edit.fields {"\(key)": edit.from[key]}}
		}
		trace: _files["head.json"][symbol].trace
		causes: [for changed in _impact.changed
		if changed == symbol || list.Contains(_files["head.json"][symbol].trace, changed) ||
			list.Contains(priorTrace, changed) ||
			list.Contains([for rule in _catalog[ex.featureName].invariants {prefix + rule}], changed) {changed}]
	}]
}
