package bloodirection

// Observe every Boolean combination, including inputs with no matching rule.
_bool: [false, true]
_bindings: {
	should_retry: {
		type: "Attempt"
		inputs: [for i in _bool for s in _bool for b in _bool for r in _bool for l in _bool {
			idempotent: i, possibly_sent: s, body_available: b, response_started: r, budget_left: l
		}]
		#Humanize: {
			capability: "A separate check indicated whether a retry was allowed."
			results:    {"true": "Retry allowed", "false": "Retry refused"}
			fields: {
				idempotent:       {"true": "Idempotent request", "false": "Non-idempotent request"}
				possibly_sent:    {"true": "delivery uncertain", "false": "nothing sent"}
				body_available:   {"true": "body available", "false": "body unavailable"}
				response_started: {"true": "response started", "false": "no response started"}
				budget_left:      {"true": "time remaining", "false": "deadline reached"}
			}
		}
	}
	eligible: {
		type:   "Backend"
		inputs: [for h in _bool for d in _bool {healthy: h, draining: d}]
		#Humanize: {
			capability: "The proxy core reported whether a server could accept a request."
			results:    {"true": "Backend eligible", "false": "Backend excluded"}
			fields: {
				healthy:  {"true": "Healthy backend", "false": "Unhealthy backend"}
				draining: {"true": "draining", "false": "not draining"}
			}
		}
	}
}
