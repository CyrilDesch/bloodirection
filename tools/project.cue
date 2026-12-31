package bloodirection

import "list"

// Earlier revisions called executable constraints "decisions" and did not
// publish a context graph. Normalize them at the revision boundary.
graph: [string]: _
features:    {}
examples:    {}
constraints: {}
context:     {}
coverage:    {}
observers:   {}
parameters:  {}
let settings = parameters
let sources = observers
let knowledge = context

_namespace: string @tag(namespace)
decisions:  {}  // Historical name for the predicate catalog in Git revisions.
_adapter:   {}

// A change describes a comparison. It is separate from the lasting context.
#Change: {
	// Historical revisions supplied the public fields directly.
	#Humanize?: {title?: string & =~"\\S", intent!: string & =~"\\S"}
	if #Humanize != _|_ {
		intent: #Humanize.intent
		if #Humanize.title != _|_ {title: #Humanize.title}
	}
	title?:     string & =~"\\S"
	intent!:    string & =~"\\S"
	scenarios!: [...string] & list.UniqueItems
}
change: *null | #Change
let proposal = change

_rules:   {}
_catalog: {}
if len(context) == 0 {
	_rules: decisions
	_catalog: {for id, f in features {
		"\(id)": {
			if f.#Humanize != _|_ {why: f.#Humanize.capability}
			if f.#Humanize == _|_ {why: f.why}
			invariants: f.invariants
		}
	}}
}
if len(context) > 0 {
	_rules: constraints
	_catalog: {for id, f in context.features {
		"\(id)": {why: f.capability, invariants: f.invariants, objectives: f.objectives}
	}}
}

// Each revision supplies its own facts and the public text for those facts.
#ScenarioText: {
	given!: string & =~"\\S"
	when!:  string & =~"\\S"
	then!:  string & =~"\\S"
}
_reviewCases: {for id, ex in examples {
	let legacy = features[ex.featureName].examples[id]
	"\(id)": {
		featureName: ex.featureName
		always:      ex.always
		if ex.title != _|_ {title: ex.title}
		if ex.matches != _|_ {matches: ex.matches}
		facts: {given!: _, when!: _, then!: _}
		#text: #ScenarioText
		if legacy == _|_ {
			facts: ex.facts
			if ex.#Humanize != _|_ {#text: ex.#Humanize}
			if ex.#Humanize == _|_ {#text: ex.#humanize}
		}

		// Older catalogs put the text on the example and the facts on the feature.
		if legacy != _|_ {
			facts: {given: legacy.given, when: [if legacy.failure != _|_ {legacy.failure}, null][0], then: legacy.then}
			#text: {given: ex.given, when: ex.when, then: ex.then}
		}
		given: #text.given
		when:  #text.when
		then:  #text.then
	}
}}

// Resolve predicates against each revision's own domain. Compare the actual
// obligations, including a change of result on the same set of inputs.
_contracts: {for id, rule in _rules {
	"\(id & =~"^[A-Z][A-Z_]*$")": {
		shape: {subject: rule.subject, input: string}
		if rule.needs != _|_ {
			shape:  {input: rule.input, output: rule.output, needs: list.SortStrings(rule.needs)}
			inputs: []
		}
		if rule.needs == _|_ {
			let domain = _bindings[rule.subject]
			shape:  {input: domain.type, expect: rule.expect}
			inputs: [_, ...] & [for x in domain.inputs if (close(x) & rule.when) != _|_ {x}]
		}
	}
}}

#ResultNames: {"true"!: string & =~"\\S", "false"!: string & =~"\\S"}
_descriptions: {for name, binding in _bindings
let text = [if binding.#Humanize != _|_ {binding.#Humanize}, if binding.#humanize != _|_ {binding.#humanize}]
if len(text) > 0 {
	"\(name)": text[0] & {
		results!: #ResultNames
		fields!: [string]: #ResultNames
	}
}}

artifacts: {
	evidence: {
		observers:    sources
		requirements: [if coverage.requirements != _|_ {coverage.requirements}, []][0]
	}
	cases: {namespace: _namespace, scenarios: _reviewCases, context: knowledge, features: _catalog, parameters: settings, contracts: _contracts, descriptions: _descriptions, change: proposal}
	cases: requests: {for id, _ in _reviewCases {
		"\(id)": _adapter[id] & {entry!: string, input!: _, expect!: _}
	}}
	validation: coverage
}

project: {
	kind:    "project"
	context: knowledge
	rules: [for id, rule in _rules {
		name:    id
		subject: rule.subject
		trace:   graph["\(_namespace).\(id)"].trace
		if rule.#humanize != _|_ {why: rule.#humanize}
		if rule.effect != _|_ {effect: rule.effect}
		if rule.needs != _|_ {needs: rule.needs}
		if rule.needs == _|_ {expect: rule.expect}
	}]
	// Count a concrete input once even when several rules constrain it.
	domains: {for subject, binding in _bindings {
		"\(subject)": [for input in binding.inputs {
			values: input
			matches: [for id, rule in _rules if rule.subject == subject if rule.needs == _|_
			if (close(input) & rule.when) != _|_ {id}]
		}]
	}}
	groups: [for key, group in _catalog {
		name:       key
		why:        group.why
		invariants: group.invariants
		scenarios: [for id, ex in _reviewCases if ex.featureName == key {
			name: id
			if ex.title != _|_ {title: ex.title}
			given:  ex.given
			when:   ex.when
			then:   ex.then
			always: ex.always
			if ex.matches != _|_ {matches: ex.matches}
			trace: graph["\(_namespace).\(id)"].trace
		}]
	}]
}
