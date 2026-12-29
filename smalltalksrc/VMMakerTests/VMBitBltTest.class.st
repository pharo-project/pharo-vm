"
I test how the BitBlt primitives load their arguments when a garbage collection moves them.

A form can have its bits on an external surface, for example the one of Cairo.
The primitives then ask the surface for its format, which can call back the image and run a garbage collection.
"
Class {
	#name : 'VMBitBltTest',
	#superclass : 'VMBasicPrimitiveTest',
	#instVars : [
		'bitBlt'
	],
	#pools : [
		'VMBasicConstants'
	],
	#category : 'VMMakerTests-InterpreterTests',
	#package : 'VMMakerTests',
	#tag : 'InterpreterTests'
}

{ #category : 'helpers' }
VMBitBltTest >> moveObjects [
	"Run a garbage collection, then use again the memory where the objects were."

	| size oop |
	size := 1000.
	memory scavengingGC.
	oop := self newArrayWithSlots: size.
	memory fillObj: oop numSlots: size with: (memory integerObjectOf: 0)
]

{ #category : 'helpers' }
VMBitBltTest >> newFormWithBits: bitsOop [
	"Answer a form of 2x2 pixels with a depth of 32 bits."

	^ self newArrayWith: {
			  bitsOop.
			  (memory integerObjectOf: 2).
			  (memory integerObjectOf: 2).
			  (memory integerObjectOf: 32).
			  memory nilObject }
]

{ #category : 'helpers' }
VMBitBltTest >> newPlainForm [

	^ self newFormWithBits: (self new32BitIndexableOfSize: 4)
]

{ #category : 'helpers' }
VMBitBltTest >> newSurfaceForm [
	"The bits of such a form are the handle of its surface."

	^ self newFormWithBits: (memory integerObjectOf: 1)
]

{ #category : 'helpers' }
VMBitBltTest >> pushBitBltFrom: sourceForm to: destForm [
	"Push a BitBlt that copies all the pixels, with a color map that has no shifts, no masks and no colors."

	| zero two |
	zero := memory integerObjectOf: 0.
	two := memory integerObjectOf: 2.
	interpreter push: (self newArrayWith: {
				 destForm.
				 sourceForm.
				 memory nilObject.
				 (memory integerObjectOf: 3).
				 zero.
				 zero.
				 two.
				 two.
				 zero.
				 zero.
				 zero.
				 zero.
				 two.
				 two.
				 (self newArrayWith: {
						  memory nilObject.
						  memory nilObject.
						  memory nilObject }) }).
	interpreter argumentCount: 0
]

{ #category : 'running' }
VMBitBltTest >> setUp [

	super setUp.
	bitBlt := VMBitBltWithSurfaceSimulator new.
	bitBlt setInterpreter: memory.
	bitBlt initialiseModule
]

{ #category : 'tests' }
VMBitBltTest >> testCopyBitsFailsWithObjectMovedWhenDestinationQueryMovesObjects [

	self pushBitBltFrom: self newPlainForm to: self newSurfaceForm.
	bitBlt onSurfaceQuery: [ self moveObjects ].

	bitBlt primitiveCopyBits.

	self assert: interpreter primFailCode equals: PrimErrObjectMoved
]

{ #category : 'tests' }
VMBitBltTest >> testCopyBitsFailsWithObjectMovedWhenSourceQueryMovesObjects [

	self pushBitBltFrom: self newSurfaceForm to: self newPlainForm.
	bitBlt onSurfaceQuery: [ self moveObjects ].

	bitBlt primitiveCopyBits.

	self assert: interpreter primFailCode equals: PrimErrObjectMoved
]

{ #category : 'tests' }
VMBitBltTest >> testLoadBitBltSucceedsOnSecondTryAfterObjectMoved [

	self pushBitBltFrom: self newSurfaceForm to: self newPlainForm.
	bitBlt onSurfaceQuery: [ self moveObjects ].
	self deny: (bitBlt loadBitBltFrom: interpreter stackTop).

	interpreter initPrimCall.
	bitBlt onSurfaceQuery: [ ].

	self assert: (bitBlt loadBitBltFrom: interpreter stackTop).
	self deny: interpreter failed
]

{ #category : 'tests' }
VMBitBltTest >> testWarpBitsFailsWithObjectMovedWhenSourceQueryMovesObjects [

	self pushBitBltFrom: self newSurfaceForm to: self newPlainForm.
	bitBlt onSurfaceQuery: [ self moveObjects ].

	bitBlt primitiveWarpBits.

	self assert: interpreter primFailCode equals: PrimErrObjectMoved
]
