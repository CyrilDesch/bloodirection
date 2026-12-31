package bloodirection

change: {
	scenarios: ["LOST_PAYMENT", "UNSENT_PAYMENT"]
	#Humanize: {
		title:  "Route requests to a standby without sending the same POST twice"
		intent: "For \(_post), the proxy must distinguish a lost reply from a request it never sent."
	}
}
