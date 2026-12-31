package bloodirection

import (
	"list"
	"strings"
)

// An arrival ends when the proxy selects a destination. A failure describes what
// the transport reports after the first attempt. Both backends start ready.
#State: "ready" | "draining" | "down"
#Scenario: {
	#Humanize?: {title!: #Text}
	given: {
		primary: *"ready" | #State
		standby: *"ready" | #State
	}
	when!:  "arrival" | #Failure
	then!:  "Primary" | "Standby" | "Unavailable" | "BadGateway" | "Abort"
	always: *false | bool
}
#Failure: {
	standby?:         #State
	transient:        *true | bool
	idempotent:       *true | bool
	possibly_sent:    *true | bool
	body_available:   *true | bool
	response_started: *false | bool
	budget_left:      *true | bool
}

_get:  "GET /"
_post: "POST /test-idempotence"

_errors: {
	BadGateway:  {code: 502, reason: "Bad Gateway"}
	Unavailable: {code: 503, reason: "Service Unavailable"}
}

_states: {
	ready:    {healthy: true, draining: false, #Humanize: "accepts new requests"}
	draining: {healthy: true, draining: true, #Humanize: "only finishes existing requests"}
	down:     {healthy: false, draining: false, #Humanize: "is unavailable"}
}

examples: {for feature, group in features for id, ex in group.scenarios {
	"\(id & #CheckID)": {
		featureName: feature
		if ex.#Humanize != _|_ {title: ex.#Humanize.title}
		always: ex.always
		facts: {
			given: ex.given
			if ex.when == "arrival" {when: null}
			if ex.when != "arrival" {when: ex.when}
			then: ex.then
		}
		let pool = ex.given
		let event = ex.when
		_request: [if event != "arrival" if !event.idempotent {_post}, _get][0]
		#Humanize: {
			let servers = [
				if pool.primary == "ready" && pool.standby == "ready" {"Both the primary and standby servers accept new requests."},
				"The primary server \(_states[pool.primary].#Humanize). The standby \(_states[pool.standby].#Humanize).",
			][0]
			if event == "arrival" {
				given: servers
				when:  "A client sends a new request to the proxy."
				then: {
					Primary:     "The proxy sends the request only to the primary server."
					Standby:     "The proxy sends the request only to the standby server."
					Unavailable: "The proxy returns HTTP \(_errors.Unavailable.code) to the client without contacting either server."
				}[ex.then]
			}
			if event != "arrival" {
				let target = [if pool.primary == "ready" {"primary"}, "standby"][0]
				given: "\(servers) The client sends \(_request)."
				when: strings.Join([
					if event.transient {"The connection to the \(target) fails temporarily."},
					if !event.transient {"The proxy detects a permanent failure on the \(target)."},
					if event.possibly_sent {"The request may already have reached the \(target)."},
					if !event.possibly_sent {"The proxy has sent no request bytes."},
					if event.response_started {"The client may already have received part of the response."},
					if !event.budget_left {"The request deadline has passed."},
					if !event.body_available {"The proxy no longer has the request body."},
					if event.standby != _|_ {"The standby now \(_states[event.standby].#Humanize)."},
				], " ")
				then: {
					Standby:    "The proxy retries the request once on the standby server."
					BadGateway: "The proxy returns HTTP \(_errors.BadGateway.code) to the client without retrying the request."
					Abort:      "The proxy closes the connection to the client without starting another response."
				}[ex.then]
			}
		}
		if ex.then == "Primary" || ex.then == "Standby" {result: "Complete"}
		if ex.then != "Primary" && ex.then != "Standby" {result: ex.then}

		// Match declared conditions. A dependency does not establish execution.
		_inputs: [...{subject: string, values: {...}}]
		if event == "arrival" {
			_inputs: [for state in [pool.primary, if pool.primary != "ready" {pool.standby}] {
				subject: "eligible", values: _states[state]
			}]
			sends: {Primary: 1, Standby: 2, Unavailable: 0}[ex.then]
		}
		if event != "arrival" {
			let attempt = {for k, v in event if k != "transient" && k != "standby" {"\(k)": v == true}}
			_inputs: [
				if event.response_started || (event.transient && pool.primary == "ready") {
					subject: "should_retry", values: attempt
				},
				if event.standby != _|_ {subject: "eligible", values: _states[event.standby]},
			]
			if pool.primary != "ready" {sends: 2}
			if pool.primary == "ready" {
				if ex.then == "Standby" {sends: 12}
				if ex.then != "Standby" {sends: 1}
			}
		}
		_matches: {for key, rule in constraints if rule.needs == _|_
		for input in _inputs if input.subject == rule.subject
		if (close(input.values) & rule.when) != _|_ {"\(key)": true}}
		matches: list.SortStrings([for key, _ in _matches {key}])
	}
}}
