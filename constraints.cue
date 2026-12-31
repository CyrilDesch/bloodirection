package bloodirection

// These are predicates over all matching inputs, independent of the examples.
constraints: {
	NO_DUPLICATE: {
		feature: "replay"
		#Humanize: effect: "The primary can complete the operation even if its reply never arrives. A retry can apply the same change twice."
		assumes: ["delivery"]
		subject: "should_retry"
		when:    {idempotent: false, possibly_sent: true}
		expect:  false
	}
	ONE_RESPONSE: {
		feature: "replay"
		#Humanize: effect: "A retry can mix bytes from two responses. The proxy closes the connection instead."
		assumes: ["response"]
		subject: "should_retry"
		when: response_started: true
		expect: false
	}
	BUDGET: {
		feature: "replay"
		#Humanize: effect: "The first attempt used all the time available for both servers."
		assumes: ["deadline"]
		subject: "should_retry"
		when: budget_left: false
		expect: false
	}
	BODY: {
		feature: "replay"
		#Humanize: effect: "The proxy cannot send the complete request to another server."
		subject: "should_retry"
		when: body_available: false
		expect: false
	}
	RECOVER: {
		feature: "replay"
		#Humanize: effect: "The proxy can try an available standby if the first attempt sent no bytes or the operation is idempotent."
		assumes: ["delivery", "response", "deadline"]
		subject: "should_retry"
		when:    {body_available: true, budget_left: true, response_started: false}
		when:    {idempotent: true} | {possibly_sent: false}
		expect:  true
	}
	DRAIN: {
		feature: "routing"
		#Humanize: effect: "The server finishes requests already in progress and receives no new ones."
		assumes: ["readiness"]
		subject: "eligible"
		when: draining: true
		expect: false
	}
	HEALTH: {
		feature: "routing"
		#Humanize: effect: "The proxy excludes an unavailable server from the available destinations."
		assumes: ["readiness"]
		subject: "eligible"
		when: healthy: false
		expect: false
	}
	READY: {
		feature: "routing"
		#Humanize: effect: "The server can accept a new request."
		assumes: ["readiness"]
		subject: "eligible"
		when:    {healthy: true, draining: false}
		expect:  true
	}
}
