Class {
	#name : 'VMJitBigMethodTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'helpers' }
VMJitBigMethodTest >> call: aCogMethod receiver: receiverOop [
	"As callCogMethod:receiver:arguments:returnAddress: but without a time limit: the
	 simulator takes a while to go through hundreds of kilobytes of machine code."

	machineSimulator receiverRegisterValue: receiverOop.
	self pushAddress: receiverOop.
	self prepareCall.
	machineSimulator instructionPointerRegisterValue: aCogMethod address + cogit noCheckEntryOffset.
	self
		runFrom: aCogMethod address + cogit noCheckEntryOffset
		until: callerAddress
		timeout: 0.
	^ machineSimulator receiverRegisterValue
]

{ #category : 'helpers' }
VMJitBigMethodTest >> cog: aMethodOop [

	^ cogit cog: aMethodOop selector: memory falseObject
]

{ #category : 'running' }
VMJitBigMethodTest >> initialCodeSize [
	"A method must be no bigger than a quarter of the code zone, or 64k."

	^ (self selector includesSubstring: 'SmallCodeZone')
		  ifTrue: [ 256 * 1024 ]
		  ifFalse: [ 4 * 1024 * 1024 ]
]

{ #category : 'helpers' }
VMJitBigMethodTest >> largestBytecodeSize [
	"The JIT gives a method a number of abstract instructions for each of its bytes, counting
	 one byte more than the method has and ten for its entry, and refuses a method that needs
	 more than MaxNumberOfAbstractOpcodes."

	^ self maxNumberOfAbstractOpcodes // cogit estimateOfAbstractOpcodesPerBytecodes - 11
]

{ #category : 'helpers' }
VMJitBigMethodTest >> maxNumberOfAbstractOpcodes [

	^ Cogit classPool at: #MaxNumberOfAbstractOpcodes
]

{ #category : 'helpers' }
VMJitBigMethodTest >> newMethodAddingOne: count [
	"	self < 1 ifFalse: [ ^ self ].
		^ self + 1 + 1 ... + 1
	 Each addition is two bytes of bytecode and several tens of bytes of machine code: the
	 inlined addition of SmallIntegers and the send for the other cases. The branch over
	 them is conditional and spans all the additions."

	| body distance |
	body := ByteArray streamContents: [ :stream |
		        stream nextPut: 76. "push receiver"
		        count timesRepeat: [
			        stream
				        nextPut: 81; "push 1"
				        nextPut: 96 "send +" ].
		        stream nextPut: 92 "return top" ].
	distance := body size.
	self assert: distance < 32768.
	^ methodBuilder newMethod
		  literals: { memory nilObject. memory nilObject };
		  bytecodes: #[ 76 "push receiver" 81 "push 1" 98 "send <" ]
			  , (ByteArray with: 225 "extend B" with: distance // 256 with: 239 "pop and jump if false" with: distance \\ 256)
			  , body
			  , #[ 76 "push receiver" 92 "return top" ];
		  buildMethod
]

{ #category : 'helpers' }
VMJitBigMethodTest >> newMethodOfSize: byteCount [
	"No operations, then return the receiver: any number of bytes of bytecode, hardly any machine code."

	| bytes |
	bytes := ByteArray new: byteCount withAll: 95. "nop"
	bytes at: byteCount put: 88. "return receiver"
	^ methodBuilder newMethod
		  literals: { memory nilObject. memory nilObject };
		  bytecodes: bytes;
		  buildMethod
]

{ #category : 'running' }
VMJitBigMethodTest >> setUp [

	super setUp.
	self initializeSpecialSelectors
]

{ #category : 'running' }
VMJitBigMethodTest >> setUpTrampolines [

	super setUpTrampolines.

	cogit ceSendMustBeBooleanAddFalseTrampoline: (self compileTrampoline: [ cogit RetN: 0 ] named: #ceSendMustBeBooleanAddFalseTrampoline).
	cogit ceSendMustBeBooleanAddTrueTrampoline: (self compileTrampoline: [ cogit RetN: 0 ] named: #ceSendMustBeBooleanAddTrueTrampoline).

	cogit ceCheckForInterruptTrampoline: (self compileTrampoline: [ cogit RetN: 0 ] named: #ceCheckForInterruptTrampoline).
	cogit ceReturnToInterpreterTrampoline: (self compileTrampoline: [ cogit Stop ] named: #ceReturnToInterpreterTrampoline)
]

{ #category : 'tests' }
VMJitBigMethodTest >> testLargestMethodIsCompiled [

	| method cogMethod |
	method := self newMethodOfSize: self largestBytecodeSize.

	cogMethod := self cog: method.

	self assert: cogMethod notNil.
	self
		assert: (self call: cogMethod receiver: (memory integerObjectOf: 42))
		equals: (memory integerObjectOf: 42)
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodAboveTheLargestIsRefused [

	| method |
	method := self newMethodOfSize: self largestBytecodeSize + 1.

	self assert: (self cog: method) isNil.
	self assert: (cogit isUncoggable: method)
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodBiggerThanACompactionFreesIsRefusedInSmallCodeZone [
	"The machine code would fit in an empty zone of 256k but not in the quarter of it that
	 a compaction frees: the method is refused for good, not for lack of space."

	| method |
	self timeLimit: 5 minutes.
	method := self newMethodAddingOne: 3000.

	self assert: (self cog: method) isNil.
	self assert: (cogit isUncoggable: method)
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodOf2173BytesIsCompiled [
	"The largest method there was room for when the abstract instructions were indexed with 16 bits."

	self assert: (self cog: (self newMethodOfSize: 2173)) notNil
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodOf2174BytesIsCompiled [

	| cogMethod |
	cogMethod := self cog: (self newMethodOfSize: 2174).

	self assert: cogMethod notNil.
	self
		assert: (self call: cogMethod receiver: (memory integerObjectOf: 42))
		equals: (memory integerObjectOf: 42)
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodOf65535BytesIsRefused [

	self assert: self largestBytecodeSize < 65535.
	self assert: (self cog: (self newMethodOfSize: 65535)) isNil
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodOf65536BytesIsRefused [

	self assert: (self cog: (self newMethodOfSize: 65536)) isNil
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodWithMoreThan64kOfMachineCodeBranchesOverIt [

	| cogMethod |
	self timeLimit: 5 minutes.
	cogMethod := self cog: (self newMethodAddingOne: 2500).

	self assert: cogMethod notNil.
	self assert: cogMethod blockSize > 16rFFFF.
	self
		assert: (self call: cogMethod receiver: (memory integerObjectOf: 42))
		equals: (memory integerObjectOf: 42)
]

{ #category : 'tests' }
VMJitBigMethodTest >> testMethodWithMoreThan64kOfMachineCodeRuns [
	"More abstract instructions than 16 bits count, more machine code than 16 bits measure."

	| cogMethod |
	self timeLimit: 5 minutes.
	cogMethod := self cog: (self newMethodAddingOne: 8500).

	self assert: cogMethod notNil.
	self assert: cogit getOpcodeIndex > 16rFFFF.
	self assert: cogMethod blockSize > 16rFFFF.
	self
		assert: (self call: cogMethod receiver: (memory integerObjectOf: 0))
		equals: (memory integerObjectOf: 8500)
]
