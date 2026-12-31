package bloodirection

// A contributor declares each link in one direction. The review derives the
// reverse links. References must resolve in this revision, including in CI.
#Text:       string & =~"\\S"
#Identifier: string & =~"^[A-Za-z_][A-Za-z0-9_]*$"
#CheckID:    string & =~"^[A-Z][A-Z_]*$"

objectives: [string]:  #Objective
assumptions: [string]: #Assumption
features: [string]:    #Feature
constraints: [string]: #Constraint

change?: null | {#Humanize!: {title?: #Text, intent!: #Text}}

// The compiler supplies the value of each named Blood constant.
parameters: [#Identifier]: {
	feature!: #FeatureID
	#Humanize: label!: #Text
	label:    #Humanize.label
	unit!:    #Text
}

#Objective: {
	#Humanize: {beneficiary!: #Text, outcome!: #Text}
	beneficiary: #Humanize.beneficiary
	outcome:     #Humanize.outcome
}
#Assumption: {
	#Humanize: {statement!: #Text, risk!: #Text}
	statement: #Humanize.statement
	risk:      #Humanize.risk
	requires?:  [#Requirement, ...#Requirement]
}

// A requirement selects a measurement, not the test process exit code.
#Requirement: {
	observer!:  #Identifier
	fact!:      #Identifier
	scenarios!: [#CheckID, ...#CheckID]
}

observers: [#Identifier]: {
	#Humanize: label!: #Text
	label:      #Humanize.label
	directory!: string & =~"^[a-zA-Z0-9_-]+(/[a-zA-Z0-9_-]+)*$"
	test!:      #Identifier & =~"^Test[A-Z]"
	inputs:     *[] | [...#Text]
	facts!: [#Identifier]: {
		expect!: [#CheckID]: string
		// Only these public descriptions can appear in a review.
		#Humanize: {label!: #Text, values!: [string]: #Text}
		label:  #Humanize.label
		values: #Humanize.values
	}
}

#ObjectiveID:  or([for id, _ in objectives {id}])
#FeatureID:    or([for id, _ in features {id}])
#AssumptionID: or([for id, _ in assumptions {id}])

#Feature: {
	#Humanize: capability!: #Text
	capability: #Humanize.capability
	objectives!: [#ObjectiveID, ...#ObjectiveID]
	scenarios!: [string]: #Scenario
}

// A behavior constrains either an observed result or a public signature.
#Constraint: {
	feature!: #FeatureID
	#Humanize: effect!: #Text
	effect:   #Humanize.effect
	assumes:  *[] | [#AssumptionID, ...#AssumptionID]
	subject!: #Identifier
	when!:    {...}
	expect!:  bool
} | {
	feature!: #FeatureID
	#Humanize: effect!: #Text
	effect:   #Humanize.effect
	assumes:  *[] | [#AssumptionID, ...#AssumptionID]
	subject!: #Identifier
	input!:   #Identifier
	output!:  #Identifier
	needs!:   [...#Identifier]
}
