package bloodirection

// Map each scenario to a fault. The relay buffers the whole request before
// dispatch, so only the scripted transport can lose a body during replay.
_faults: {
	PREFER_PRIMARY: "ok"
	DRAIN_PRIMARY:  "ok"
	DOWN_PRIMARY:   "ok"
	NO_UPSTREAM:    "ok"
	LOST_PAYMENT:   "close"
	UNSENT_PAYMENT: "noListener"
	LOST_READ:      "close"
	PARTIAL_REPLY:  "truncate"
	SPENT_BUDGET:   "stall"
	PERMANENT:      "malformed"
	DRAIN_STANDBY:  "close"
	DOWN_STANDBY:   "close"
	LAST_UPSTREAM:  "close"
}

// A new scenario needs an explicit fixture or an explanation for its absence.
tcpCases: [for id, ex in _network {
	let fault = _faults[id]
	let scenario = features[ex.featureName].scenarios[id]
	let f = scenario.when
	name:        id
	constraints: ex.matches
	primary:     scenario.given.primary
	standby:     scenario.given.standby
	let headers = "\(ex._request) HTTP/1.1\r\nHost: localhost\r\n"
	if ex._request == _get {request: "\(headers)\r\n"}
	if ex._request == _post {request: "\(headers)Content-Length: 4\r\n\r\ntest"}
	if f == "arrival" {
		fresh:   scenario.given.standby
		failure: null
	}
	if f != "arrival" {
		fresh:   [if f.standby != _|_ {f.standby}, scenario.given.standby][0]
		failure: {for k, v in f if k != "standby" {"\(k)": v == true}}
	}
	event:      fault
	firstReply: {ok: _ok, close: "", noListener: "", truncate: _partial, stall: "", malformed: "invalid\r\n\r\n"}[fault]
	nextReply:  _ok
	response:   observers.loopback.facts.reply.expect[id]
	attempts:   ex.sends
	received:   observers.loopback.facts.recipients.expect[id]
}]
