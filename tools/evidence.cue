package diff

import "list"

_obs:      _files["observations.json"]
_sources:  _obs.Head.observers
_required: _obs.Head.requirements

// Compare the actual value, even if the producer's own assertions passed.
// A missing observation differs from an observed empty string.
_measurements: [for id, source in _sources for key, fact in source.facts for name, expected in fact.expect {
	let run = _obs.Runs[id]
	let actual = run.facts[name][key]
	observer:    id
	scenario:    name
	field:       key
	label:       fact.label
	want:        fact.values[expected]
	assumptions: [for req in _required if req.observer == id && req.fact == key && req.name == name {req.assumption}]
	if !_obs.Executed {status: "not_run"}
	if _obs.Executed {
		if actual == _|_ || run.tests[name] == _|_ {status: "missing"}
		if actual != _|_ && run.tests[name] != _|_ {
			observed: [if fact.values[actual] != _|_ {fact.values[actual]}, "Unrecognized value"][0]
			if actual != expected {status: "mismatch"}
			if actual == expected {
				if run.tests[name] {status: "matched"}
				if !run.tests[name] {status: "test_failed"}
			}
		}
	}
}]

// Losing a required witness or changing its expected value needs review,
// even if the new producer agrees with the new contract.
_lost: [for old in _obs.Base.requirements if !list.Contains(_required, old) {
	assumption: old.assumption
	observer:   old.observer
	scenario:   old.name
	field:      old.fact
}]

_runs: {for id, source in _sources {
	let run = _obs.Runs[id]
	let names = {for m in _measurements if m.observer == id {"\(m.scenario)": true}}
	"\(id)": {
		label:     source.label
		directory: source.directory
		test:      source.test
		count:     len(names)
		changed:   list.Contains(_obs.Changed, id) || _obs.Base.observers[id] == _|_ || [if _obs.Base.observers[id] != _|_ {_obs.Base.observers[id]}, {}][0] != source
		if _obs.Executed {
			let failed = [for m in _measurements if m.observer == id && m.status != "matched" {m.scenario}]
			let total = len([for _, facts in run.facts for _, _ in facts {true}])
			passed: run.ok && len(names) > 0 && len(failed) == 0 && len(run.tests) == len(names) && len(run.facts) == len(names) && total == len([for m in _measurements if m.observer == id {m}])
		}
	}
}}

evidence: {
	executed:     _obs.Executed
	sources:      _runs
	measurements: _measurements
	lost:         _lost
}
_evidenceOK: len(_lost) == 0 && len([for _, run in _runs if _obs.Executed if !run.passed {true}]) == 0
