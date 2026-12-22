Class {
	#name : 'VMFakeStdinStreamTest',
	#superclass : 'TestCase',
	#category : 'VMMakerTests',
	#package : 'VMMakerTests'
}

{ #category : 'tests' }
VMFakeStdinStreamTest >> testStreamReturnsSelf [

	| fakeStdin |
	fakeStdin := FakeStdinStream new.

	self assert: fakeStdin stream identicalTo: fakeStdin.
	self assert: fakeStdin isFakeStdinStream.
	self deny: fakeStdin atEnd.
	fakeStdin close.
	self assert: fakeStdin atEnd
]
