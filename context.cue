package bloodirection

import "list"

// Project the links once. Exporting this graph also checks that each feature
// has examples and constraints and that no explanation is orphaned.
let goals = objectives
let premises = assumptions
let catalog = features
let rules = constraints
let measurements = observers

// A predicate-only revision has no feature graph.
context: {if len(catalog) > 0 {
	objectives:  goals
	assumptions: premises
	features: {for name, feature in catalog {
		"\(name)": {
			capability: feature.capability
			objectives: feature.objectives
			invariants: [string, ...string] & [for id, rule in rules
			if rule.feature == name {id}]
		}
	}}
	constraints: {for id, rule in rules {
		"\(id)": {feature: rule.feature, subject: rule.subject, effect: rule.effect, assumes: rule.assumes}
	}}
}}

// Keep validation out of the report. Every list must have at least one use.
coverage: {
	// Resolve all three references, even when a review only builds a plan.
	requirements: [for id, a in premises if a.requires != _|_ for req in a.requires for scenario in req.scenarios {
		assumption: id
		observer:   req.observer
		fact:       req.fact
		name:       scenario
		value:      measurements[req.observer].facts[req.fact].expect[scenario]
	}]
	observers: {for name, source in measurements {
		"\(name)": [#Text, ...#Text] & [for key, fact in source.facts for id, expected in fact.expect {
			if examples[id].featureName != "" {fact.values[expected]}
		}]
	}}
	features: {for name, feature in catalog {
		"\(name)": [string, ...string] & [for id, _ in feature.scenarios {id}]
	}}
	objectives: {for id, _ in goals {
		"\(id)": [string, ...string] & [for name, f in catalog if list.Contains(f.objectives, id) {name}]
	}}
	assumptions: {for id, _ in premises {
		"\(id)": [string, ...string] & [for name, rule in rules if list.Contains(rule.assumes, id) {name}]
	}}
}
