"
I test the primitives of FloatArrayPlugin that add all the elements of an array, in a simulated memory.
I compare them with a plain loop, for lengths with and without elements after the last block of eight.
The simulator computes with doubles only, so I cannot detect a wrong C type in the generated code.
"
Class {
	#name : 'VMFloatArrayPluginTest',
	#superclass : 'VMBasicPrimitiveTest',
	#instVars : [
		'plugin'
	],
	#category : 'VMMakerTests-InterpreterTests',
	#package : 'VMMakerTests',
	#tag : 'InterpreterTests'
}

{ #category : 'helpers' }
VMFloatArrayPluginTest >> callPrimitive: selector withArrays: arrays [
	"Call the primitive with one simulated Float32Array for each collection. Answer the float that it returns."

	interpreter argumentCount: arrays size - 1.
	arrays do: [ :array | interpreter push: (self newFloat32ArrayFrom: array) ].
	plugin perform: selector.
	self deny: interpreter failed.
	^ memory floatValueOf: interpreter popStack
]

{ #category : 'helpers' }
VMFloatArrayPluginTest >> dotProductOf: receiver with: argument [

	^ self callPrimitive: #primitiveDotProduct withArrays: {
			  receiver.
			  argument }
]

{ #category : 'helpers' }
VMFloatArrayPluginTest >> lengths [
	"All the numbers of elements left after zero to four blocks of eight, then bigger arrays."

	^ (0 to: 40) asArray , #( 100 768 1001 )
]

{ #category : 'helpers' }
VMFloatArrayPluginTest >> newFloat32ArrayFrom: aCollection [

	| array numberOfSlots padding |
	numberOfSlots := (aCollection size * 4 roundUpTo: self wordSize) / self wordSize.
	padding := numberOfSlots * self wordSize / 4 - aCollection size.
	array := self newObjectWithSlots: numberOfSlots format: memory firstLongFormat + padding classIndex: memory arrayClassIndexPun.
	aCollection doWithIndex: [ :element :index | memory storeFloat32: index - 1 ofObject: array withValue: element ].
	^ array
]

{ #category : 'running' }
VMFloatArrayPluginTest >> setUp [

	super setUp.
	"The primitives return a float, whose class must be in the class table when it is boxed."
	self installFloatClass.
	plugin := FloatArrayPlugin new.
	plugin setInterpreter: memory
]

{ #category : 'helpers' }
VMFloatArrayPluginTest >> sumOf: receiver [

	^ self callPrimitive: #primitiveSum withArrays: { receiver }
]

{ #category : 'tests - primitiveDotProduct' }
VMFloatArrayPluginTest >> testPrimitiveDotProductAddsEachElementOnce [
	"The products are small integers, so the order of the additions does not change the result."

	self lengths do: [ :length |
			| receiver argument expected |
			receiver := (1 to: length) collect: [ :index | index asFloat ].
			argument := (1 to: length) collect: [ :index | (index \\ 7 - 3) asFloat ].
			expected := 0.0.
			receiver with: argument do: [ :left :right | expected := expected + (left * right) ].
			self assert: (self dotProductOf: receiver with: argument) equals: expected ]
]

{ #category : 'tests - primitiveDotProduct' }
VMFloatArrayPluginTest >> testPrimitiveDotProductFailsWhenSizesDiffer [

	interpreter argumentCount: 1.
	interpreter push: (self newFloat32ArrayFrom: #( 1.0 2.0 )).
	interpreter push: (self newFloat32ArrayFrom: #( 1.0 2.0 3.0 )).
	plugin primitiveDotProduct.
	self assert: interpreter failed
]

{ #category : 'tests - primitiveDotProduct' }
VMFloatArrayPluginTest >> testPrimitiveDotProductOfNegativeZerosIsPositiveZero [

	#( 0 1 8 9 ) do: [ :length |
			| result |
			result := self dotProductOf: (Array new: length withAll: -0.0) with: (Array new: length withAll: 1.0).
			self assert: result equals: 0.0.
			self assert: result signBit equals: 0 ]
]

{ #category : 'tests - primitiveDotProduct' }
VMFloatArrayPluginTest >> testPrimitiveDotProductPropagatesInfinityAndNaN [

	0 to: 10 do: [ :position |
			| receiver argument |
			receiver := Array new: 11 withAll: 1.0.
			argument := Array new: 11 withAll: 2.0.
			receiver at: position + 1 put: Float infinity.
			self assert: (self dotProductOf: receiver with: argument) equals: Float infinity.
			receiver at: position + 1 put: Float negativeInfinity.
			self assert: (self dotProductOf: receiver with: argument) equals: Float negativeInfinity.
			argument at: position + 1 put: 0.0.
			self assert: (self dotProductOf: receiver with: argument) isNaN.
			receiver at: position + 1 put: Float nan.
			self assert: (self dotProductOf: receiver with: argument) isNaN ]
]

{ #category : 'tests - primitiveSum' }
VMFloatArrayPluginTest >> testPrimitiveSumAddsEachElementOnce [
	"The elements are small integers, so the order of the additions does not change the result."

	self lengths do: [ :length |
			| receiver |
			receiver := (1 to: length) collect: [ :index | (index * index) asFloat ].
			self assert: (self sumOf: receiver) equals: (receiver inject: 0.0 into: [ :sum :element | sum + element ]) ]
]

{ #category : 'tests - primitiveSum' }
VMFloatArrayPluginTest >> testPrimitiveSumOfNegativeZerosIsPositiveZero [

	#( 0 1 8 9 ) do: [ :length |
			| result |
			result := self sumOf: (Array new: length withAll: -0.0).
			self assert: result equals: 0.0.
			self assert: result signBit equals: 0 ]
]

{ #category : 'tests - primitiveSum' }
VMFloatArrayPluginTest >> testPrimitiveSumPropagatesInfinityAndNaN [

	0 to: 10 do: [ :position |
			| receiver |
			receiver := Array new: 11 withAll: 1.0.
			receiver at: position + 1 put: Float infinity.
			self assert: (self sumOf: receiver) equals: Float infinity.
			receiver at: position + 1 put: Float nan.
			self assert: (self sumOf: receiver) isNaN.
			receiver at: position + 1 put: Float infinity.
			receiver at: position + 5 \\ 11 + 1 put: Float negativeInfinity.
			self assert: (self sumOf: receiver) isNaN ]
]
