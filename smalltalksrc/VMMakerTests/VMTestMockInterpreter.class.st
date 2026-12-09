Class {
	#name : 'VMTestMockInterpreter',
	#superclass : 'StackInterpreterSimulatorLSB',
	#instVars : [
		'interpreteBlock',
		'allocatedElements',
		'platformSemaphoreSignalBlock',
		'platformSemaphoreWaitBlock',
		'waitForPendingGILHandoffProgressBlock',
		'currentThreadActiveGILContextBlock'
	],
	#category : 'VMMakerTests',
	#package : 'VMMakerTests'
}

{ #category : 'memory testing' }
VMTestMockInterpreter >> allocateParameters: anInteger using: allocationBlock [
	
	| allocated |
	allocated := super allocateParameters: anInteger using: allocationBlock.
	allocated ifNil: [ ^ nil ].
	
	allocatedElements add: allocated.
	^ allocated
]

{ #category : 'memory testing' }
VMTestMockInterpreter >> allocatedElements [
	
	^ allocatedElements 
]

{ #category : 'initialization' }
VMTestMockInterpreter >> basicInitialize [

	super basicInitialize.
	allocatedElements := Set new
]

{ #category : 'accessing' }
VMTestMockInterpreter >> enterSmalltalkExecutiveImplementation [ 

	interpreteBlock value
]

{ #category : 'initialization' }
VMTestMockInterpreter >> free: aPointer [

	allocatedElements remove: aPointer.
	^ super free: aPointer
]

{ #category : 'accessing' }
VMTestMockInterpreter >> interpreteBlock [
	^ interpreteBlock
]

{ #category : 'accessing' }
VMTestMockInterpreter >> interpreteBlock: anObject [
	interpreteBlock := anObject
]

{ #category : 'initialization' }
VMTestMockInterpreter >> malloc: aSize [

	^ allocatedElements add: (super malloc: aSize)
]

{ #category : 'accessing' }
VMTestMockInterpreter >> platformSemaphoreSignalBlock: aBlock [

	platformSemaphoreSignalBlock := aBlock
]

{ #category : 'accessing' }
VMTestMockInterpreter >> platformSemaphoreWaitBlock: aBlock [

	platformSemaphoreWaitBlock := aBlock
]

{ #category : 'process primitive support' }
VMTestMockInterpreter >> signalPlatformSemaphore: semaphore [

	platformSemaphoreSignalBlock ifNotNil: [
		^ platformSemaphoreSignalBlock value: semaphore ].
	^ super signalPlatformSemaphore: semaphore
]

{ #category : 'process primitive support' }
VMTestMockInterpreter >> waitOnPlatformSemaphore: semaphore [

	platformSemaphoreWaitBlock ifNotNil: [
		^ platformSemaphoreWaitBlock value: semaphore ].
	^ super waitOnPlatformSemaphore: semaphore
]

{ #category : 'accessing' }
VMTestMockInterpreter >> waitForPendingGILHandoffProgressBlock: aBlock [

	waitForPendingGILHandoffProgressBlock := aBlock
]

{ #category : 'process primitive support' }
VMTestMockInterpreter >> waitForPendingGILHandoffProgress [

	waitForPendingGILHandoffProgressBlock
		ifNotNil: [ ^ waitForPendingGILHandoffProgressBlock value ].
	^ super waitForPendingGILHandoffProgress
]

{ #category : 'accessing' }
VMTestMockInterpreter >> currentThreadActiveGILContextBlock: aBlock [

	currentThreadActiveGILContextBlock := aBlock
]

{ #category : 'ffi - helpers' }
VMTestMockInterpreter >> currentThreadActiveGILContext [

	currentThreadActiveGILContextBlock ifNotNil: [
		^ currentThreadActiveGILContextBlock value ].
	^ super currentThreadActiveGILContext
]
