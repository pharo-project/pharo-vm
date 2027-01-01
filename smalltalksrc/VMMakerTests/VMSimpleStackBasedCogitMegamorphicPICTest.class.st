Class {
	#name : 'VMSimpleStackBasedCogitMegamorphicPICTest',
	#superclass : 'VMSimpleStackBasedCogitAbstractTest',
	#pools : [
		'VMMethodCacheConstants'
	],
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'tests - PIC' }
VMSimpleStackBasedCogitMegamorphicPICTest >> setUp [

	| specialSelectorsArray |
	super setUp.
	self setUpCogMethodEntry.

	memory coInterpreter
		moveMethodCacheToMemoryAt: (memory memoryManager allocate: MethodCacheEntrySize * MethodCacheSize * (interpreter sizeof: #sqInt)).

	specialSelectorsArray := self newOldSpaceObjectWithSlots: 2.
	memory coInterpreter
		specialSelectorArray: specialSelectorsArray;
		specialSelector: 0 put: memory falseObject.

	cogit generateMegamorphicICPrototype.
]

{ #category : 'tests - PIC' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testHit [

	"When the selector and the class of the receiver are in the method cache, the machine code finds
	 the method there by itself. The method has no machine code: the PIC asks to interpret it."
	| selector createdPic method class receiver |
	selector := memory trueObject.
	class := self newClassInOldSpaceWithSlots: 0 instSpec: memory nonIndexablePointerFormat.
	receiver := self newObjectWithSlots: 0 classIndex: (memory ensureBehaviorHash: class).
	method := methodBuilder newMethod buildMethod.
	interpreter messageSelector: selector.
	interpreter newMethod: method.
	interpreter addNewMethodToCache: class.

	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 0.

	cogit setCFramePointer: machineSimulator framePointerRegisterValue.
	cogit setCStackPointer: machineSimulator stackPointerRegisterValue.
	machineSimulator baseRegisterValue: cogit varBaseAddress.
	machineSimulator receiverRegisterValue: receiver.

	self
		runFrom: createdPic asInteger + cogit entryOffset
		until: (cogit picAbortTrampolineFor: 0).

	self assert: machineSimulator sendNumberOfArgumentsRegisterValue equals: method
]

{ #category : 'tests - PIC' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testLookupExistingMegamorphicICReturnsPIC [

	| selector createdPic |
	selector := memory trueObject.
	
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 1.
	
	self assert: (cogit methodZone megamorphicICWithSelector: selector) equals: createdPic.
]

{ #category : 'tests - PIC' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testLookupNonExistingMegamorphicICReturnsNil [

	self assert: (cogit methodZone megamorphicICWithSelector: memory trueObject) equals: nil
]

{ #category : 'tests - PIC' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testMiss [

	"We have to call the pic and see if it reaches the abort trampoline"
	| selector createdPic numArgs finishedSimulation |	

	selector := memory trueObject.
	numArgs := 0.
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: numArgs.
	
	cogit setCFramePointer: machineSimulator framePointerRegisterValue.
	cogit setCStackPointer: machineSimulator stackPointerRegisterValue.
	
	"Receiver is nil, class tag of the first entry is 1 (a small integer).
	 - the receiver does not match with the class tag for case 0
	 - the receiver does not match with the class tag for case 1
	 - so it should call the closed pic miss trampoline"
	machineSimulator baseRegisterValue: cogit varBaseAddress.
	machineSimulator receiverRegisterValue: memory falseObject.

	"We call to get to the abort trampoline. If this fails this will timeout"
	finishedSimulation := false.

	self runFrom: createdPic asInteger + cogit entryOffset until: inlineCacheMissTrampoline.

	"Failing all two PIC cases calls the pic trampoline.
	 - The instruction pointer is at the trampoline
	 - The class register value contains the pic
	 - the receiver register value contains the receiver"	
	self assert: machineSimulator sendNumberOfArgumentsRegisterValue equals: createdPic address
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICHasTheCorrectPicAbortTrampoline [

	| createdPic selector |

	selector := memory trueObject.
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 1.

	self
		assert: (cogit backend callTargetFromReturnAddress: createdPic asInteger + cogit missOffset)
		equals: (cogit picAbortTrampolineFor: 1)
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgs: numArgs [

	| selector createdPic |
	selector := memory trueObject.
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: numArgs.
	self assert: createdPic cmNumArgs equals: numArgs
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgsWith1 [

	self testNewMegamorphicICNumArgs: 1
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgsWith16 [

	self testNewMegamorphicICNumArgs: 16
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgsWith2 [

	self testNewMegamorphicICNumArgs: 2
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgsWith4 [

	self testNewMegamorphicICNumArgs: 4
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgsWith8 [

	self testNewMegamorphicICNumArgs: 8
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICNumArgsWithoutArgs [

	self testNewMegamorphicICNumArgs: 0
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICSelector [
	| createdPic selector |

	selector := memory trueObject.
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 1.
	self assert: createdPic selector equals: selector
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICSize [
	| createdPic selector |

	selector := memory trueObject.
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 1.
	self assert: createdPic blockSize equals: cogit megamorphicICSize.
]

{ #category : 'tests - metadata' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testNewMegamorphicICType [

	| selector createdPic |
	selector := memory trueObject.
	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 1.
	self assert: createdPic cmType equals: CMMegamorphicIC.

]

{ #category : 'tests - PIC' }
VMSimpleStackBasedCogitMegamorphicPICTest >> testRelinkCallSiteToMegamorphicICCallsNewPIC [

	| selector literalIndex method createdPic returnAfterCallAddress patchedCogMethod startAddress |
	sendTrampolineAddress := self compile: [ cogit RetN: 0 ].
	cogit ordinarySendTrampolineAt: 0 put: sendTrampolineAddress. "num args"
	self createFramefulCallFrom: callerAddress.

	literalIndex := 1.
	"The literal index is extracted from the byte0 of the instruction
	It is encoded with the bytecode number.
	The 208 is the first bytecode to send messages with zero arguments.
	The literal taken starts from zero in 208, one in 209... and so on"
	cogit byte0: 208 + literalIndex.
	selector := memory falseObject.
	method := methodBuilder newMethod
		          literalAt: literalIndex put: selector;
		          buildMethod.
	cogit methodObj: method.

	"The method will have 3 literals.
	The first literal is the methodHeader (smallInteger with flags).
	Literal 0 -> we are not using it (now it is nil)
	Literal 1 -> our selector"
	patchedCogMethod := self
		                    generateCogMethod: [ 
		                    cogit genSendLiteralSelector0ArgsBytecode ]
		                    selector: selector.

	createdPic := cogit cogMegamorphicICSelector: selector numArgs: 1.

	"We call to get to the send trampoline"
	self
		runFrom: patchedCogMethod asInteger + cogit noCheckEntryOffset
		until: sendTrampolineAddress.

	returnAfterCallAddress := machineSimulator hasLinkRegister
		                          ifTrue: [ 
		                          machineSimulator linkRegisterValue ]
		                          ifFalse: [ machineSimulator peekAddress ].
	"Let's rewrite the call site"
	cogit backEnd
		rewriteInlineCacheAt: returnAfterCallAddress
		tag: (cogit
				 inlineCacheValueForSelector: selector
				 in: patchedCogMethod
				 at: returnAfterCallAddress)
		target: createdPic asInteger + cogit entryOffset.
		
	startAddress := patchedCogMethod address + cogit noCheckEntryOffset.	
	
	cogit flushICacheFrom: startAddress to: startAddress + 32.

	"Let's rerun it to check if it gets to the patched address megamorphicIC"
	self
		runFrom: startAddress
		until: createdPic asInteger + cogit entryOffset.

	self
		assert: machineSimulator instructionPointerRegisterValue
		equals: createdPic asInteger + cogit entryOffset
]
