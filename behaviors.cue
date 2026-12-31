package bloodirection

objectives: {
	availability: #Humanize: {
		beneficiary: "Clients of the proxy"
		outcome:     "Complete a request on a healthy backend even when the primary fails."
	}
	replay_safety: #Humanize: {
		beneficiary: "Clients that send requests through the proxy"
		outcome:     "Prevent a retry from executing the same operation twice."
	}
	response_integrity: #Humanize: {
		beneficiary: "Clients consuming a response"
		outcome:     "Receive data from a single response, even during failover."
	}
}

features: {
	routing: {
		#Humanize: capability: "The proxy sends each request to the primary server if it can accept it. Otherwise, it tries an available standby."
		objectives: ["availability"]
		scenarios: {
			PREFER_PRIMARY: {#Humanize: title: "A request arrives while both servers can accept it", always: true, when: "arrival", then: "Primary"}
			DRAIN_PRIMARY:  {#Humanize: title: "The primary finishes existing requests but refuses new ones", given: primary: "draining", when: "arrival", then: "Standby"}
			DOWN_PRIMARY:   {#Humanize: title: "Only the standby server is available", given: primary: "down", when: "arrival", then: "Standby"}
			NO_UPSTREAM:    {#Humanize: title: "Neither server accepts new requests", given: {primary: "down", standby: "draining"}, when: "arrival", then: "Unavailable"}
		}
	}
	replay: {
		#Humanize: capability: "If the primary fails, the proxy can retry once on the standby. Both attempts share one deadline."
		objectives: ["availability", "replay_safety", "response_integrity"]
		scenarios: {
			LOST_PAYMENT:   {#Humanize: title: "The primary may have received the request", always: true, when: idempotent: false, then: "BadGateway"}
			UNSENT_PAYMENT: {#Humanize: title: "The connection fails before the proxy sends anything", when: {idempotent: false, possibly_sent: false}, then: "Standby"}
			LOST_READ:      {#Humanize: title: "A read request gets no reply", when: {}, then: "Standby"}
			PARTIAL_REPLY:  {#Humanize: title: "The response stops halfway", when: response_started: true, then: "Abort"}
			SPENT_BUDGET:   {#Humanize: title: "The request runs out of time", when: budget_left: false, then: "BadGateway"}
			MISSING_BODY:   {#Humanize: title: "The proxy cannot reproduce the body", when: body_available: false, then: "BadGateway"}
			PERMANENT:      {#Humanize: title: "The failure is permanent", when: transient: false, then: "BadGateway"}
			DRAIN_STANDBY:  {#Humanize: title: "The standby stops accepting new requests", when: standby: "draining", then: "BadGateway"}
			DOWN_STANDBY:   {#Humanize: title: "The standby goes down", when: standby: "down", then: "BadGateway"}
			LAST_UPSTREAM:  {#Humanize: title: "The last available backend fails", given: primary: "down", when: {}, then: "BadGateway"}
		}
	}
}
