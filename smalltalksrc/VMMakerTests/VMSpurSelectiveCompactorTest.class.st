Class {
	#name : 'VMSpurSelectiveCompactorTest',
	#superclass : 'VMSpurInitializedOldSpaceTest',
	#category : 'VMMakerTests-MemoryTests',
	#package : 'VMMakerTests',
	#tag : 'MemoryTests'
}

{ #category : 'helpers' }
VMSpurSelectiveCompactorTest >> allocateObjectInSegment: aSegment withSlots: numSlots [
	"Allocate objects until one is placed inside aSegment (fast after drainCurrentOldSpace)."

	| obj |
	obj := self newOldSpaceObjectWithSlots: numSlots.
	[ obj < aSegment segStart or: [ obj >= aSegment segLimit ] ]
		whileTrue: [ obj := self newOldSpaceObjectWithSlots: numSlots ].
	^ obj
]

{ #category : 'helpers' }
VMSpurSelectiveCompactorTest >> drainCurrentOldSpace [
	"Consume free chunks in existing segments with unreferenced objects so subsequent allocations land in a newly added segment."

	#( 4096 512 64 8 2 ) do: [ :slots |
		| bytes |
		bytes := memory objectBytesForSlots: slots.
		[ memory totalFreeOldSpace >= (bytes + 64) ] whileTrue: [
			self newOldSpaceObjectWithSlots: slots ] ]
]

{ #category : 'helpers' }
VMSpurSelectiveCompactorTest >> growIntoNewSegment [
	"Drain existing segments and grow old space by a fresh segment, returning the new SpurSegmentInfo."

	self drainCurrentOldSpace.
	memory
		growOldSpaceByAtLeast: 32 * 1024
		callingOperation: 'VMSpurSelectiveCompactorTest'.
	^ memory segmentManager segments at: memory segmentManager numSegments - 1
]

{ #category : 'running' }
VMSpurSelectiveCompactorTest >> initializationOptions [

	^ super initializationOptions , {
		  #compactorClass.
		  #SpurSelectiveCompactor.
		  #TempVectReadBarrier.
		  true }
]

{ #category : 'helpers' }
VMSpurSelectiveCompactorTest >> initializeEmptySchedulerForPostCompaction [
	"SpurSelectiveCompactor>>postCompactionAction calls followProcessList; ensure SchedulerAssociation points to a valid scheduler with an empty processLists array."

	| schedulerAssoc scheduler processLists |
	processLists := self newOldSpaceObjectWithSlots: 0.
	scheduler := self newOldSpaceObjectWithSlots: 2.
	memory storePointer: 0 ofObject: scheduler withValue: processLists.
	memory storePointer: 1 ofObject: scheduler withValue: memory nilObject.
	schedulerAssoc := self newOldSpaceObjectWithSlots: 2.
	memory storePointer: 1 ofObject: schedulerAssoc withValue: scheduler.
	memory splObj: SchedulerAssociation put: schedulerAssoc
]

{ #category : 'running' }
VMSpurSelectiveCompactorTest >> setUp [

	super setUp.
	self initializeEmptySchedulerForPostCompaction.
	stackBuilder
		addNewFrame;
		buildStack
]

{ #category : 'tests' }
VMSpurSelectiveCompactorTest >> testCompactorIsSelectiveCompactor [

	self assert: (memory compactor isKindOf: SpurSelectiveCompactor)
]

{ #category : 'tests' }
VMSpurSelectiveCompactorTest >> testFullGCCompactsSparseSecondSegmentAndReclaimsOnNextGC [

	| seg1 liveA liveB hashA hashB origA movedA |
	memory fullGC.
	seg1 := self growIntoNewSegment.
	self assert: memory segmentManager numSegments >= 2.

	liveA := self allocateObjectInSegment: seg1 withSlots: 2.
	liveB := self allocateObjectInSegment: seg1 withSlots: 2.

	memory storePointer: 0 ofObject: liveA withValue: liveB.
	memory storePointer: 1 ofObject: liveA withValue: (memory integerObjectOf: 42).
	memory storePointer: 0 ofObject: liveB withValue: (memory integerObjectOf: 99).
	memory storePointer: 1 ofObject: liveB withValue: (memory integerObjectOf: 7).

	hashA := memory hashBitsOf: liveA.
	hashB := memory hashBitsOf: liveB.
	origA := liveA.

	self keepObjectInVMVariable1: liveA.

	"First fullGC selectively compacts sparse segment 1 by forwarding live objects into segmentToFill"
	memory fullGC.
	self assert: (memory isForwarded: origA).
	movedA := memory followForwarded: origA.
	self deny: movedA equals: origA.
	self deny: (movedA >= seg1 segStart and: [ movedA < seg1 segLimit ]).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace.

	"Second fullGC follows forwarders, updates references, and frees the compacted segment"
	memory fullGC.

	liveA := self keptObjectInVMVariable1.
	self deny: (memory isForwarded: liveA).

	liveB := memory followField: 0 ofObject: liveA.
	self deny: (memory isForwarded: liveB).
	self assert: (memory hashBitsOf: liveA) equals: hashA.
	self assert: (memory hashBitsOf: liveB) equals: hashB.
	self assert: (memory fetchPointer: 1 ofObject: liveA) equals: (memory integerObjectOf: 42).
	self assert: (memory fetchPointer: 0 ofObject: liveB) equals: (memory integerObjectOf: 99).
	self assert: (memory fetchPointer: 1 ofObject: liveB) equals: (memory integerObjectOf: 7).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurSelectiveCompactorTest >> testFullGCOnSingleSegmentPreservesLiveObjects [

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
VMSpurSelectiveCompactorTest >> testFullGCSkipsSegmentContainingPinnedObject [

	| seg1 pinnedObj pinnedAddress pinnedHash neighborObj neighborHash |
	memory fullGC.
	seg1 := self growIntoNewSegment.
	self assert: memory segmentManager numSegments >= 2.

	pinnedObj := self allocateObjectInSegment: seg1 withSlots: 2.
	neighborObj := self allocateObjectInSegment: seg1 withSlots: 2.
	pinnedObj := memory pinObject: pinnedObj.
	memory storePointer: 0 ofObject: pinnedObj withValue: neighborObj.
	memory storePointer: 1 ofObject: pinnedObj withValue: (memory integerObjectOf: 55).
	memory storePointer: 0 ofObject: neighborObj withValue: (memory integerObjectOf: 88).

	pinnedAddress := pinnedObj.
	pinnedHash := memory hashBitsOf: pinnedObj.
	neighborHash := memory hashBitsOf: neighborObj.
	self keepObjectInVMVariable1: pinnedObj.

	memory fullGC.

	"Selective compactor must not compact a segment that contains a pinned object"
	self deny: (memory compactor isSegmentBeingCompacted: seg1).
	self deny: (memory isForwarded: pinnedAddress).
	self assert: self keptObjectInVMVariable1 equals: pinnedAddress.
	self assert: (memory isPinned: pinnedAddress).
	self assert: (memory hashBitsOf: pinnedAddress) equals: pinnedHash.

	neighborObj := memory fetchPointer: 0 ofObject: pinnedAddress.
	self assert: (memory hashBitsOf: neighborObj) equals: neighborHash.
	self assert: (memory fetchPointer: 1 ofObject: pinnedAddress) equals: (memory integerObjectOf: 55).
	self assert: (memory fetchPointer: 0 ofObject: neighborObj) equals: (memory integerObjectOf: 88).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurSelectiveCompactorTest >> testFullGCWithOversizedObjectInSecondSegmentPreservesSlots [

	| seg1 largeObj largeHash |
	memory fullGC.
	seg1 := self growIntoNewSegment.
	self assert: memory segmentManager numSegments >= 2.

	largeObj := self allocateObjectInSegment: seg1 withSlots: 300.
	memory storePointer: 0 ofObject: largeObj withValue: (memory integerObjectOf: 111).
	memory storePointer: 299 ofObject: largeObj withValue: (memory integerObjectOf: 222).
	largeHash := memory hashBitsOf: largeObj.
	self keepObjectInVMVariable1: largeObj.

	memory fullGC.
	memory fullGC.

	largeObj := self keptObjectInVMVariable1.
	self deny: (memory isForwarded: largeObj).
	self assert: (memory numSlotsOf: largeObj) equals: 300.
	self assert: (memory hashBitsOf: largeObj) equals: largeHash.
	self assert: (memory fetchPointer: 0 ofObject: largeObj) equals: (memory integerObjectOf: 111).
	self assert: (memory fetchPointer: 299 ofObject: largeObj) equals: (memory integerObjectOf: 222).
	self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace
]

{ #category : 'tests' }
VMSpurSelectiveCompactorTest >> testMultipleConsecutiveFullGCCyclesKeepFreeSpaceConsistent [

	| root child |
	memory fullGC.
	self growIntoNewSegment.

	root := self newOldSpaceObjectWithSlots: 2.
	self keepObjectInVMVariable1: root.

	1 to: 4 do: [ :i |
		self newOldSpaceObjectWithSlots: 10.
		child := self newOldSpaceObjectWithSlots: 2.
		memory storePointer: 0 ofObject: child withValue: (memory integerObjectOf: i).
		memory storePointer: 0 ofObject: self keptObjectInVMVariable1 withValue: child.
		memory fullGC.
		root := self keptObjectInVMVariable1.
		child := memory fetchPointer: 0 ofObject: root.
		self assert: (memory fetchPointer: 0 ofObject: child) equals: (memory integerObjectOf: i).
		self assert: memory totalFreeListBytes equals: memory totalFreeOldSpace ]
]
