"
I stand in front of a processor and remember the ranges of the instruction cache that are flushed through me.
"
Class {
	#name : 'VMICacheFlushRecorder',
	#superclass : 'Object',
	#instVars : [
		'processor',
		'ranges'
	],
	#category : 'VMMakerTests-JitTests',
	#package : 'VMMakerTests',
	#tag : 'JitTests'
}

{ #category : 'instance creation' }
VMICacheFlushRecorder class >> on: aProcessor [

	^ self new processor: aProcessor
]

{ #category : 'reflective operations' }
VMICacheFlushRecorder >> doesNotUnderstand: aMessage [

	^ aMessage sendTo: processor
]

{ #category : 'caching' }
VMICacheFlushRecorder >> flushICacheFrom: startAddress to: endAddress [

	ranges add: startAddress -> endAddress.
	processor flushICacheFrom: startAddress to: endAddress
]

{ #category : 'initialization' }
VMICacheFlushRecorder >> initialize [

	super initialize.
	ranges := OrderedCollection new
]

{ #category : 'accessing' }
VMICacheFlushRecorder >> processor: aProcessor [

	processor := aProcessor
]

{ #category : 'accessing' }
VMICacheFlushRecorder >> ranges [

	^ ranges
]
