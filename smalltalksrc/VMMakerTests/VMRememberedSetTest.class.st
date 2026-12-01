Class {
	#name : 'VMRememberedSetTest',
	#superclass : 'VMSpurInitializedOldSpaceTest',
	#category : 'VMMakerTests-MemoryTests',
	#package : 'VMMakerTests',
	#tag : 'MemoryTests'
}

{ #category : 'tests' }
VMRememberedSetTest >> testInitializeRememberedSetNonEmptyExitsOnInvalidOop [

	| remSet exited |
	remSet := memory fromOldSpaceRememberedSet.
	memory rememberedSet: remSet rootIndex oop: (memory integerObjectOf: 1).
	exited := false.
	interpreter quitBlock: [ exited := true ].

	remSet initializeRememberedSetShouldStartEmpty: false.

	self assert: exited
]

{ #category : 'tests' }
VMRememberedSetTest >> testInitializeRememberedSetShouldStartEmptyIgnoresInvalidOop [

	| remSet |
	remSet := memory fromOldSpaceRememberedSet.
	memory rememberedSet: remSet rootIndex oop: (memory integerObjectOf: 1).

	remSet initializeRememberedSetShouldStartEmpty: true.

	self assert: (memory addressCouldBeOldObj: remSet objectOop).
	self assert: (memory isPinned: remSet objectOop).
	self assert: (memory formatOf: remSet objectOop) equals: memory wordIndexableFormat.
	self assert: remSet rememberedSetSize equals: 0
]
