package bloodirection

assumptions: {
	delivery: #Humanize: {
		statement: "The transport reports nothing sent only if it wrote no request bytes."
		risk:      "If the transport reports a sent request as unsent, the proxy can send it to both servers."
	}
	response: #Humanize: {
		statement: "The transport marks the response as started before a write can reach the client."
		risk:      "A second response can corrupt a partially delivered reply."
	}
	readiness: #Humanize: {
		statement: "The transport supplies current backend states and refreshes the standby state after a failed send."
		risk:      "A retry can reach a backend that has started draining."
	}
	deadline: #Humanize: {
		statement: "Both attempts use the same request deadline. The transport checks the remaining time after each failure."
		risk:      "The first connection can consume the entire budget before the proxy sends a single byte."
	}
}

parameters: {
	CONNECT_LIMIT_MS:  {feature: "replay", #Humanize: label: "Connection timeout", unit: "ms"}
	REQUEST_BUDGET_MS: {feature: "replay", #Humanize: label: "Shared request budget", unit: "ms"}
}
