package diff

// The same input has a different field order and row position on each side.
// One required result disappears. An uncovered result changes independently.
data: {
	"base-cases.json": contracts: LIMIT: {
		shape:  {subject: "extend", expect: false}
		inputs: [{reserved: true, overdue: false}]
	}
	"head-cases.json": contracts: {}
	"base-rows.json": [
		{subject: "extend", values: {reserved: true, overdue: false}, result: false},
		{subject: "extend", values: {reserved: false, overdue: true}, result: false},
		{subject: "extend", values: {reserved: false, overdue: false}, result: true},
	]
	"head-rows.json": [
		{subject: "extend", values: {overdue: false, reserved: false}, result: true},
		{subject: "extend", values: {overdue: true, reserved: false}, result: true},
		{subject: "renew", values: {reserved: true, overdue: false}, result: false},
	]
}

checks: {
	coverage: _coverage & [
		{subject: "extend", observed: 2, covered: 0, previous: {observed: 3, covered: 1}},
		{subject: "renew", observed: 1, covered: 0, previous: {observed: 0, covered: 0}},
	]
	baseline:  _failures.base_with_base & []
	candidate: _failures.head_with_head & []
	missing:   _failures.head_with_base & [{constraint: "LIMIT", observed: null}]
	differences: [for r in _results {[r.subject, r.from, r.to, r.violatesPrevious]}] & [
		["extend", false, null, ["LIMIT"]],
		["extend", false, true, []],
		["renew", null, false, []],
	]
}
