Class {
	#name : 'VMJitUncoggableMethodTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'helpers' }
VMJitUncoggableMethodTest >> firstBytecodeOf: aMethodOop put: aByte [
	"The methods of these tests have two literals after the header."

	memory storeByte: 3 * memory wordSize ofObject: aMethodOop withValue: aByte
]

{ #category : 'helpers' }
VMJitUncoggableMethodTest >> newMethodWithUnknownBytecode [
	"84 is not a bytecode of the Sista V1 set; 88 returns the receiver."

	^ methodBuilder newMethod
		  literals: { memory nilObject. memory nilObject };
		  bytecodes: #[ 84 88 ];
		  buildMethod
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testCompilableMethodIsNotRemembered [

	| method |
	method := self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil).

	self assert: (cogit cog: method selector: memory falseObject) notNil.
	self deny: (cogit isUncoggable: method)
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testFlushedMethodIsCompiledAgain [
	"The image flushes a method after changing it in place (primitiveFlushCacheByMethod)."

	| method |
	method := self newMethodWithUnknownBytecode.
	cogit cog: method selector: memory falseObject.
	self firstBytecodeOf: method put: 88.

	cogit unlinkSendsTo: method andFreeIf: true.

	self deny: (cogit isUncoggable: method).
	self assert: (cogit cog: method selector: memory falseObject) notNil
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testFlushingOneMethodKeepsTheOthers [

	| methods |
	methods := (1 to: 10) collect: [ :i | self newMethodWithUnknownBytecode ].
	methods do: [ :each | cogit cog: each selector: memory falseObject ].

	cogit unlinkSendsTo: methods first andFreeIf: true.

	self deny: (cogit isUncoggable: methods first).
	methods allButFirst do: [ :each | self assert: (cogit isUncoggable: each) ]
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testManyMethodsAreAllRemembered [
	"None displaces another while the table is under half full."

	| methods |
	methods := (1 to: NumUncoggableMethods / 2) collect: [ :i | self newMethodWithUnknownBytecode ].

	methods do: [ :each | cogit cog: each selector: memory falseObject ].

	methods do: [ :each | self assert: (cogit isUncoggable: each) ]
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testMethodRefusedForLackOfCodeSpaceIsNotRemembered [
	"It can be compiled once the code zone has been compacted."

	| method |
	[
	method := self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil).
	(cogit cog: method selector: memory falseObject) notNil ] whileTrue.

	self deny: (cogit isUncoggable: method)
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testMethodWithUnknownBytecodeIsRemembered [

	| method |
	method := self newMethodWithUnknownBytecode.

	self assert: (cogit cog: method selector: memory falseObject) isNil.
	self assert: (cogit isUncoggable: method)
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testRememberedMethodIsNotCompiledAgain [
	"Make the method compilable behind the JIT's back: it is not looked at again."

	| method |
	method := self newMethodWithUnknownBytecode.
	cogit cog: method selector: memory falseObject.

	self firstBytecodeOf: method put: 88.

	self assert: (cogit cog: method selector: memory falseObject) isNil
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testRememberedMethodsAreForgottenAfterGarbageCollection [
	"The table holds addresses the garbage collector does not update."

	| method |
	method := self newMethodWithUnknownBytecode.
	cogit cog: method selector: memory falseObject.

	cogit cogitPostGCAction: GCModeNewSpace.

	self deny: (cogit isUncoggable: method)
]

{ #category : 'tests' }
VMJitUncoggableMethodTest >> testTableStartsAgainWhenHalfFull [
	"One method more than the table keeps: the table is emptied, and a method in use
	 is refused once more, then remembered again."

	| methods oftenCalled |
	oftenCalled := self newMethodWithUnknownBytecode.
	cogit cog: oftenCalled selector: memory falseObject.
	methods := (1 to: NumUncoggableMethods / 2) collect: [ :i | self newMethodWithUnknownBytecode ].
	methods do: [ :each | cogit cog: each selector: memory falseObject ].

	self assert: (cogit isUncoggable: methods last).
	self deny: (cogit isUncoggable: oftenCalled).

	cogit cog: oftenCalled selector: memory falseObject.

	self assert: (cogit isUncoggable: oftenCalled).
	self assert: (cogit isUncoggable: methods last)
]
