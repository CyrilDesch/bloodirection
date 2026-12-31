package diff

import (
	"list"
	"regexp"
	"strconv"
	"strings"
)

// Both snapshots pass through the same projection, even for a Git target.
_versions: {
	for side in ["base", "head"] {
		let catalog = _files["\(side)-cases.json"]
		let graph = _files["\(side).json"]
		"\(side)": {
			context: catalog.context
			parameters: {for id, binding in catalog.parameters {
				let symbol = "\(catalog.namespace).\(id)"
				let node = graph[symbol]

				// Require one complete compiler definition. Never guess the value of an expression.
				let match = regexp.FindSubmatch(#"^namespace \#(catalog.namespace);\s+pub const \#(id)\s*:\s*u64\s*=\s*([0-9]+(?:_[0-9]+)*)\s*;?\s*$"#, node.definition.source)
				"\(symbol)": {
					label:   binding.label
					unit:    binding.unit
					feature: binding.feature
					file:    node.file
					value:   strconv.Atoi(strings.Replace(match[1], "_", "", -1))
				}
			}}
			contracts: catalog.contracts
			scenarios: {for id, ex in catalog.scenarios {
				"\(id)": {
					facts: {feature: ex.featureName, always: ex.always, given: ex.facts.given, when: ex.facts.when, then: ex.facts.then}
					view:  {feature: ex.featureName, always: ex.always, given: ex.given, when: ex.when, then: ex.then}
				}
			}}
		}
	}
}

// Force resolution on both sides, including unchanged and removed bindings.
validation: [for _, v in _versions for _, p in v.parameters {p.value}]
_old:       _versions.base
_new:       _versions.head
_keys:      {for _, v in _versions for kind, nodes in v if kind != "context" for id, _ in nodes {"\(kind)": "\(id)": true}}
_keys:      {parameters: {}, contracts: {}, scenarios: {}}

_parameters: [for id in list.SortStrings([for k, _ in _keys.parameters {k}])
let before = [if _old.parameters[id] != _|_ {_old.parameters[id]}, null][0]
let after = [if _new.parameters[id] != _|_ {_new.parameters[id]}, null][0]
if before != after {
	symbol: id
	from:   before
	to:     after
	// An unchanged bound supplies context only when both revisions agree.
	if after != null {
		related: [for key in list.SortStrings([for k, _ in _new.parameters {k}])
		let p = _new.parameters[key]
		if p.feature == after.feature && _old.parameters[key] != _|_
		if _old.parameters[key] == p {
			text:   "\(p.label): \(p.value) \(p.unit) (unchanged)"
			source: "\(p.file) · \(key)"
		}]
	}
}]

// Two predicates with the same number of witnesses can cover different cases.
_contracts: [for id in list.SortStrings([for k, _ in _keys.contracts {k}])
let before = [if _old.contracts[id] != _|_ {_old.contracts[id]}, {shape: null, inputs: []}][0]
let after = [if _new.contracts[id] != _|_ {_new.contracts[id]}, {shape: null, inputs: []}][0]
let lost = [for x in before.inputs if !list.Contains(after.inputs, x) {x}]
let gained = [for x in after.inputs if !list.Contains(before.inputs, x) {x}]
if before.shape != after.shape || len(lost)+len(gained) > 0 {
	name:          id
	from:          before.shape
	to:            after.shape
	removedInputs: lost
	addedInputs:   gained
}]

// Raw facts stay in the snapshots. Publish only the fields that changed and
// the descriptions supplied by each revision.
_scenarios: [for id in list.SortStrings([for k, _ in _keys.scenarios {k}])
let before = [if _old.scenarios[id] != _|_ {_old.scenarios[id]}, {facts: null, view: null}][0]
let after = [if _new.scenarios[id] != _|_ {_new.scenarios[id]}, {facts: null, view: null}][0]
if before.facts != after.facts {
	name: id
	from: before.view
	to:   after.view
	if before.facts != null && after.facts != null {
		fields: [for key in ["given", "when", "then", "feature", "always"] if before.facts[key] != after.facts[key] {key}]
	}
}]

// A later PR must not inherit the previous PR's intent. Only the candidate
// supplies the current references. A removed scenario still has a baseline.
_proposal: _files["head-cases.json"].change
if _proposal != null && _proposal != _files["base-cases.json"].change {
	report: semantic: change: {
		if _proposal.title != _|_ {title: _proposal.title}
		intent: _proposal.intent
		scenarios: [for id in _proposal.scenarios {
			name: id & or([for key, _ in _keys.scenarios {key}])
			let edits = [for s in _scenarios if s.name == id {s}]
			if len(edits) == 0 {status: "unchanged"}
			for s in edits {
				if s.from == null {status: "added"}
				if s.to == null {status: "removed"}
				if s.from != null && s.to != null {status: "modified"}
			}
		}]
		otherScenarios: [for s in _scenarios if !list.Contains(_proposal.scenarios, s.name) {s.name}]
	}
}

// Older revisions lack a context graph. Do not present its absence as a
// change to every behavior. The plan reports this gap separately.
_nodes: {for _, v in _versions for kind, nodes in v.context for id, _ in nodes {
	"\(kind)": "\(id)": true
}}
_edits: [for kind, nodes in _nodes if len(_old.context) > 0 for id, _ in nodes
let before = [if _old.context[kind][id] != _|_ {_old.context[kind][id]}, {}][0]
let after = [if _new.context[kind][id] != _|_ {_new.context[kind][id]}, {}][0]
if before != after {
	category: kind
	name:     id
	let fields = {for node in [before, after] for key, _ in node {"\(key)": true}}
	changes: [for key, _ in fields
	let previous = [if before[key] != _|_ {before[key]}, null][0]
	let current = [if after[key] != _|_ {after[key]}, null][0]
	if previous != current {field: key, from: previous, to: current}]
}]

// A file outside the graph (or without a detected symbol change) has no
// reliable path to a scenario. Keep that gap even when other changes match.
_mappedFiles:  [for g in [_base, _head] for name, n in g if _changed[name] != _|_ && !n.rule {n.file}]
_unknownFiles: [for file in _obs.BloodFiles if !list.Contains(_mappedFiles, file) {file}]

report: semantic: {
	parameters:   _parameters
	constraints:  _contracts
	scenarios:    _scenarios
	context:      _edits
	unknownFiles: _unknownFiles
	addedRequirements: [for req in _required if !list.Contains(_obs.Base.requirements, req) {
		assumption: req.assumption, observer: req.observer, scenario: req.name, field: req.fact
	}]
	lostRequirements: _lost
}
