package bloodirection

import "strings"

// The fixture provides readiness. Neither socket can verify live health.
assumptions: {
	delivery: requires: [{observer: "loopback", fact: "recipients", scenarios: ["LOST_PAYMENT", "UNSENT_PAYMENT", "LOST_READ"]}]
	response: requires: [{observer: "loopback", fact: "reply", scenarios: ["PARTIAL_REPLY"]}]
	deadline: requires: [{observer: "loopback", fact: "elapsed", scenarios: ["SPENT_BUDGET"]}]
}

_success: "200 OK"
_partial: "HTTP/1.1 \(_success)\r\nContent-Length: 2\r\n\r\nO"
_ok:      "\(_partial)K"
_status: {for action, err in _errors {"\(action)": "\(err.code) \(err.reason)"}}
_responses: {
	Complete: _ok
	Abort:    _partial
	for action, status in _status {"\(action)": "HTTP/1.1 \(status)\r\nContent-Length: 0\r\n\r\n"}
}

// The relay retains the complete body before dispatch.
_network: {for id, ex in examples if id != "MISSING_BODY" {"\(id)": ex}}
observers: loopback: {
	#Humanize: label: "Loopback TCP"
	directory: "tcp"
	test:      "TestTCP"
	inputs:    ["workspace.blood"]
	facts: {
		recipients: {
			#Humanize: {
				label:  "Request received by"
				values: {"": "Neither backend", "1": "Primary only", "2": "Standby only", "12": "Primary → standby", "21": "Standby → primary"}
			}
			expect: {for id, ex in _network {
				let targets = strings.TrimPrefix("\(ex.sends)", "0")
				let f = features[ex.featureName].scenarios[id].when
				if f == "arrival" {"\(id)": targets}
				if f != "arrival" {
					if f.possibly_sent {"\(id)": targets}
					if !f.possibly_sent {"\(id)": strings.TrimPrefix(targets, "1")}
				}
			}}
		}
		reply: {
			#Humanize: {
				label: "Client received"
				values: {
					"\(_ok)":      "\(_success) · complete response"
					"\(_partial)": "\(_success) · 1 of 2 body bytes, then EOF"
					for action, status in _status {"\(_responses[action])": status}
				}
			}
			expect: {for id, ex in _network {"\(id)": _responses[ex.result]}}
		}
		elapsed: {
			#Humanize: {
				label:  "Client wait for a stalled backend"
				values: {expired: "At least one second", early: "Less than one second"}
			}
			expect: SPENT_BUDGET: "expired"
		}
	}
}
