"
I test what is left of a class in machine code when the collector removes it from the class table.

A class that is created later can get the same index. A send is linked by the index of the receiver's class, so it must be unlinked, also when the method it leads to is alive because the class inherited it.
"
Class {
	#name : 'VMUnlinkExpungedClassSendsTest',
	#superclass : 'VMPrimitiveCallAbstractTest',
	#pools : [
		'CogMethodConstants'
	],
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'helpers' }
VMUnlinkExpungedClassSendsTest >> linkedSendTo: aClass [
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
VMUnlinkExpungedClassSendsTest >> newClassInTable [

	| newClass |
	newClass := self newClassInOldSpaceWithSlots: 0 instSpec: memory nonIndexablePointerFormat.
	memory ensureBehaviorHash: newClass.
	^ newClass
]

{ #category : 'helpers' }
VMUnlinkExpungedClassSendsTest >> newPICWithACaseFor: aClass [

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

{ #category : 'running' }
VMUnlinkExpungedClassSendsTest >> setUp [

	super setUp.
	"To unlink a send, the 64-bit Cogit looks for its selector there first"
	self initializeSpecialSelectors
]

{ #category : 'helpers' }
VMUnlinkExpungedClassSendsTest >> targetOfSend: aSendSite [

	^ cogit backend callTargetFromReturnAddress: aSendSite
]

{ #category : 'tests' }
VMUnlinkExpungedClassSendsTest >> testExpungingFreesThePICWithACaseForTheClass [

	| pic |
	pic := self newPICWithACaseFor: self newClassInTable.
	self assert: pic cmType equals: CMPolymorphicIC.

	memory expungeDuplicateAndUnmarkedClasses: true.

	self assert: pic cmType equals: CMFree
]

{ #category : 'tests' }
VMUnlinkExpungedClassSendsTest >> testExpungingKeepsWhatIsLinkedForAMarkedClass [
	"Another class is removed, so the machine code is visited."

	| class sendSite target pic |
	class := self newClassInTable.
	self newClassInTable.
	memory setIsMarkedOf: class to: true.
	sendSite := self linkedSendTo: class.
	target := self targetOfSend: sendSite.
	pic := self newPICWithACaseFor: class.

	memory expungeDuplicateAndUnmarkedClasses: true.

	self assert: (self targetOfSend: sendSite) equals: target.
	self assert: pic cmType equals: CMPolymorphicIC
]

{ #category : 'tests' }
VMUnlinkExpungedClassSendsTest >> testExpungingUnlinksTheSendLinkedForTheClass [

	| class index sendSite |
	class := self newClassInTable.
	index := memory rawHashBitsOf: class.
	sendSite := self linkedSendTo: class.

	memory expungeDuplicateAndUnmarkedClasses: true.

	self assert: (self targetOfSend: sendSite) equals: sendTrampolineAddress.
	"This is why: the next class gets the index."
	self assert: (memory rawHashBitsOf: self newClassInTable) equals: index
]
