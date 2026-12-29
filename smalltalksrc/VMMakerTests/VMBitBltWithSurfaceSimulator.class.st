"
I am a BitBlt simulator for the tests, in which every form with a surface handle has a surface.
The size and the depth of the surface are the ones of its form.

In the virtual machine, asking for the format of a surface can call back the image, and a garbage collection can run there.
My block `onSurfaceQuery` takes the place of this callback.

```
bitBlt := VMBitBltWithSurfaceSimulator new.
bitBlt setInterpreter: memory.
bitBlt initialiseModule.
bitBlt onSurfaceQuery: [ memory scavengingGC ].
```
"
Class {
	#name : 'VMBitBltWithSurfaceSimulator',
	#superclass : 'BitBltSimulator',
	#instVars : [
		'onSurfaceQuery'
	],
	#category : 'VMMakerTests-InterpreterTests',
	#package : 'VMMakerTests',
	#tag : 'InterpreterTests'
}

{ #category : 'accessing' }
VMBitBltWithSurfaceSimulator class >> isInitialised [
	"The superclass sets its own variable only."

	^ isInitialised ifNil: [ false ]
]

{ #category : 'initialization' }
VMBitBltWithSurfaceSimulator >> initialize [

	super initialize.
	onSurfaceQuery := [ ]
]

{ #category : 'accessing' }
VMBitBltWithSurfaceSimulator >> onSurfaceQuery: aBlock [

	onSurfaceQuery := aBlock
]

{ #category : 'surface support' }
VMBitBltWithSurfaceSimulator >> querySurfaceFn: handle _: widthPtr _: heightPtr _: depthPtr _: endianPtr [

	onSurfaceQuery value.
	^ true
]
