Class {
	#name : 'VMImageReadingTest',
	#superclass : 'VMAbstractImageFormatTest',
	#instVars : [
		'originalNilObjectIdentityHash',
		'permanentObject',
		'originalPermanentObjectIdentityHash',
		'useMMap',
		'minPermSpaceSize'
	],
	#category : 'VMMakerTests-ImageFormat',
	#package : 'VMMakerTests',
	#tag : 'ImageFormat'
}

{ #category : 'utilities' }
VMImageReadingTest >> buildFreshSimulator [

	environmentBuilder := VMSimulatedEnvironmentBuilder new.
	environmentBuilder
		interpreterClass: self interpreterClass;
		objectMemoryClass: self memoryClass;
		initializationOptions: self initializationOptions;
		wordSize: self wordSize;
		useComposedImageFormatAsDefault: useComposedImageFormat.

	environmentBuilder doBuildSimulator.

	interpreter := environmentBuilder interpreter.
	memory := environmentBuilder objectMemory
]

{ #category : 'utilities' }
VMImageReadingTest >> changeStartAddressOfPermSpaceTo: newAddress [

	| file contents oldAddress |
	file := self imageFileName asFileReference / 'permSpace.ston'.
	contents := file contents.
	oldAddress := (self metadataFrom: 'permSpace.ston') startAddress.

	file ensureDelete.
	file writeStreamDo: [ :stream | 
		stream nextPutAll: (contents copyReplaceAll: oldAddress printString with: newAddress printString) ].

	self assert: (self metadataFrom: 'permSpace.ston') startAddress equals: newAddress
]

{ #category : 'query' }
VMImageReadingTest >> dataFrom: fileName [

	^ self imageFileName asFileReference / fileName
]

{ #category : 'accessing' }
VMImageReadingTest >> initializationOptions [

	^ super initializationOptions , { #CloneOnGC. false. #CloneOnScavenge. false }
]

{ #category : 'utilities' }
VMImageReadingTest >> initializeMinPermSpaceSize [

	"The memory map needs the memory manager, that otherwise is created when opening the image"

	interpreter memoryManager: MachineSimulatorMemoryManager new.
	memory memoryManager: interpreter memoryManager.
	interpreter memoryManager wordSize: memory wordSize.

	memory setMinimalPermSpaceSize: minPermSpaceSize
]

{ #category : 'utilities' }
VMImageReadingTest >> loadImage [

	self loadImageWithMemoryManager: nil
]

{ #category : 'utilities' }
VMImageReadingTest >> loadImageHeaderOnly [
	"Load only the header of the saved image, as the VM does before allocating the heap
	 (see SpurImageReader>>#readImageFromFile:StartingAt:).
	 At this point specialObjectsOop holds the address read from the header,
	 but the heap is not mapped yet."

	| reader |
	self buildFreshSimulator.

	reader := imageReaderClass
		          newWithMemory: memory
		          andInterpreter: interpreter.
	reader loadHeaderToMemory:
		(reader readHeaderFromImage: self imageFileName)
]

{ #category : 'utilities' }
VMImageReadingTest >> loadImageWithMemoryManager: aMemoryManagerOrNil [
	"When aMemoryManagerOrNil is nil, the simulator creates its default memory manager."

	self buildFreshSimulator.
	
	memory setUseMMapWhenPossible: useMMap.
	minPermSpaceSize > 0 ifTrue: [ self initializeMinPermSpaceSize ].

	aMemoryManagerOrNil ifNotNil: [
		aMemoryManagerOrNil wordSize: self wordSize.
		interpreter memoryManager: aMemoryManagerOrNil.
		memory memoryManager: aMemoryManagerOrNil ].
	
	interpreter openOn: self imageFileName extraMemory: 0.
]

{ #category : 'utilities' }
VMImageReadingTest >> loadImageWithMemoryMapConfiguration: aMemoryMapConfiguration [

	self buildFreshSimulator.
	
	memory setUseMMapWhenPossible: useMMap.
	minPermSpaceSize > 0 ifTrue: [ self initializeMinPermSpaceSize ].
	aMemoryMapConfiguration ifNotNil: [ :config |
		interpreter memoryManager ifNil: [
			interpreter memoryManager: (MachineSimulatorMemoryManager new
				 wordSize: self wordSize;
				 yourself).
			memory memoryManager: interpreter memoryManager ].
		memory ensureMemoryMap.
		memory getMemoryMap memoryMapConfiguration: config.
		memory getMemoryMap calculateMaskToUse ].
	
	interpreter openOn: self imageFileName extraMemory: 0.
]

{ #category : 'query' }
VMImageReadingTest >> metadataFrom: fileName [

	| writtenHeader |
	writtenHeader := (self imageFileName asFileReference / fileName) contents.
	^ STON fromString: writtenHeader
]

{ #category : 'utilities' }
VMImageReadingTest >> removeFileSizeFromPermSpaceMetadata [

	"Write the metadata as it was before having the fileSize"

	| metadata file |
	metadata := self metadataFrom: 'permSpace.ston'.
	file := self imageFileName asFileReference / 'permSpace.ston'.

	file ensureDelete.
	file writeStreamDo: [ :stream | 
		stream
			nextPutAll: 'ComposedMetadataStruct {'; lf;
			tab; nextPutAll: '#startAddress : '; print: metadata startAddress; nextPutAll: ','; lf;
			tab; nextPutAll: '#dataSize : '; print: metadata dataSize; lf;
			nextPutAll: '}' ].

	self assert: (self metadataFrom: 'permSpace.ston') dataSize equals: metadata dataSize.
	self assert: (self metadataFrom: 'permSpace.ston') fileSize equals: 0
]

{ #category : 'utilities' }
VMImageReadingTest >> saveImage [

	memory garbageCollectForSnapshot.

	self assert: interpreter successful.

	super saveImage.
	
	memory postSnapshot.

]

{ #category : 'initialization' }
VMImageReadingTest >> setUp [

	super setUp.

	useMMap := false.
	minPermSpaceSize := 0.

	"ByteArrayClass is asserted while loading image"
	memory classByteArray: (self newClassInOldSpaceWithSlots: 0 instSpec: (memory byteFormatForNumBytes: 0)).
	memory ensureBehaviorHash: memory classByteArray.
	
	originalNilObjectIdentityHash := memory hashBitsOf: memory nilObject.
]

{ #category : 'tests - mmap' }
VMImageReadingTest >> testLoadingEmptyPermanentSpaceUsingMMap [

	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	self saveImage.

	useMMap := true.
	self loadImage.

	self assert: memory getMemoryMap permSpaceStart equals: 0.
	self assert: memory getMemoryMap permSpaceEnd equals: 0
]

{ #category : 'tests' }
VMImageReadingTest >> testLoadingEmptyPermanentSpaceWithMinPermSpaceSize [

	| map |
	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	self saveImage.

	minPermSpaceSize := 1024 * 1024.
	self loadImage.

	map := memory getMemoryMap.
	self assert: map permSpaceStart equals: map fixedPermSpaceStart.
	self assert: map permSpaceSize equals: minPermSpaceSize.
	self assert: memory permSpaceFreeStart equals: map permSpaceStart
]

{ #category : 'tests' }
VMImageReadingTest >> testLoadingImageHeaderDoesNotMarkHeapAsInitialized [

	self saveImage.
	self loadImageHeaderOnly.

	self deny: memory isHeapInitialized
]

{ #category : 'tests' }
VMImageReadingTest >> testLoadingImageMarksHeapAsInitialized [

	self saveImage.
	self loadImage.

	self assert: memory isHeapInitialized
]

{ #category : 'tests' }
VMImageReadingTest >> testLoadingImageWithMovedSegmentsWritesOnlyPermFieldsPointingIntoThem [
	"Segments after the first one move on load (their bridges are removed).
	 The perm space can be mapped copy-on-write, so swizzling must not write the perm fields that keep their value."

	| segmentSize oldObj permToPerm permOther permToOld recorder newOldObj |
	useComposedImageFormat ifFalse: [ ^ self skip ].

	memory growOldSpaceByAtLeast: 12 * 1024 callingOperation: 'test'.
	segmentSize := memory growOldSpaceByAtLeast: 12 * 1024 callingOperation: 'test'.
	self assert: memory segmentManager numSegments equals: 3.

	"Big enough to be allocated in the last segment"
	oldObj := self newOldSpaceObjectWithSlots: segmentSize / 2 // memory wordSize.
	memory splObj: 4 put: oldObj. "Store object in SpecialObjects Array to keep it"
	self assert: oldObj > (memory segmentManager segments at: 2) segStart.

	permToPerm := self newPermanentObjectWithSlots: 2.
	permOther := self newPermanentObjectWithSlots: 1.
	permToOld := self newPermanentObjectWithSlots: 1.
	memory storePointer: 0 ofObject: permToPerm withValue: permOther.
	memory storePointer: 1 ofObject: permToPerm withValue: (memory integerObjectOf: 42).
	memory storePointer: 0 ofObject: permOther withValue: permToPerm.
	memory storePointer: 0 ofObject: permToOld withValue: oldObj.

	self saveImage.
	recorder := VMWriteRecordingMemoryManager new.
	self loadImageWithMemoryManager: recorder.

	newOldObj := memory splObj: 4.
	self deny: newOldObj equals: oldObj.
	self assert: (memory fetchPointer: 0 ofObject: permToOld) equals: newOldObj.
	self assert: (memory fetchPointer: 0 ofObject: permToPerm) equals: permOther.
	"permToPerm and permOther"
	self assert: (recorder writtenAddressesFrom: permToPerm to: permToOld) isEmpty.
	self assert:
		(recorder writtenAddresses includes: permToOld + memory baseHeaderSize)
]

{ #category : 'tests - mmap' }
VMImageReadingTest >> testLoadingPermanentSpaceUsingMMap [

	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	permanentObject := self newPermanentByteObjectOfSize: 14.
	0 to: 13 do: [ :index | memory storeByte: index ofObject: permanentObject withValue: index + 100 ].
	originalPermanentObjectIdentityHash := memory hashBitsOf: permanentObject.

	self saveImage.

	useMMap := true.
	self loadImage.

	self assert: (memory isPermanent: permanentObject).
	self assert: (memory hashBitsOf: permanentObject) equals: originalPermanentObjectIdentityHash.
	0 to: 13 do: [ :index | self assert: (memory fetchByte: index ofObject: permanentObject) equals: index + 100 ]
]

{ #category : 'tests - mmap' }
VMImageReadingTest >> testLoadingPermanentSpaceUsingMMapRespectsMinPermSpaceSize [

	| metadata map |
	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	permanentObject := self newPermanentByteObjectOfSize: 14.
	originalPermanentObjectIdentityHash := memory hashBitsOf: permanentObject.

	self saveImage.
	metadata := self metadataFrom: 'permSpace.ston'.

	useMMap := true.
	minPermSpaceSize := metadata fileSize * 2.
	self loadImage.

	map := memory getMemoryMap.
	self assert: map permSpaceStart equals: map fixedPermSpaceStart.
	self assert: map permSpaceSize equals: minPermSpaceSize.
	self assert: memory permSpaceFreeStart equals: map permSpaceStart + metadata dataSize.
	self assert: (memory hashBitsOf: permanentObject) equals: originalPermanentObjectIdentityHash
]

{ #category : 'tests - mmap' }
VMImageReadingTest >> testLoadingPermanentSpaceUsingMMapSetsLimits [

	| metadata map |
	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	self newPermanentByteObjectOfSize: 14.

	self saveImage.
	metadata := self metadataFrom: 'permSpace.ston'.

	useMMap := true.
	self loadImage.

	map := memory getMemoryMap.
	self assert: map permSpaceStart equals: map fixedPermSpaceStart.
	self assert: map permSpaceSize equals: metadata fileSize.
	self assert: memory permSpaceFreeStart equals: map permSpaceStart + metadata dataSize
]

{ #category : 'tests - mmap' }
VMImageReadingTest >> testLoadingPermanentSpaceUsingMMapWithWrongBaseFails [

	| wrongAddress |
	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	self newPermanentByteObjectOfSize: 14.

	self saveImage.

	wrongAddress := memory getMemoryMap fixedPermSpaceStart + 16r100000.
	self changeStartAddressOfPermSpaceTo: wrongAddress.

	useMMap := true.
	self
		should: [ self loadImage ]
		raise: Error
		whoseDescriptionIncludes: 'Expecting Base'
		description: 'Loading an image with a wrong base should fail'.

	"It should fail before modifying the memory map"
	self assert: memory getMemoryMap permSpaceStart equals: 0.
	self assert: memory getMemoryMap permSpaceEnd equals: 0
]

{ #category : 'tests - mmap' }
VMImageReadingTest >> testLoadingPermanentSpaceUsingMMapWithoutFileSizeReadsTheFile [

	| metadata map |
	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].

	permanentObject := self newPermanentByteObjectOfSize: 14.
	0 to: 13 do: [ :index | memory storeByte: index ofObject: permanentObject withValue: index + 100 ].
	originalPermanentObjectIdentityHash := memory hashBitsOf: permanentObject.

	self saveImage.
	metadata := self metadataFrom: 'permSpace.ston'.
	self removeFileSizeFromPermSpaceMetadata.

	useMMap := true.
	self loadImage.

	map := memory getMemoryMap.
	self assert: map permSpaceStart equals: map fixedPermSpaceStart.
	self assert: map permSpaceSize >= metadata dataSize.
	self assert: memory permSpaceFreeStart equals: map permSpaceStart + metadata dataSize.

	self assert: (memory hashBitsOf: permanentObject) equals: originalPermanentObjectIdentityHash.
	0 to: 13 do: [ :index | self assert: (memory fetchByte: index ofObject: permanentObject) equals: index + 100 ]
]

{ #category : 'tests' }
VMImageReadingTest >> testMovingObjectsToPermSpaceReduceOldSpace [

	| obj magicNumber initSegmentSize initPermSpaceSize finalSegmentSize finalPermSpaceSize |
	imageReaderClass ~= ComposedImageReader ifTrue: [ ^ self skip ].

	magicNumber := 77.
	obj := self newOldSpaceArrayWithSlots: magicNumber.
	memory splObj: 4 put: obj. "Store object in SpecialObjects Array to keep it"

	self saveImage.
	memory allOldSpaceObjectsDo: [ :oop | "Remap" 
		(memory numSlotsOf: oop) = magicNumber ifTrue: [ obj := oop ] ].

	initSegmentSize := (self dataFrom: 'seg0.data') size.
	initPermSpaceSize := (self dataFrom: 'permSpace.data') size.

	self assert: initSegmentSize > 0.
	self assert: initPermSpaceSize equals: 0.

	self assert: (self metadataFrom: 'seg0.ston') dataSize equals: initSegmentSize.
	self assert: (self metadataFrom: 'permSpace.ston') dataSize equals: initPermSpaceSize.

	"------------------------------------------------------------------------------"

	self assert: (memory numSlotsOf: obj) equals: 77.

	memory moveToPermSpace: obj.

	self saveImage.

	finalSegmentSize := (self dataFrom: 'seg0.data') size.
	finalPermSpaceSize := (self dataFrom: 'permSpace.data') size.

	self assert: finalPermSpaceSize > 0.

	self assert: (self metadataFrom: 'seg0.ston') fileSize equals: finalSegmentSize.
	self assert: (self metadataFrom: 'permSpace.ston') fileSize equals: finalPermSpaceSize
]

{ #category : 'tests' }
VMImageReadingTest >> testPrintAllStacksBeforeLoadingTheHeapDoesNotFail [
	"An error raised while allocating the heap prints all the stacks.
	 It should not crash because the heap is not loaded yet (issue #1112)."

	self saveImage.
	self loadImageHeaderOnly.

	self shouldnt: [ interpreter printAllStacks ] raise: Error
]

{ #category : 'tests' }
VMImageReadingTest >> testPrintCallStackBeforeLoadingTheHeapDoesNotFail [
	"A crash while allocating the heap prints the call stack.
	 It should not crash because the heap is not loaded yet (issue #1112)."

	self saveImage.
	self loadImageHeaderOnly.

	self shouldnt: [ interpreter printCallStack ] raise: Error
]

{ #category : 'tests' }
VMImageReadingTest >> testReadingSTONHeader [

	| headerStruct headerFile |

	imageReaderClass ~= ComposedImageReader ifTrue: [ ^ self skip ].

	self saveImage.	
	headerStruct := SpurImageHeaderStruct new.
	headerFile := (self imageFileName asFileReference  / 'header.ston') readStream.
	
	imageReader readSTONFrom: headerFile into: headerStruct .

	headerFile position: 0.

	self assert: (self stonPretty: headerStruct) equals: headerFile contents.
]

{ #category : 'tests' }
VMImageReadingTest >> testSavedImageLoadsUnderSmallerMemoryMapConfiguration [

	"Regression test for #955: an image saved under the 64-bit memory map
	 (oldSpace at 16r10000000000) and loaded under a smaller memory map
	 (where permSpaceInitialAddress is 16r80000000, below the saved oldSpace
	 base) must still swizzle old-space pointers instead of misclassifying
	 save-time oops against the load-time permSpace boundary."

	self wordSize = 8 ifFalse: [ ^ self skip ].

	self saveImage.
	self loadImageWithMemoryMapConfiguration:
		VMMemoryMapConfigurationFor32Bits new.

	self
		assert: originalNilObjectIdentityHash
		equals: (memory hashBitsOf: memory nilObject)
]

{ #category : 'tests' }
VMImageReadingTest >> testSavedImageRelocatesPermanentSpaceAlone [

	"Relocate only permanent space (bytesToShift = 0 for oldSpace) to exercise
	 SpurSegmentManager>>#hasPermSpaceSwizzleDelta when oldSpace does not move."

	| saveConfig loadConfig oldObj oldObjHash permObj permObjHash loadedOldObj loadedPermObj |
	(useComposedImageFormat and: [ self wordSize = 8 ]) ifFalse: [
		^ self skip ].

	saveConfig := VMMemoryMapTestConfiguration new
		newSpaceInitialAddress: 16r3D000000000;
		oldSpaceInitialAddress: 16r40000000000;
		permSpaceInitialAddress: 16r44000000000;
		yourself.
	loadConfig := VMMemoryMapTestConfiguration new
		newSpaceInitialAddress: 16r3D000000000;
		oldSpaceInitialAddress: 16r40000000000;
		permSpaceInitialAddress: 16r48000000000;
		yourself.

	"Move the initial image to saveConfig, create cross-space references, and save."
	self saveImage.
	self loadImageWithMemoryMapConfiguration: saveConfig.
	interpreter initStackPages.
	self assert: memory getMemoryMap oldSpaceStart equals: 16r40000000000.

	oldObj := self newOldSpaceObjectWithSlots: 1.
	oldObjHash := memory hashBitsOf: oldObj.
	permObj := self newPermanentObjectWithSlots: 1.
	permObjHash := memory hashBitsOf: permObj.
	memory storePointer: 0 ofObject: oldObj withValue: permObj.
	memory storePointer: 0 ofObject: permObj withValue: oldObj.
	memory splObj: 4 put: oldObj.

	self saveImage.
	self loadImageWithMemoryMapConfiguration: loadConfig.

	self assert: memory getMemoryMap oldSpaceStart equals: 16r40000000000.
	self assert: memory getMemoryMap permSpaceStart equals: 16r48000000000.

	loadedOldObj := memory splObj: 4.
	loadedPermObj := memory fetchPointer: 0 ofObject: loadedOldObj.
	self assert: (memory hashBitsOf: loadedOldObj) equals: oldObjHash.
	self assert: (memory hashBitsOf: loadedPermObj) equals: permObjHash.
	self assert: (memory getMemoryMap isOldObject: loadedOldObj).
	self assert: (memory getMemoryMap isPermanentObject: loadedPermObj).
	self assert: (memory fetchPointer: 0 ofObject: loadedPermObj) equals: loadedOldObj.

	interpreter initStackPages.
	memory fullGC.

	loadedOldObj := memory splObj: 4.
	loadedPermObj := memory fetchPointer: 0 ofObject: loadedOldObj.
	self assert: (memory hashBitsOf: loadedOldObj) equals: oldObjHash.
	self assert: (memory hashBitsOf: loadedPermObj) equals: permObjHash.
	self assert: (memory fetchPointer: 0 ofObject: loadedPermObj) equals: loadedOldObj
]

{ #category : 'tests' }
VMImageReadingTest >> testSavedImageSavesObjectFromOldSpace [
	
	self saveImage.	
	self loadImage.
		
	self assert: originalNilObjectIdentityHash equals: (memory hashBitsOf: memory nilObject).
]

{ #category : 'tests' }
VMImageReadingTest >> testSavedImageSavesObjectFromPermanentSpace [

	"Only valid in the new format"
	useComposedImageFormat ifFalse: [ ^ self skip ].
	
	permanentObject := self newPermanentByteObjectOfSize: 14.
	originalPermanentObjectIdentityHash := memory hashBitsOf: permanentObject.	
	
	self saveImage.	
	self loadImage.
		
	self assert: originalPermanentObjectIdentityHash equals: (memory hashBitsOf: permanentObject).

]

{ #category : 'tests' }
VMImageReadingTest >> testSavedImageWithPermToOldRememberedSetLoadsUnderSmallerMemoryMapConfiguration [

	"Permanent-space objects pointing into old space are recorded in
	 fromPermToOldSpaceRememberedSet (a wordIndexableFormat object preserved
	 across snapshots). When permSpace or oldSpace relocates on load,
	 those remembered-set entries must also be swizzled before fullGC."

	| permObj permObjHash oldObj oldObjHash loadedPermObj loadedOldObj remSet |
	(useComposedImageFormat and: [ self wordSize = 8 ]) ifFalse: [
		^ self skip ].

	permObj := self newPermanentObjectWithSlots: 1.
	permObjHash := memory hashBitsOf: permObj.
	oldObj := self newOldSpaceObjectWithSlots: 0.
	oldObjHash := memory hashBitsOf: oldObj.
	memory storePointer: 0 ofObject: permObj withValue: oldObj.
	memory splObj: 4 put: permObj.

	self saveImage.
	self loadImageWithMemoryMapConfiguration:
		VMMemoryMapConfigurationFor32Bits new.

	loadedPermObj := memory splObj: 4.
	loadedOldObj := memory fetchPointer: 0 ofObject: loadedPermObj.
	remSet := memory getFromPermToOldSpaceRememberedSet.

	self assert: (memory hashBitsOf: loadedPermObj) equals: permObjHash.
	self assert: (memory hashBitsOf: loadedOldObj) equals: oldObjHash.
	self assert: remSet rememberedSetSize equals: 1.
	self assert: (remSet objectAt: 0) equals: loadedPermObj.
	self assert: (remSet isInRememberedSet: loadedPermObj).

	"Full GC relies on the swizzled remembered set to trace and keep oldObj alive."
	interpreter initStackPages.
	memory fullGC.

	loadedOldObj := memory fetchPointer: 0 ofObject: loadedPermObj.
	self assert: (memory hashBitsOf: loadedOldObj) equals: oldObjHash.
	self assert: remSet rememberedSetSize equals: 1.

	memory storePointer: 0 ofObject: loadedPermObj withValue: memory nilObject.
	memory fullGC.

	self assert: remSet rememberedSetSize equals: 0.
	self deny: (remSet isInRememberedSet: loadedPermObj)
]

{ #category : 'tests' }
VMImageReadingTest >> testSavedImageWithPermanentSpaceLoadsUnderSmallerMemoryMapConfiguration [

	"When a composed image carrying permanent-space objects is saved under the
	 64-bit memory map (oldSpace at 2^40, permSpace at 2^41) and loaded under
	 a smaller memory map (oldSpace at 16r40000000, permSpace at 16r80000000),
	 both spaces and cross-space pointers must be relocated and swizzled."

	| oldObj oldObjHash loadedOldObj loadedPermObj |
	(useComposedImageFormat and: [ self wordSize = 8 ]) ifFalse: [
		^ self skip ].

	permanentObject := self newPermanentByteObjectOfSize: 14.
	originalPermanentObjectIdentityHash := memory hashBitsOf:
		                                       permanentObject.
	oldObj := self newOldSpaceObjectWithSlots: 1.
	oldObjHash := memory hashBitsOf: oldObj.
	memory storePointer: 0 ofObject: oldObj withValue: permanentObject.
	memory splObj: 4 put: oldObj.

	self saveImage.
	self loadImageWithMemoryMapConfiguration:
		VMMemoryMapConfigurationFor32Bits new.

	loadedOldObj := memory splObj: 4.
	loadedPermObj := memory fetchPointer: 0 ofObject: loadedOldObj.
	self assert: (memory hashBitsOf: loadedOldObj) equals: oldObjHash.
	self
		assert: (memory hashBitsOf: loadedPermObj)
		equals: originalPermanentObjectIdentityHash.
	self assert: (memory getMemoryMap isOldObject: loadedOldObj).
	self assert: (memory getMemoryMap isPermanentObject: loadedPermObj).
	self deny: (memory getMemoryMap isPermanentObject: loadedOldObj).
	self deny: (memory getMemoryMap isOldObject: loadedPermObj)
]

{ #category : 'tests' }
VMImageReadingTest >> testSavedMultiSegmentImageWithPermanentSpaceLoadsUnderSmallerMemoryMapConfiguration [

	"Multi-segment oldSpace combined with permanent space (and bidirectional
	 cross-space references) must coalesce oldSpace segments, relocate permSpace
	 independently of segment order, and swizzle all oops including remembered sets."

	| firstNewSegmentSize oldObj oldObjHash permObj permObjHash loadedOldObj loadedPermObj |
	(useComposedImageFormat and: [ self wordSize = 8 ]) ifFalse: [
		^ self skip ].

	firstNewSegmentSize := memory
		                       growOldSpaceByAtLeast: 12 * 1024
		                       callingOperation: 'testSavedMultiSegmentImageWithPermanentSpaceLoadsUnderSmallerMemoryMapConfiguration'.
	memory
		growOldSpaceByAtLeast: 12 * 1024
		callingOperation: 'testSavedMultiSegmentImageWithPermanentSpaceLoadsUnderSmallerMemoryMapConfiguration'.

	oldObj := self newOldSpaceObjectWithSlots:
		          firstNewSegmentSize / 2 // memory wordSize.
	self assert: oldObj > (memory segmentManager segments at: 2) segStart.
	oldObjHash := memory hashBitsOf: oldObj.

	permObj := self newPermanentObjectWithSlots: 1.
	permObjHash := memory hashBitsOf: permObj.

	memory storePointer: 0 ofObject: oldObj withValue: permObj.
	memory storePointer: 0 ofObject: permObj withValue: oldObj.
	memory splObj: 4 put: oldObj.

	self saveImage.
	self loadImageWithMemoryMapConfiguration:
		VMMemoryMapConfigurationFor32Bits new.

	self assert: memory segmentManager numSegments equals: 1.
	loadedOldObj := memory splObj: 4.
	loadedPermObj := memory fetchPointer: 0 ofObject: loadedOldObj.
	self assert: (memory hashBitsOf: loadedOldObj) equals: oldObjHash.
	self assert: (memory hashBitsOf: loadedPermObj) equals: permObjHash.
	self
		assert: (memory fetchPointer: 0 ofObject: loadedPermObj)
		equals: loadedOldObj.
	self assert: (memory getMemoryMap isOldObject: loadedOldObj).
	self assert: (memory getMemoryMap isPermanentObject: loadedPermObj).

	interpreter initStackPages.
	memory fullGC.

	loadedOldObj := memory splObj: 4.
	self
		assert: (memory fetchPointer: 0 ofObject: loadedPermObj)
		equals: loadedOldObj
]

{ #category : 'tests' }
VMImageReadingTest >> testSavingImageWithThreeSegmentsIsCorrectlySqueezed [

	| firstNewSegmentSize secondNewSegmentSize obj newObj originalObjHash |
	firstNewSegmentSize := memory
		                       growOldSpaceByAtLeast: 12 * 1024
		                       callingOperation: 'testSavingImageWithThreeSegmentsIsCorrectlySqueezed'.
	secondNewSegmentSize := memory
		                        growOldSpaceByAtLeast: 12 * 1024
		                        callingOperation: 'testSavingImageWithThreeSegmentsIsCorrectlySqueezed'.

	self assert: memory segmentManager numSegments equals: 3.

	self
		assert: (memory segmentManager segments at: 1) segSize
		equals: firstNewSegmentSize.
	self
		assert: (memory segmentManager segments at: 2) segSize
		equals: secondNewSegmentSize.

	obj := self newOldSpaceObjectWithSlots:
		       firstNewSegmentSize / 2 // memory wordSize.
	memory splObj: 4 put: obj. "Store object in SpecialObjects Array to keep it"
	originalObjHash := memory hashBitsOf: obj.


	"Ensure the object is created in the last segment"
	self assert: obj > (memory segmentManager segments at: 2) segStart.
	self assert: obj < (memory segmentManager segments at: 2) segLimit.

	self saveImage.

	self loadImage.

	self assert: memory segmentManager numSegments equals: 1.

	newObj := memory splObj: 4.

	self assert: originalObjHash equals: (memory hashBitsOf: newObj)
]

{ #category : 'tests' }
VMImageReadingTest >> testSavingPermanentSpaceObjectsInSpurFormatFails [

	imageWriterClass = SpurImageWriter ifFalse: [ ^ self skip ].
	
	permanentObject := self newPermanentByteObjectOfSize: 14.
	originalPermanentObjectIdentityHash := memory hashBitsOf: permanentObject.	
	
	self should: [ self saveImage ] raise: PrimitiveFailed	

]
