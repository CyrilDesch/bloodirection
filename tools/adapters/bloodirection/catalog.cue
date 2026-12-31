package bloodirection

// Older catalogs use failure for the same event. Both versions supply data
// to the same fixed observer. Only CUE receives the expected output.
_adapter: {for id, row in _reviewCases {
	let f = row.facts.when
	let pool = row.facts.given
	"\(id)": {
		if f == null {entry: "start"}
		if f != null {entry: "after_failure"}
		input: {
			primary: pool.primary
			standby: pool.standby
			fresh:   [if f != null if f.standby != _|_ {f.standby}, pool.standby][0]
			if f == null {failure: null}
			if f != null {failure: {for key, value in f if key != "standby" {"\(key)": value == true}}}
		}
		expect: {action: row.facts.then, result: examples[id].result, sends: examples[id].sends}
	}
}}
