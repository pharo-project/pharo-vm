Class {
	#name : 'VMSpurPlanningCompactorTest',
	#superclass : 'VMSpurInitializedOldSpaceTest',
	#category : 'VMMakerTests-MemoryTests',
	#package : 'VMMakerTests',
	#tag : 'MemoryTests'
}

{ #category : 'running' }
VMSpurPlanningCompactorTest >> setUp [

	super setUp.
	stackBuilder
		addNewFrame;
		buildStack
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testCompactorIsPlanningCompactor [

	self assert: (memory compactor isKindOf: SpurPlanningCompactor)
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testFullGCCompactsDeadGapAndUpdatesReferenceChain [

	| gapStart liveA liveB liveC hashA hashB hashC |
	memory fullGC.

	gapStart := self newOldSpaceObjectWithSlots: 10.
	self newOldSpaceObjectWithSlots: 10.
	self newOldSpaceObjectWithSlots: 10.

	liveA := self newOldSpaceObjectWithSlots: 2.
	liveB := self newOldSpaceObjectWithSlots: 2.
	liveC := self newOldSpaceObjectWithSlots: 1.

	memory storePointer: 0 ofObject: liveA withValue: liveB.
	memory storePointer: 1 ofObject: liveA withValue: (memory integerObjectOf: 42).
	memory storePointer: 0 ofObject: liveB withValue: liveC.
	memory storePointer: 1 ofObject: liveB withValue: (memory integerObjectOf: 99).
	memory storePointer: 0 ofObject: liveC withValue: (memory integerObjectOf: 7).

	hashA := memory hashBitsOf: liveA.
	hashB := memory hashBitsOf: liveB.
	hashC := memory hashBitsOf: liveC.

	self keepObjectInVMVariable1: liveA.

	memory fullGC.

	liveA := self keptObjectInVMVariable1.
	liveB := memory fetchPointer: 0 ofObject: liveA.
	liveC := memory fetchPointer: 0 ofObject: liveB.

	self assert: liveA <= gapStart.
	self assert: (memory hashBitsOf: liveA) equals: hashA.
	self assert: (memory hashBitsOf: liveB) equals: hashB.
	self assert: (memory hashBitsOf: liveC) equals: hashC.
	self assert: (memory fetchPointer: 1 ofObject: liveA) equals: (memory integerObjectOf: 42).
	self assert: (memory fetchPointer: 1 ofObject: liveB) equals: (memory integerObjectOf: 99).
	self assert: (memory fetchPointer: 0 ofObject: liveC) equals: (memory integerObjectOf: 7).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testFullGCWithNoDeadObjectsPreservesLiveObjects [

	| obj1 obj2 hash1 hash2 |
	memory fullGC.

	obj1 := self newOldSpaceObjectWithSlots: 2.
	obj2 := self newOldSpaceObjectWithSlots: 2.
	memory storePointer: 0 ofObject: obj1 withValue: obj2.
	memory storePointer: 1 ofObject: obj2 withValue: (memory integerObjectOf: 123).

	hash1 := memory hashBitsOf: obj1.
	hash2 := memory hashBitsOf: obj2.
	self keepObjectInVMVariable1: obj1.

	memory fullGC.

	obj1 := self keptObjectInVMVariable1.
	obj2 := memory fetchPointer: 0 ofObject: obj1.
	self assert: (memory hashBitsOf: obj1) equals: hash1.
	self assert: (memory hashBitsOf: obj2) equals: hash2.
	self assert: (memory fetchPointer: 1 ofObject: obj2) equals: (memory integerObjectOf: 123).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testFullGCWithOversizedObjectSlidesAndPreservesSlots [

	| gapStart largeObj largeHash |
	memory fullGC.

	gapStart := self newOldSpaceObjectWithSlots: 20.
	self newOldSpaceObjectWithSlots: 20.

	largeObj := self newOldSpaceObjectWithSlots: 300.
	memory storePointer: 0 ofObject: largeObj withValue: (memory integerObjectOf: 111).
	memory storePointer: 299 ofObject: largeObj withValue: (memory integerObjectOf: 222).
	largeHash := memory hashBitsOf: largeObj.
	self keepObjectInVMVariable1: largeObj.

	memory fullGC.

	largeObj := self keptObjectInVMVariable1.
	self assert: largeObj < (gapStart + (40 * memory wordSize)).
	self assert: (memory numSlotsOf: largeObj) equals: 300.
	self assert: (memory hashBitsOf: largeObj) equals: largeHash.
	self assert: (memory fetchPointer: 0 ofObject: largeObj) equals: (memory integerObjectOf: 111).
	self assert: (memory fetchPointer: 299 ofObject: largeObj) equals: (memory integerObjectOf: 222).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testFullGCWithPinnedObjectPreservesPinnedAddressAndUpdatesPointer [

	| pinnedObj pinnedAddress pinnedHash movableObj oldMovableAddress movableHash |
	memory fullGC.

	self newOldSpaceObjectWithSlots: 10.
	pinnedObj := self newOldSpaceObjectWithSlots: 1.
	pinnedObj := memory pinObject: pinnedObj.
	self deny: pinnedObj equals: 0.
	pinnedAddress := pinnedObj.
	pinnedHash := memory hashBitsOf: pinnedObj.

	self newOldSpaceObjectWithSlots: 10.
	movableObj := self newOldSpaceObjectWithSlots: 1.
	oldMovableAddress := movableObj.
	memory storePointer: 0 ofObject: movableObj withValue: (memory integerObjectOf: 55).
	movableHash := memory hashBitsOf: movableObj.

	memory storePointer: 0 ofObject: pinnedObj withValue: movableObj.
	self keepObjectInVMVariable1: pinnedObj.

	memory fullGC.

	pinnedObj := self keptObjectInVMVariable1.
	movableObj := memory fetchPointer: 0 ofObject: pinnedObj.
	self assert: pinnedObj equals: pinnedAddress.
	self assert: movableObj < oldMovableAddress.
	self assert: (memory isPinned: pinnedObj).
	self assert: (memory hashBitsOf: pinnedObj) equals: pinnedHash.
	self assert: (memory hashBitsOf: movableObj) equals: movableHash.
	self assert: (memory fetchPointer: 0 ofObject: movableObj) equals: (memory integerObjectOf: 55).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testGarbageCollectForSnapshotCompactsAndMaintainsIntegrity [

	| rootObj childObj rootHash childHash |
	memory fullGC.

	1 to: 5 do: [ :i | self newOldSpaceObjectWithSlots: 8 ].
	rootObj := self newOldSpaceObjectWithSlots: 1.
	1 to: 5 do: [ :i | self newOldSpaceObjectWithSlots: 8 ].
	childObj := self newOldSpaceObjectWithSlots: 1.
	memory storePointer: 0 ofObject: childObj withValue: (memory integerObjectOf: 321).
	memory storePointer: 0 ofObject: rootObj withValue: childObj.

	rootHash := memory hashBitsOf: rootObj.
	childHash := memory hashBitsOf: childObj.
	self keepObjectInVMVariable1: rootObj.

	memory garbageCollectForSnapshot.

	rootObj := self keptObjectInVMVariable1.
	childObj := memory fetchPointer: 0 ofObject: rootObj.
	self assert: (memory hashBitsOf: rootObj) equals: rootHash.
	self assert: (memory hashBitsOf: childObj) equals: childHash.
	self assert: (memory fetchPointer: 0 ofObject: childObj) equals: (memory integerObjectOf: 321).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurPlanningCompactorTest >> testMultipleConsecutiveFullGCsMaintainHeapIntegrity [

	| rootObj rootHash |
	memory fullGC.

	rootObj := self newOldSpaceObjectWithSlots: 1.
	memory storePointer: 0 ofObject: rootObj withValue: (memory integerObjectOf: 1).
	rootHash := memory hashBitsOf: rootObj.
	self keepObjectInVMVariable1: rootObj.

	1 to: 5 do: [ :cycle |
		| child |
		self newOldSpaceObjectWithSlots: 12.
		child := self newOldSpaceObjectWithSlots: 1.
		memory storePointer: 0 ofObject: child withValue: (memory integerObjectOf: cycle).
		memory storePointer: 0 ofObject: self keptObjectInVMVariable1 withValue: child.
		memory fullGC.
		rootObj := self keptObjectInVMVariable1.
		self assert: (memory hashBitsOf: rootObj) equals: rootHash.
		self assert: (memory fetchPointer: 0 ofObject: (memory fetchPointer: 0 ofObject: rootObj))
			equals: (memory integerObjectOf: cycle).
		self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace ]
]
