package bloodirection

_adapter: {for id, row in _reviewCases {
	"\(id)": {entry: "can_borrow", input: row.facts.given.borrowed, expect: row.facts.then.allowed}
}}
