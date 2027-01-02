"
I check the answer of the code zone to the question whether a method or PIC in it has a selector, which spares Cogit>>unlinkSendsOf:isMNUSelector: a visit to every method. `No` has to be true whatever happened to the methods and the selectors; `yes` may be wrong.
"
Class {
	#name : 'VMSelectorsInZoneTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'methods under test' }
VMSelectorsInZoneTest >> methodToCompile [

	^ 17
]

{ #category : 'helpers' }
VMSelectorsInZoneTest >> selectorWithHash: anInteger [

	| selector |
	selector := self newOldSpaceObjectWithSlots: 0.
	memory setHashBitsOf: selector to: anInteger.
	^ selector
]

{ #category : 'tests' }
VMSelectorsInZoneTest >> testEmptyZoneHasNoSelector [

	self deny: (cogit methodZone mayHaveSelector: (self selectorWithHash: 1234))
]

{ #category : 'tests' }
VMSelectorsInZoneTest >> testImmediateSelectorMayAlwaysBeThere [
	"It has no hash in a header."

	self assert: (cogit methodZone mayHaveSelector: (memory integerObjectOf: 7))
]

{ #category : 'tests' }
VMSelectorsInZoneTest >> testSelectorOfMethodIsThereAndAnotherIsNot [

	| selector |
	selector := self selectorWithHash: 1234.
	self jitMethod: (self findMethod: #methodToCompile) selector: selector.
	self assert: (cogit methodZone mayHaveSelector: selector).
	self deny: (cogit methodZone mayHaveSelector: (self selectorWithHash: 1235))
]

{ #category : 'tests' }
VMSelectorsInZoneTest >> testSelectorThatBecameAnotherIsThere [

	| old new method |
	old := self selectorWithHash: 1234.
	new := self selectorWithHash: 1235.
	method := self jitMethod: (self findMethod: #methodToCompile) selector: old.
	memory forward: old to: new.
	cogit followForwardedLiteralsIn: method.
	self assert: method selector equals: new.
	self assert: (cogit methodZone mayHaveSelector: new)
]

{ #category : 'tests' }
VMSelectorsInZoneTest >> testSelectorsAreForgottenWithTheMethods [

	| selector |
	selector := self selectorWithHash: 1234.
	self jitMethod: (self findMethod: #methodToCompile) selector: selector.
	cogit methodZone clearCogCompiledCode.
	self deny: (cogit methodZone mayHaveSelector: selector)
]

{ #category : 'tests' }
VMSelectorsInZoneTest >> testSelectorsOfSurvivorsAreThereAfterCompaction [

	| gone kept method |
	gone := self selectorWithHash: 1234.
	kept := self selectorWithHash: 1235.
	method := self jitMethod: (self findMethod: #methodToCompile) selector: gone.
	self jitMethod: (self findMethod: #methodToCompile) selector: kept.
	cogit methodZone freeMethod: method.
	cogit methodZone planCompaction.
	cogit methodZone relocateMethodsPreCompaction.
	cogit methodZone compactCompiledCode.
	self deny: (cogit methodZone mayHaveSelector: gone).
	self assert: (cogit methodZone mayHaveSelector: kept)
]
