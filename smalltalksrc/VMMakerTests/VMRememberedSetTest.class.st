Class {
	#name : 'VMRememberedSetTest',
	#superclass : 'VMSpurInitializedOldSpaceTest',
	#category : 'VMMakerTests-MemoryTests',
	#package : 'VMMakerTests',
	#tag : 'MemoryTests'
}

{ #category : 'tests' }
VMRememberedSetTest >> testInitializeRememberedSetNonEmptyExitsOnInvalidOop [

	| remSet |
	remSet := memory fromOldSpaceRememberedSet.
	memory
		storePointerUnchecked: remSet rootIndex
		ofObject: memory classTableRootObj
		withValue: (memory integerObjectOf: 1).

	self
		should: [ remSet initializeRememberedSetShouldStartEmpty: false ]
		raise: Error
		whoseDescriptionIncludes: 'Remembered Set is in an invalid position'
		description: 'Non-empty remembered set with invalid oop should signal an error'
]

{ #category : 'tests' }
VMRememberedSetTest >> testInitializeRememberedSetShouldStartEmptyIgnoresInvalidOop [

	| remSet |
	remSet := memory fromOldSpaceRememberedSet.
	memory
		storePointerUnchecked: remSet rootIndex
		ofObject: memory classTableRootObj
		withValue: (memory integerObjectOf: 1).

	remSet initializeRememberedSetShouldStartEmpty: true.

	self assert: (memory addressCouldBeOldObj: remSet objectOop).
	self assert: (memory isPinned: remSet objectOop).
	self assert: (memory formatOf: remSet objectOop) equals: memory wordIndexableFormat.
	self assert: remSet rememberedSetSize equals: 0
]
