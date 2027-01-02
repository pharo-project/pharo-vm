Class {
	#name : 'VMModifiedCodeFlushTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#instVars : [
		'selector',
		'callerCogMethod',
		'calleeCogMethod',
		'returnAddress',
		'recorder'
	],
	#pools : [
		'CogMethodConstants'
	],
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'utils' }
VMModifiedCodeFlushTest >> flushesAround: anAddress [

	^ recorder ranges select: [ :range | range key < anAddress and: [ range value >= anAddress ] ]
]

{ #category : 'running' }
VMModifiedCodeFlushTest >> initialCodeSize [

	^ 16 * 1024
]

{ #category : 'utils' }
VMModifiedCodeFlushTest >> jitFillingMethods [

	3 timesRepeat: [ self jitMethod: (self findMethod: #methodToCompile1) ]
]

{ #category : 'utils' }
VMModifiedCodeFlushTest >> recordFlushes [

	recorder := VMICacheFlushRecorder on: cogit processor.
	cogit instVarNamed: #processor put: recorder
]

{ #category : 'utils' }
VMModifiedCodeFlushTest >> runCallerUntil: anAddress [

	self createFramefulCallFrom: callerAddress.
	self prepareStackForSendReceiver: memory falseObject arguments: { memory falseObject }.
	self runFrom: callerCogMethod address + cogit noCheckEntryOffset until: anAddress
]

{ #category : 'running' }
VMModifiedCodeFlushTest >> setUp [
	"A caller whose send is linked to a callee, with other methods around them."

	super setUp.
	selector := memory falseObject.
	"An unlinked send is given the index of its selector, which is looked for in the special selectors first."
	memory coInterpreter
		specialSelectorArray: (self newOldSpaceObjectWithSlots: 2);
		specialSelector: 0 put: selector.
	self jitFillingMethods.
	callerCogMethod := self jitMethod: (self findMethod: #methodWithSend:) selector: selector.
	self jitFillingMethods.
	calleeCogMethod := self jitMethod: (self findMethod: #methodWithSend) selector: selector.
	self runCallerUntil: sendTrampolineAddress.
	returnAddress := machineSimulator getReturnAddress.
	cogit
		linkSendAt: returnAddress
		in: callerCogMethod methodObject
		to: calleeCogMethod
		offset: cogit entryOffset
		receiver: memory falseObject
]

{ #category : 'tests' }
VMModifiedCodeFlushTest >> testChangingAnOutOfLineLiteralFlushesNothing [

	cogit backEnd class literalsManagerClass = OutOfLineLiteralsManager ifFalse: [ ^ self skip ].
	self recordFlushes.

	(cogit instVarNamed: #literalsManager) noteLiteralModifiedAt: returnAddress.
	cogit flushModifiedCode.

	self assert: recorder ranges isEmpty
]

{ #category : 'tests' }
VMModifiedCodeFlushTest >> testCodeFarApartIsFlushedSeparately [

	| start |
	start := calleeCogMethod asInteger.
	self recordFlushes.

	cogit noteCodeModifiedFrom: start to: start + 4.
	cogit noteCodeModifiedFrom: start + 64 to: start + 68.
	cogit noteCodeModifiedFrom: start + 4096 to: start + 4100.
	cogit flushModifiedCode.
	cogit flushModifiedCode.

	self assert: recorder ranges asArray equals: {
			(start -> (start + 68)).
			(start + 4096 -> (start + 4100)) }
]

{ #category : 'tests' }
VMModifiedCodeFlushTest >> testUnlinkingSendsFlushesOnlyTheCallSite [

	self runCallerUntil: calleeCogMethod asInteger + cogit entryOffset.
	self recordFlushes.

	cogit unlinkSendsOf: selector isMNUSelector: false.

	self assert: recorder ranges size equals: 1.
	self assert: recorder ranges first key > callerCogMethod asInteger.
	self assert: recorder ranges first value equals: returnAddress.
	self runCallerUntil: sendTrampolineAddress.
	self assert: machineSimulator instructionPointerRegisterValue equals: sendTrampolineAddress
]

{ #category : 'tests' }
VMModifiedCodeFlushTest >> testUnlinkingSendsToAMethodInAPICFlushesTheCallSite [
	"Freeing the PIC unlinks the sends to it, which has to be flushed as well."

	| otherCogMethod pic |
	otherCogMethod := self jitMethod: (self findMethod: #methodWithSend) selector: selector.
	pic := cogit
		cogPICSelector: selector
		numArgs: 0
		Case0Method: calleeCogMethod
		Case1Method: otherCogMethod methodObject
		tag: (cogit objectRepresentation inlineCacheTagForInstance: (memory integerObjectOf: 7))
		isMNUCase: false.
	cogit backEnd rewriteCallAt: returnAddress target: pic asInteger + cogit entryOffset.
	self recordFlushes.

	cogit unlinkSendsTo: calleeCogMethod methodObject andFreeIf: false.

	self assert: pic cmType equals: CMFree.
	self deny: (self flushesAround: returnAddress) isEmpty.
	self runCallerUntil: sendTrampolineAddress.
	self assert: machineSimulator instructionPointerRegisterValue equals: sendTrampolineAddress
]
