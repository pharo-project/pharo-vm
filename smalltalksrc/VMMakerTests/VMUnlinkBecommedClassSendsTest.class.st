"
I test Cogit>>unlinkSendsLinkedForInvalidClasses, the walk of the method zone after a class became another one.

A send linked to the class that was replaced must be unlinked: its instances now belong to the new class and keep the same class index, so the send would go on running the method of the old class.
"
Class {
	#name : 'VMUnlinkBecommedClassSendsTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#pools : [
		'CogMethodConstants'
	],
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> assertBecomeUnlinksTheSendLinkedToAClassAtIndex: aClassIndex [

	| class sendSite |
	class := self newClassAtIndex: aClassIndex.
	sendSite := self linkedSendTo: class.

	self becomeClass: class.

	self assert: (self targetOfSend: sendSite) equals: sendTrampolineAddress
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> becomeClass: aClass [

	self becomeClasses: { aClass }
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> becomeClasses: classes [
	"Replace the classes as a class redefinition does: each new class takes the hash of the old one"

	| newClasses |
	newClasses := classes collect: [ :each | self newClassInOldSpaceWithSlots: 0 instSpec: memory nonIndexablePointerFormat ].
	self
		assert: (memory
				 become: (memory newArrayWith: classes)
				 with: (memory newArrayWith: newClasses)
				 twoWay: false
				 copyHash: true)
		equals: PrimNoErr
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> largeClassIndex [
	"A class index as large as the number of pages of the class table, as most classes of an image have.
	It is the first index of a page."

	^ memory classTableRootSlots
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> linkedSendTo: aClass [
	"Answer the return address of a send that is linked to a method for the instances of aClass"

	| sendingMethod targetMethod sendSite |
	sendingMethod := self jitMethod: (self findMethod: #methodWithSend).
	targetMethod := self
		jitMethod: (self findMethod: #methodReturningNil)
		selector: (memory fetchPointer: 1 ofObject: sendingMethod methodObject).
	cogit sendSitesIn: sendingMethod do: [ :annotation :pc | sendSite := pc ].
	cogit
		linkSendAt: sendSite
		in: sendingMethod
		to: targetMethod
		offset: cogit entryOffset
		receiver: (self newObjectWithSlots: 0 classIndex: (memory rawHashBitsOf: aClass)).
	self assert: (self targetOfSend: sendSite) equals: targetMethod asInteger + cogit entryOffset.
	^ sendSite
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> newClassAtIndex: aClassIndex [

	| newClass |
	newClass := self newClassInOldSpaceWithSlots: 0 instSpec: memory nonIndexablePointerFormat.
	memory classTableIndex: aClassIndex.
	self assert: (memory ensureBehaviorHash: newClass) equals: aClassIndex.
	^ newClass
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> newPICWithACaseFor: aClass [

	| selector |
	selector := self newOldSpaceObjectWithSlots: 0.
	^ cogit
		  cogPICSelector: selector
		  numArgs: 0
		  Case0Method: (self jitMethod: (self findMethod: #methodReturningNil) selector: selector)
		  Case1Method: (self createMethodOopFromHostMethod: (self findMethod: #methodReturningNil))
		  tag: (memory rawHashBitsOf: aClass)
		  isMNUCase: false
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> runMethodWithSendAt: aSendSite receiver: aReceiver until: anAddress [

	self prepareStackForSendReceiver: aReceiver.
	self runFrom: (cogit methodZone methodFor: aSendSite) address + cogit noCheckEntryOffset until: anAddress.
	self assert: machineSimulator instructionPointerRegisterValue equals: anAddress
]

{ #category : 'running' }
VMUnlinkBecommedClassSendsTest >> setUp [

	super setUp.
	"To unlink a send, the 64-bit Cogit looks for its selector there first"
	self initializeSpecialSelectors.
	self useClassTablePagesBeforeLargeClassIndex
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> targetOfSend: aSendSite [

	^ cogit backend callTargetFromReturnAddress: aSendSite
]

{ #category : 'tests' }
VMUnlinkBecommedClassSendsTest >> testBecomeFreesThePICWithACaseForTheClassWithALargeIndex [

	| class pic |
	class := self newClassAtIndex: self largeClassIndex.
	pic := self newPICWithACaseFor: class.
	self assert: pic cmType equals: CMPolymorphicIC.

	self becomeClass: class.

	self assert: pic cmType equals: CMFree
]

{ #category : 'tests' }
VMUnlinkBecommedClassSendsTest >> testBecomeKeepsTheSendLinkedToAnotherClass [

	| class otherClass sendSite target |
	class := self newClassAtIndex: self largeClassIndex.
	otherClass := self newClassAtIndex: self largeClassIndex + 1.
	sendSite := self linkedSendTo: otherClass.
	target := self targetOfSend: sendSite.

	self becomeClass: class.

	self assert: (self targetOfSend: sendSite) equals: target
]

{ #category : 'tests' }
VMUnlinkBecommedClassSendsTest >> testBecomeThatAlsoFreesAPICFlushesTheUnlinkedSend [
	"The processor keeps the call it has run until the instruction cache is flushed.
	No send is linked to the PIC, so only the send to the first class is unlinked."

	| class otherClass receiver sendSite pic |
	class := self newClassAtIndex: self largeClassIndex.
	otherClass := self newClassAtIndex: self largeClassIndex + 1.
	receiver := self newObjectWithSlots: 0 classIndex: self largeClassIndex.
	sendSite := self linkedSendTo: class.
	pic := self newPICWithACaseFor: otherClass.
	self runMethodWithSendAt: sendSite receiver: receiver until: (self targetOfSend: sendSite).

	self becomeClasses: {
			class.
			otherClass }.

	self assert: pic cmType equals: CMFree.
	self runMethodWithSendAt: sendSite receiver: receiver until: sendTrampolineAddress
]

{ #category : 'tests' }
VMUnlinkBecommedClassSendsTest >> testBecomeUnlinksTheSendLinkedToTheClass [

	self assertBecomeUnlinksTheSendLinkedToAClassAtIndex: memory classTablePageSize + 1
]

{ #category : 'tests' }
VMUnlinkBecommedClassSendsTest >> testBecomeUnlinksTheSendLinkedToTheClassWithALargeIndex [

	self assertBecomeUnlinksTheSendLinkedToAClassAtIndex: self largeClassIndex
]

{ #category : 'helpers' }
VMUnlinkBecommedClassSendsTest >> useClassTablePagesBeforeLargeClassIndex [
	"The memory expects that no page of the class table is empty before the last one in use"

	memory classTablePageSize to: self largeClassIndex - 1 by: memory classTablePageSize do: [ :firstIndexOfPage |
	self newClassAtIndex: firstIndexOfPage ]
]
