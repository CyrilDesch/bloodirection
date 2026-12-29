package bloodirection

import "strings"

// Each binding enumerates the complete input domain of one Blood function.
_bool: [false, true]
_bindings: {
	should_retry: {
		type: "Attempt"
		inputs: [for i in _bool for s in _bool for b in _bool for r in _bool for l in _bool {
			idempotent: i, possibly_sent: s, body_available: b, response_started: r, budget_left: l
		}]
	}
	eligible: {
		type:   "Backend"
		inputs: [for h in _bool for d in _bool {healthy: h, draining: d}]
	}
}

// Closed input records reject misspelled fields. Every decision needs a witness.
decisions: [string]: {
	subject!: "should_retry" | "eligible"
	when!:    {...}
	expect!:  bool
}

// The compiler checks these calls in a temporary copy of the package.
_checks: {for id, rule in decisions {
	let binding = _bindings[rule.subject]
	"\(id)": [string, ...string] & [for input in binding.inputs if (close(input) & rule.when) != _|_ {
		let args = strings.Join([for k, v in input {"\(k): \(v)"}], ", ")
		"\(rule.subject)(\(binding.type) { \(args) }) == \(rule.expect)"
	}]
}}

// Export a compile-time assertion for each decision, without its explanation.
probes: "namespace bloodirection\npub type Holds = bool where self\n" + strings.Join([string, ...string] & [
	for id, calls in _checks {
		let name = id & =~"^[A-Z][A-Z_]*$"
		let body = strings.Join(calls, " && ")
		"pub const \(name): Holds = Holds(\(body))"
	},
], "\n")
