"
A StackInterpreterSimulator for VMByteCodesTest whose #fetchByte answers the byte set by #nextByte: until another is set. With no byte set, it falls back to reading simulated memory.
"
Class {
	#name : 'VMByteCodesTestInterpreter',
	#superclass : 'StackInterpreterSimulatorLSB',
	#instVars : [
		'nextByte'
	],
	#category : 'VMMakerTests-InterpreterTests',
	#package : 'VMMakerTests',
	#tag : 'InterpreterTests'
}

{ #category : 'initialization' }
VMByteCodesTestInterpreter >> basicInitialize [

	super basicInitialize.
	nextByte := nil
]

{ #category : 'interpreter shell' }
VMByteCodesTestInterpreter >> fetchByte [

	^ nextByte ifNil: [ super fetchByte ]
]

{ #category : 'accessing' }
VMByteCodesTestInterpreter >> nextByte: anInteger [

	nextByte := anInteger
]
