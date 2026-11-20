Class {
	#name : 'VMMemoryMap',
	#superclass : 'VMStructType',
	#instVars : [
		'memoryManager',
		'oldSpaceStart',
		'oldSpaceEnd',
		'newSpaceStart',
		'newSpaceEnd',
		'allocationReserve',
		'initialOldSpaceSize',
		'initialNewSpaceSize',
		'initialHeadroom',
		'memoryMapConfiguration',
		'permSpaceStart',
		'permSpaceEnd',
		'oldSpaceMask',
		'initialCodeZoneSize',
		'codeZoneStart',
		'codeZoneEnd',
		'stackPagesStart',
		'stackPagesEnd',
		'initialPermSpaceSize',
		'minPermSpaceSize',
		'objectMemory',
		'spaceMaskToUse',
		'permSpaceMask',
		'newSpaceMask'
	],
	#pools : [
		'VMBasicConstants'
	],
	#category : 'VMMaker-Memory',
	#package : 'VMMaker',
	#tag : 'Memory'
}

{ #category : 'translation' }
VMMemoryMap class >> declareCVarsIn: aCCodeGenerator [

	aCCodeGenerator
		var: #memoryMapConfiguration type: #implicit. 
]

{ #category : 'translation' }
VMMemoryMap class >> filteredInstVarNames [

	^ super filteredInstVarNames copyWithoutAll: #(memoryManager memoryMapConfiguration objectMemory)
]

{ #category : 'translation' }
VMMemoryMap class >> generateHeader: aBinaryBlock [

	aBinaryBlock
		value: 'vmMemoryMap.h'
		value: (String streamContents: [ :s | 
				 self printTypedefOn: s.
				 s cr ])
]

{ #category : 'translation' }
VMMemoryMap class >> instVarNamesAndTypesForTranslationDo: aBinaryBlock [

	self filteredInstVarNames do: [ :aName |
		aBinaryBlock value: aName value: #'uint64_t'  ].

]

{ #category : 'translation' }
VMMemoryMap class >> needsTypeTag [

	^true
]

{ #category : 'translation' }
VMMemoryMap class >> shouldBeGenerated [

	^ false
]

{ #category : 'private' }
VMMemoryMap >> allocateCodeZone [

	initialCodeZoneSize = 0 ifTrue: [ ^ self ].

	self codeZoneStart: (self
			 cCoerce: (self
					  allocateJITMemory: initialCodeZoneSize
					  _: memoryMapConfiguration codeZoneInitialAddress)
			 to: #usqInt).
	self codeZoneStart ifNil: [ self insufficientMemoryAvailableError ].

	self codeZoneEnd: codeZoneStart + initialCodeZoneSize.

	"Machine code is told apart from objects by being below new space (see #startOfObjectMemory)"
	self
		checkZone: 'code zone'
		from: self codeZoneStart
		to: self codeZoneEnd
		desired: memoryMapConfiguration codeZoneInitialAddress
		above: memoryMapConfiguration codeZoneInitialAddress
		below: memoryMapConfiguration newSpaceInitialAddress
]

{ #category : 'allocating' }
VMMemoryMap >> allocateHeap [
	<inline: false>
	
	self allocateCodeZone.
	self allocateNewObjectsSpace.
	self allocateOldObjectsSpace.
	self calculateMaskToUse.
	self allocatePermObjectsSpace.
]

{ #category : 'private' }
VMMemoryMap >> allocateJITMemory: desiredSize _: desiredPosition [ 

	<doNotGenerate>
	^ memoryManager allocate: desiredSize desiredPosition: desiredPosition
]

{ #category : 'private' }
VMMemoryMap >> allocateMemory: desiredSize BaseAddress: baseAddress [

	<doNotGenerate>
	^ memoryManager allocate: desiredSize desiredPosition: baseAddress
]

{ #category : 'private' }
VMMemoryMap >> allocateMemory: desiredSize ExactlyAt: address [

	<doNotGenerate>
	"Simulation of sqAllocateMemoryExactlyAt: allocate exactly at address or nothing"
	((address \\ memoryManager pageSize) = 0
		and: [ memoryManager wholeAt: address fits: desiredSize ])
			ifFalse: [ ^ false ].
	^ (memoryManager allocate: desiredSize desiredPosition: address) = address
]

{ #category : 'private' }
VMMemoryMap >> allocateNewObjectsSpace [

	| newSpaceSizeToAllocate |
	newSpaceSizeToAllocate := self roundToAllocationSize:
		                          self initialNewSpaceSize
		                          + self allocationReserve.

	self newSpaceStart: (self
			 allocateMemory: newSpaceSizeToAllocate
			 BaseAddress: memoryMapConfiguration newSpaceInitialAddress).

	self newSpaceStart ifNil: [ self insufficientMemoryAvailableError ].

	self newSpaceEnd: self newSpaceStart + newSpaceSizeToAllocate.

	self
		checkZone: 'new space'
		from: self newSpaceStart
		to: self newSpaceEnd
		desired: memoryMapConfiguration newSpaceInitialAddress
		above: memoryMapConfiguration newSpaceInitialAddress
		below: memoryMapConfiguration oldSpaceInitialAddress
]

{ #category : 'private' }
VMMemoryMap >> allocateOldObjectsSpace [

	| sizeToAllocate |
	sizeToAllocate := self roundToAllocationSize:
		                  self initialOldSpaceSize + self initialHeadroom.

	self oldSpaceStart: (self
			 allocateMemory: sizeToAllocate
			 BaseAddress: memoryMapConfiguration oldSpaceInitialAddress).

	self oldSpaceStart ifNil: [ self insufficientMemoryAvailableError ].

	"The platform allocator may return a different address than requested,
	 e.g. on kernels whose user virtual address space cannot reach the
	 configured base (aarch64 VA39). calculateMaskToUse recomputes the space
	 masks from the address actually obtained, so any address between new
	 space and perm space is usable."
	self
		checkZone: 'old space'
		from: self oldSpaceStart
		to: self oldSpaceStart + sizeToAllocate
		desired: memoryMapConfiguration oldSpaceInitialAddress
		above: self newSpaceEnd
		below: memoryMapConfiguration permSpaceInitialAddress.

	self setOldSpaceEnd: self oldSpaceStart + sizeToAllocate
]

{ #category : 'private' }
VMMemoryMap >> allocatePermObjectsSpace [

	| minSize |
	minSize := minPermSpaceSize max: initialPermSpaceSize.

	minSize = 0 ifTrue: [ 
		^ self ].

	minSize := self roundToPermSpaceAllocationSize: minSize.

	self permSpaceStart: (self 
		allocateMemory: minSize 
		BaseAddress: memoryMapConfiguration permSpaceInitialAddress).

	self permSpaceStart ifNil: [ self insufficientMemoryAvailableError ].

	self permSpaceStart = memoryMapConfiguration permSpaceInitialAddress 
		ifFalse: [ 
			self logError: 'Could not allocate permSpace in the expected place (%p), got %p' _: self permSpaceStart _: memoryMapConfiguration permSpaceInitialAddress.
			self error: 'Error allocating' ].

	self permSpaceEnd: self permSpaceStart + minSize.
	objectMemory setPermSpaceFreeStart: self permSpaceStart. 


]

{ #category : 'allocating' }
VMMemoryMap >> allocateSegmentOfSize: ammount minAddress: minAddress resultsIn: blockWithAddressAndSegSize [

	| sizeToRequest segmentAddress |

	<inline:true>
	<var: #sizeToRequest type:'size_t'>
	<var: #segmentAddress type: #usqInt>
	
	sizeToRequest := self roundToAllocationSize: ammount.
	segmentAddress := self allocateMemory: sizeToRequest BaseAddress: minAddress.
	
	blockWithAddressAndSegSize value: segmentAddress value: sizeToRequest.
]

{ #category : 'allocating' }
VMMemoryMap >> allocateStackPages: initialStackSize [

	<inline: false>
	<returnTypeC: #void>
	| sizeToRequest |
	sizeToRequest := self roundToAllocationSize: initialStackSize.

	self stackPagesStart: (self
			 allocateMemory: sizeToRequest
			 BaseAddress: memoryMapConfiguration stackPagesInitialAddress).

	self stackPagesStart ifNil: [ self insufficientMemoryAvailableError ].

	self stackPagesEnd: self stackPagesStart + sizeToRequest.

	"The stack pages are allocated after the heap: they must stay below it"
	self
		checkZone: 'stack pages'
		from: self stackPagesStart
		to: self stackPagesEnd
		desired: memoryMapConfiguration stackPagesInitialAddress
		above: memoryMapConfiguration stackPagesInitialAddress
		below: (self codeZoneStart = 0
				 ifTrue: [ self newSpaceStart ]
				 ifFalse: [ self codeZoneStart ]).

	self
		memset: (self cCoerce: self stackPagesStart to: #'void *')
		_: 0
		_: sizeToRequest
]

{ #category : 'utils' }
VMMemoryMap >> allocationGranularity [
	"In windows we have an allocation granularity. Maybe we have to get it from the system.
	https://docs.microsoft.com/en-us/windows/win32/api/sysinfoapi/ns-sysinfoapi-system_info"

	<returnTypeC: #sqInt>
	self cppIf: WIN32 ifTrue: [ ^ 64 * 1024 ] ifFalse: [ ^ 0 ].
	^ 0
]

{ #category : 'accessing' }
VMMemoryMap >> allocationReserve [
	^ allocationReserve
]

{ #category : 'accessing' }
VMMemoryMap >> allocationReserve: anInteger [ 

	allocationReserve := anInteger 
]

{ #category : 'initial addresses' }
VMMemoryMap >> calculateMaskToUse [

	<inline: false>
	<var: #newSpaceFirst type: #uint64_t>
	<var: #newSpaceLast type: #uint64_t>
	<var: #oldSpaceFirst type: #uint64_t>
	<var: #oldSpaceLast type: #uint64_t>
	<var: #oldSpaceLimit type: #uint64_t>
	<var: #newSpaceMaskAttempt type: #uint64_t>
	<var: #oldSpaceMaskAttempt type: #uint64_t>
	<var: #allOnes type: #uint64_t>

	| newSpaceFirst newSpaceLast oldSpaceFirst oldSpaceLast oldSpaceLimit newSpaceMaskAttempt oldSpaceMaskAttempt allOnes |

	memoryMapConfiguration confWordSize = 8
		ifTrue: [ allOnes := 16rFFFFFFFFFFFFFFFF ]
		ifFalse: [ allOnes := 16rFFFFFFFF ].

	"Once allocated, use the address actually obtained for new space: it may be
	 above its configured base when that address is taken (issue #1112)."
	newSpaceFirst := newSpaceStart = 0
		ifTrue: [ memoryMapConfiguration newSpaceInitialAddress ]
		ifFalse: [ newSpaceStart ].
	"Use the configured base until old space has actually been allocated.
	 oldSpaceStart is 0 before allocation, e.g. when this is called from
	 initializeMemoryMap. After allocation, use the address actually obtained:
	 on kernels whose user virtual address space cannot reach the configured
	 base (aarch64 VA39), the platform allocator falls back to a reachable
	 address, and the masks must be derived from it."
	oldSpaceFirst := oldSpaceStart = 0
		ifTrue: [ memoryMapConfiguration oldSpaceInitialAddress ]
		ifFalse: [ oldSpaceStart ].

	newSpaceLast := oldSpaceFirst - 1.

	oldSpaceLimit := oldSpaceFirst = memoryMapConfiguration oldSpaceInitialAddress
		ifTrue: [ memoryMapConfiguration permSpaceInitialAddress ]
		ifFalse: [ self nextPowerOfTwoAfter: oldSpaceFirst ].
	oldSpaceLast := oldSpaceLimit - 1.
	newSpaceMaskAttempt := self maskForObjectsFrom: newSpaceFirst to: newSpaceLast allOnes: allOnes.
	oldSpaceMaskAttempt := self maskForObjectsFrom: oldSpaceFirst to: oldSpaceLast allOnes: allOnes.

	self spaceMaskToUse: (newSpaceMaskAttempt bitAnd: oldSpaceMaskAttempt).
	self spaceMaskToUse = 0
		ifTrue: [ objectMemory error: 'Could not calculate mask to use to identify new/old/perm objects' ].


	self newSpaceMask: (newSpaceFirst bitAnd: self spaceMaskToUse).
	self oldSpaceMask: (oldSpaceFirst bitAnd: self spaceMaskToUse).
	self permSpaceMask: (memoryMapConfiguration permSpaceInitialAddress bitAnd: self spaceMaskToUse).
]

{ #category : 'private' }
VMMemoryMap >> checkZone: zoneName from: start to: end desired: desiredAddress above: lowerBound below: upperBound [
	"The platform allocator answers the first hole at or above the desired address.
	 The desired address may be taken, e.g. by a thread stack (issue #1112).
	 Any place is fine as long as the zone keeps the order of the spaces:
	 it must be inside [lowerBound, upperBound)."

	<inline: false>
	<var: #zoneName type: #'char *'>
	<var: #start type: #usqInt>
	<var: #end type: #usqInt>
	<var: #desiredAddress type: #usqInt>
	<var: #lowerBound type: #usqInt>
	<var: #upperBound type: #usqInt>
	(start >= lowerBound and: [ end <= upperBound ]) ifFalse: [
			self
				logError: 'Could not allocate the %s in [%p, %p): got %p'
				_: zoneName
				_: lowerBound
				_: upperBound
				_: start.
			self error: 'Error allocating' ].

	start = desiredAddress ifFalse: [
			self
				logWarn: 'Allocated the %s at %p instead of %p'
				_: zoneName
				_: start
				_: desiredAddress ]
]

{ #category : 'accessing' }
VMMemoryMap >> codeZoneEnd [

	^ codeZoneEnd
]

{ #category : 'accessing' }
VMMemoryMap >> codeZoneEnd: anInteger [ 
	codeZoneEnd := anInteger
]

{ #category : 'accessing' }
VMMemoryMap >> codeZoneStart [

	^ codeZoneStart
]

{ #category : 'accessing' }
VMMemoryMap >> codeZoneStart: anInteger [ 
	codeZoneStart := anInteger
]

{ #category : 'asserting' }
VMMemoryMap >> doCheckMemoryMap [

	self assert: (self isYoungObject: self newSpaceStart).
	self assert: (self isYoungObject: self newSpaceEnd - BytesPerWord).
	self assert: (self isOldObject: self newSpaceStart) not.
	self assert: (self isOldObject: self newSpaceEnd - BytesPerWord) not.
	self assert: (self isYoungObject: self newSpaceEnd).
	self assert: (self isYoungObject: self oldSpaceStart) not.
	self assert: (self isYoungObject: self oldSpaceEnd) not.
	self assert: (self isOldObject: self oldSpaceStart).
	self assert: (self isOldObject: self oldSpaceEnd - BytesPerWord).
	self assert: (self isOldObject: self oldSpaceEnd).

]

{ #category : 'allocating' }
VMMemoryMap >> ensureAtLeastPermSpaceOf: requestedSize [ 

	| diff |

	requestedSize = 0 ifTrue: [ ^ true ].
	
	self permSpaceStart = 0 
		ifTrue: [ 
			self initialPermSpaceSize: requestedSize.
			self allocatePermObjectsSpace.
			
			"If the space is created empty, we need to ensure that there is a small object as the first. So we can iterate all objects in the space.
			We need an small object to know that the first word is a header."
			
			objectMemory
					allocateSlotsInPermSpace: 0
					format: 0 
					classIndex: objectMemory arrayClassIndexPun.
								
			^ true. ].

	diff := requestedSize - self permSpaceSize.
	diff <= 0
		ifTrue: [ ^ true ]. 

	^ self extendPermObjectsSpaceBy: diff.
]

{ #category : 'allocating' }
VMMemoryMap >> extendPermObjectsSpaceBy: aSize [

	| requestedSize |

	requestedSize := self roundToPermSpaceAllocationSize: aSize.

	"Perm space must stay contiguous: take exactly the memory after permSpaceEnd, or nothing.
	 sqAllocateMemory would put the block elsewhere (on Windows it rounds the address up to 1 MB)
	 and leak it, or map it over what is there (MAP_FIXED on Linux)."
	(self allocateMemory: requestedSize ExactlyAt: self permSpaceEnd)
		ifFalse: [ self logError: 'Could not extend perm space.'. ^ false ].
	
	self permSpaceEnd: self permSpaceEnd + requestedSize.	
		
	^ true.
]

{ #category : 'allocating' }
VMMemoryMap >> extendPermObjectsSpaceMinimum: minimalSize [

	| size |
	
	size := 0.
	
	[ size < minimalSize ]
		whileTrue: [ size := size + (10 * 1024 * 1024) ].

	self permSpaceStart = 0 
		ifTrue: [ ^ self ensureAtLeastPermSpaceOf: size ].

	^ self extendPermObjectsSpaceBy: size
]

{ #category : 'as yet unclassified' }
VMMemoryMap >> fixedPermSpaceStart [

	<api>
	^ memoryMapConfiguration permSpaceInitialAddress
]

{ #category : 'accessing' }
VMMemoryMap >> getNewSpaceStart [

	<api>
	
	^ self newSpaceStart 
]

{ #category : 'accessing' }
VMMemoryMap >> getOldSpaceStart [

	<api>
	
	^ self oldSpaceStart 
]

{ #category : 'simulation' }
VMMemoryMap >> getpagesize [

	<doNotGenerate>
	
	^ 4096
]

{ #category : 'accessing' }
VMMemoryMap >> initialCodeZoneSize [

	^ initialCodeZoneSize
]

{ #category : 'accessing' }
VMMemoryMap >> initialCodeZoneSize: aValue [

	initialCodeZoneSize := aValue
]

{ #category : 'accessing' }
VMMemoryMap >> initialHeadroom [
	^ initialHeadroom
]

{ #category : 'accessing' }
VMMemoryMap >> initialHeadroom: anInteger [ 
	
	initialHeadroom := anInteger 
]

{ #category : 'accessing' }
VMMemoryMap >> initialNewSpaceSize [
	^ initialNewSpaceSize
]

{ #category : 'accessing' }
VMMemoryMap >> initialNewSpaceSize: anInteger [ 
	
	initialNewSpaceSize := anInteger
]

{ #category : 'accessing' }
VMMemoryMap >> initialOldSpaceSize [
	^ initialOldSpaceSize
]

{ #category : 'accessing' }
VMMemoryMap >> initialOldSpaceSize: anInteger [ 

	initialOldSpaceSize := anInteger
]

{ #category : 'accessing' }
VMMemoryMap >> initialPermSpaceSize [

	^ initialPermSpaceSize
]

{ #category : 'accessing' }
VMMemoryMap >> initialPermSpaceSize: anObject [

	initialPermSpaceSize := anObject
]

{ #category : 'initialization' }
VMMemoryMap >> initializeMemoryMap [

	initialCodeZoneSize := 0.
	initialPermSpaceSize := 0.
	minPermSpaceSize := 0.
	oldSpaceStart := 0.
	oldSpaceEnd := 0.
	newSpaceStart := 0.
	newSpaceEnd := 0.
	permSpaceStart := 0.
	permSpaceEnd := 0.
	codeZoneStart := 0.
	codeZoneEnd := 0.
	stackPagesStart := 0.
	stackPagesEnd := 0.
	permSpaceMask := -1.

	self simulationOnly: [ 
		memoryMapConfiguration := (VMMemoryMapConfiguration forWordsize:
			                          self class objectMemoryClass wordSize) new ].
		
	self calculateMaskToUse.
]

{ #category : 'private' }
VMMemoryMap >> insufficientMemoryAvailableError [

	<doNotGenerate>
	self error.
]

{ #category : 'testing objects' }
VMMemoryMap >> isInCodeZone: anOop [ 

	<api>

	^ anOop >= codeZoneStart  and: [ anOop < codeZoneEnd ]
]

{ #category : 'testing objects' }
VMMemoryMap >> isOldObject: anOop [ 

	<api>

	^ (anOop bitAnd: spaceMaskToUse) = oldSpaceMask

]

{ #category : 'testing objects' }
VMMemoryMap >> isPermanentObject: anOop [ 

	<api>

	^ anOop >= self fixedPermSpaceStart 
]

{ #category : 'testing objects' }
VMMemoryMap >> isYoungObject: anOop [ 

	<api>

	^ (anOop bitAnd: spaceMaskToUse) = newSpaceMask and: [ anOop >= newSpaceStart ]
]

{ #category : 'initial addresses' }
VMMemoryMap >> maskForObjectsFrom: firstAddress to: lastAddress allOnes: allOnes [

	<inline: false>
	<var: #firstAddress type: #uint64_t>
	<var: #lastAddress type: #uint64_t>
	<var: #allOnes type: #uint64_t>
	<var: #variableBits type: #uint64_t>
	<var: #variableMask type: #uint64_t>

	| variableBits variableMask |

	"Bound the differing bits to the word width (allOnes). This both matches
	 the uint64_t semantics of the generated C and, crucially, keeps the
	 right-shift loop finite in the Smalltalk simulator: without the mask a
	 degenerate range (e.g. lastAddress = firstAddress - 1 during early
	 initialization) yields a negative bitXor whose arithmetic right shift
	 sign-extends forever, hanging the VMMaker simulator."
	variableBits := (firstAddress bitXor: lastAddress) bitAnd: allOnes.
	variableMask := 0.
	[ variableBits ~= 0 ] whileTrue: [
		variableMask := (variableMask bitShift: 1) + 1.
		variableBits := variableBits bitShift: -1 ].

	^ variableMask bitXor: allOnes
]

{ #category : 'accessing' }
VMMemoryMap >> memoryManager [

	^ memoryManager
]

{ #category : 'accessing' }
VMMemoryMap >> memoryManager: anObject [

	memoryManager := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> memoryMapConfiguration: aConfiguration [

	<doNotGenerate>
	memoryMapConfiguration := aConfiguration
]

{ #category : 'simulation' }
VMMemoryMap >> memset: startAddress _: value _: size [
	"Step by the word size of the memory manager that does the writes:
	 BytesPerWord is shared and depends on the last VM initialized."

	<doNotGenerate>
	startAddress to: startAddress + size - 1 by: memoryManager wordSize
	do: [ :address | memoryManager longAt: address put: value ]
]

{ #category : 'accessing' }
VMMemoryMap >> minPermSpaceSize [

	^ minPermSpaceSize
]

{ #category : 'accessing' }
VMMemoryMap >> minPermSpaceSize: anObject [

	minPermSpaceSize := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> newSpaceEnd [

	^ newSpaceEnd
]

{ #category : 'accessing' }
VMMemoryMap >> newSpaceEnd: anObject [

	newSpaceEnd := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> newSpaceMask [

	^ newSpaceMask
]

{ #category : 'accessing' }
VMMemoryMap >> newSpaceMask: anObject [

	newSpaceMask := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> newSpaceStart [

	^ newSpaceStart
]

{ #category : 'accessing' }
VMMemoryMap >> newSpaceStart: anObject [

	newSpaceStart := anObject
]

{ #category : 'initial addresses' }
VMMemoryMap >> nextPowerOfTwoAfter: anAddress [

	<inline: false>
	<var: #anAddress type: #uint64_t>
	<var: #limit type: #uint64_t>

	| limit |

	limit := 1.
	[ limit <= anAddress ] whileTrue: [
		limit := limit bitShift: 1 ].
	^ limit
]

{ #category : 'accessing' }
VMMemoryMap >> objectMemory: aValue [	

	<doNotGenerate>
	objectMemory := aValue
]

{ #category : 'accessing' }
VMMemoryMap >> oldSpaceEnd [
	^ oldSpaceEnd
]

{ #category : 'accessing' }
VMMemoryMap >> oldSpaceMask [

	^ oldSpaceMask
]

{ #category : 'accessing' }
VMMemoryMap >> oldSpaceMask: anObject [

	oldSpaceMask := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> oldSpaceStart [

	^ oldSpaceStart
]

{ #category : 'accessing' }
VMMemoryMap >> oldSpaceStart: anObject [

	oldSpaceStart := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceEnd [
	^ permSpaceEnd
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceEnd: anInteger [ 

	permSpaceEnd := anInteger
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceMask [

	^ permSpaceMask
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceMask: anObject [

	permSpaceMask := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceSize [

	^ self permSpaceEnd - self permSpaceStart
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceStart [
	^ permSpaceStart
]

{ #category : 'accessing' }
VMMemoryMap >> permSpaceStart: anInteger [ 

	self assert: anInteger > oldSpaceEnd.
	permSpaceStart := anInteger 
]

{ #category : 'utils' }
VMMemoryMap >> roundToAllocationSize: anInteger [

	<inline: false>

	"First we round up to Page Size, and then we calculate the min with the platform granularity"

	| pageSize pageMask rounded |
	
	pageSize := self getpagesize.
	pageMask := (pageSize - 1) bitInvert64.

	rounded := anInteger bitAnd: pageMask.

	rounded < anInteger ifTrue: [ rounded := rounded + pageSize ].

	^ rounded max: self allocationGranularity
]

{ #category : 'utils' }
VMMemoryMap >> roundToPermSpaceAllocationSize: anInteger [

	<inline: false>

	"Perm space grows in place, right after permSpaceEnd. On Windows a new allocation can only start
	 at a multiple of the allocation granularity (64 KB), so keep the size of perm space a multiple of it
	 (roundToAllocationSize: answers at least 64 KB, but not a multiple). Elsewhere a multiple of the page
	 size is enough. Both are powers of two. Used for the first allocation and by ensureAtLeastPermSpaceOf:;
	 extendPermObjectsSpaceMinimum: already asks for multiples of 10 MB."

	| unit |

	unit := self allocationGranularity max: self getpagesize.

	^ (anInteger + unit - 1) bitAnd: (unit - 1) bitInvert64
]

{ #category : 'initialization' }
VMMemoryMap >> setOldSpaceEnd: anInteger [ 
	
	oldSpaceEnd := anInteger.
	self assert: (permSpaceStart = 0 or: [anInteger < permSpaceStart]).

]

{ #category : 'accessing' }
VMMemoryMap >> spaceMaskToUse [

	^ spaceMaskToUse
]

{ #category : 'accessing' }
VMMemoryMap >> spaceMaskToUse: anObject [

	spaceMaskToUse := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> stackPagesEnd [

	^ stackPagesEnd
]

{ #category : 'accessing' }
VMMemoryMap >> stackPagesEnd: anObject [

	stackPagesEnd := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> stackPagesStart [

	^ stackPagesStart
]

{ #category : 'accessing' }
VMMemoryMap >> stackPagesStart: anObject [

	stackPagesStart := anObject
]

{ #category : 'accessing' }
VMMemoryMap >> startOfObjectMemory [
	
	<api>
	
	"The first object space in the memory map is the newSpace."
	^ self newSpaceStart
]
