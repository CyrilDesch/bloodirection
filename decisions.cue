package bloodirection

// Each decision constrains all inputs that match its condition.
decisions: {
	NO_DUPLICATE: {
		subject:   "should_retry"
		when:      {idempotent: false, possibly_sent: true}
		expect:    false
		#humanize: "A lost reply can hide a successful payment."
	}
	ONE_RESPONSE: {
		subject: "should_retry"
		when: response_started: true
		expect: false
	}
	BUDGET: {
		subject: "should_retry"
		when: budget_left: false
		expect: false
	}
	BODY: {
		subject: "should_retry"
		when: body_available: false
		expect: false
	}
	RECOVER: {
		subject: "should_retry"
		when:    {body_available: true, budget_left: true, response_started: false}
		when:    {idempotent: true} | {possibly_sent: false}
		expect:  true
	}
	DRAIN: {
		subject: "eligible"
		when: draining: true
		expect: false
	}
}
