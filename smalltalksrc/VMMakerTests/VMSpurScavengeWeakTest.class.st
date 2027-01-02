Class {
	#name : 'VMSpurScavengeWeakTest',
	#superclass : 'VMSpurInitializedOldSpaceTest',
	#category : 'VMMakerTests-MemoryTests',
	#package : 'VMMakerTests',
	#tag : 'MemoryTests'
}

{ #category : 'test-format' }
VMSpurScavengeWeakTest >> testNewWeakObjectShouldBeInstanceOfWeakClass [

	| weakObjectOop |
	self createWeakArrayClass.
	weakObjectOop := self newWeakObjectOfSize: 1.

	self assert: (memory fetchClassOfNonImm: weakObjectOop) equals: ourWeakClass
]

{ #category : 'test-format' }
VMSpurScavengeWeakTest >> testNewWeakObjectShouldHaveClassIndexOfItsClass [

	| weakObjectOop classIndex |
	self createWeakArrayClass.
	weakObjectOop := self newWeakObjectOfSize: 1.

	classIndex := memory classIndexOf: weakObjectOop.
	
	self assert: classIndex equals: (memory ensureBehaviorHash: ourWeakClass)
]

{ #category : 'tests' }
VMSpurScavengeWeakTest >> testScavengeOldWeakObjectReferencingForwarderToYoungShouldKeepIt [

	"The old referent of a weak object may be a forwarder to a young object: the forwarder is remembered, so the
	 young object survives, and the weak object still leads to it."
	| weakObject oldObject youngObject hash arrFrom arrTo |
	self createWeakArrayClass.
	weakObject := self newWeakObjectOfSize: 2.
	memory coInterpreter newMethod: weakObject.
	memory flushNewSpace.
	weakObject := memory remapObj: weakObject.
	oldObject := self newOldSpaceObjectWithSlots: 1.
	youngObject := self newObjectWithSlots: 1.
	hash := memory hashBitsOf: youngObject.
	memory storePointer: 0 ofObject: weakObject withValue: oldObject.
	memory storePointer: 1 ofObject: weakObject withValue: self newZeroSizedObject.
	arrFrom := self newArrayWithSlots: 1.
	arrTo := self newArrayWithSlots: 1.
	memory storePointer: 0 ofObject: arrFrom withValue: oldObject.
	memory storePointer: 0 ofObject: arrTo withValue: youngObject.
	memory become: arrFrom with: arrTo twoWay: false copyHash: false.
	self assert: (memory isForwarded: oldObject).
	self assert: (memory isRemembered: oldObject).

	memory doScavenge: 1 "TenureByAge".

	self assert: (memory hashBitsOf: (memory followField: 0 ofObject: weakObject)) equals: hash.
	self assert: (memory fetchPointer: 1 ofObject: weakObject) equals: memory nilObject
]

{ #category : 'tests' }
VMSpurScavengeWeakTest >> testScavengeOldWeakObjectReferencingNonSurvivorShouldBeNilled [

	| weakObjectOop nonWeakObjectOop nonWeakObjectHash nilHash |
	self createWeakArrayClass.
	weakObjectOop := self newWeakObjectOfSize: 1.

	"Force object to not be collected by putting them in special variables"
	memory coInterpreter newMethod: weakObjectOop.
	memory flushNewSpace.
	weakObjectOop := memory remapObj: weakObjectOop.

	nonWeakObjectOop := self newZeroSizedObject.
	nonWeakObjectHash := memory hashBitsOf: nonWeakObjectOop.
	memory storePointer: 0 ofObject: weakObjectOop withValue: nonWeakObjectOop.
	
	nilHash := memory hashBitsOf: memory nilObject.
	memory doScavenge: 1 "TenureByAge".	
	
	self
		assert: (memory hashBitsOf: (memory fetchPointer: 0 ofObject: weakObjectOop))
		equals: nilHash
]

{ #category : 'tests' }
VMSpurScavengeWeakTest >> testScavengeWeakObjectReferencingNonSurvivorShouldBeNilled [

	| weakObjectOop nonWeakObjectOop nilHash |
	self createWeakArrayClass.
	weakObjectOop := self newWeakObjectOfSize: 1.
	nonWeakObjectOop := self newZeroSizedObject.
	memory storePointer: 0 ofObject: weakObjectOop withValue: nonWeakObjectOop.
	
	"Force object to not be collected by putting them in special variables"
	memory coInterpreter newMethod: weakObjectOop.
	nilHash := memory hashBitsOf: memory nilObject.
	memory doScavenge: 1 "TenureByAge".
	weakObjectOop := memory remapObj: weakObjectOop.	
	
	self
		assert: (memory hashBitsOf: (memory fetchPointer: 0 ofObject: weakObjectOop))
		equals: nilHash
]

{ #category : 'tests' }
VMSpurScavengeWeakTest >> testScavengeWeakObjectReferencingSurvivorShouldLeaveWeakObjectAsIs [

	| weakObjectOop nonWeakObjectOop nonWeakObjectHash |
	self createWeakArrayClass.
	weakObjectOop := self newWeakObjectOfSize: 1.
	nonWeakObjectOop := self newZeroSizedObject.
	nonWeakObjectHash := memory hashBitsOf: nonWeakObjectOop.
	memory storePointer: 0 ofObject: weakObjectOop withValue: nonWeakObjectOop.
	
	"Force object to not be collected by putting them in special variables"
	memory coInterpreter newMethod: weakObjectOop.
	memory coInterpreter profileSemaphore: nonWeakObjectOop.

	memory doScavenge: 1 "TenureByAge".
	weakObjectOop := memory remapObj: weakObjectOop.	
	
	self
		assert: (memory hashBitsOf: (memory fetchPointer: 0 ofObject: weakObjectOop))
		equals: nonWeakObjectHash
]
