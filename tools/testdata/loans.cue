package bloodirection

// A second domain with a numeric input and a structured expectation.
features: loans: {#Humanize: capability: "Limit the number of books on loan.", invariants: []}
_bindings: {}

examples: LOAN_LIMIT: {
	featureName: "loans"
	always:      false
	facts: {
		given: {reader: "internal-reader-id", borrowed: 3}
		when:  "borrow"
		then:  {allowed: false}
	}
	#Humanize: {
		given: "The reader has reached the loan limit."
		when:  "The reader requests another book."
		then:  "The library refuses the loan."
	}
}
