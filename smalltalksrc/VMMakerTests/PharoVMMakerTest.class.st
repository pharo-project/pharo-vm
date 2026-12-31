Class {
	#name : 'PharoVMMakerTest',
	#superclass : 'TestCase',
	#category : 'VMMakerTests',
	#package : 'VMMakerTests'
}

{ #category : 'tests' }
PharoVMMakerTest >> testConfirmationRequestsAreAnsweredWhileGenerating [

	| answer |
	answer := PharoVMMaker new answeringConfirmationsDo: [
		          ConfirmationRequest signal: 'Do you still want to regenerate it?' ].

	self assert: answer
]
