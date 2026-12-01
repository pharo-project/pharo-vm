Class {
	#name : 'LibFFITestWorker',
	#superclass : 'Object',
	#instVars : [
		'tasks',
		'dispatchBehavior'
	],
	#category : 'VMMaker-FFI',
	#package : 'VMMaker',
	#tag : 'FFI'
}

{ #category : 'accessing' }
LibFFITestWorker >> asInteger [
	^ 16rFFFF1FFF
]

{ #category : 'clearing' }
LibFFITestWorker >> clear [
	
	tasks removeAll.
	dispatchBehavior := nil
]

{ #category : 'as yet unclassified' }
LibFFITestWorker >> dispatchCallout: aLibFFITestWorkerTask [ 

	tasks add: aLibFFITestWorkerTask.
	dispatchBehavior ifNotNil: [ dispatchBehavior value: aLibFFITestWorkerTask ]
]

{ #category : 'accessing' }
LibFFITestWorker >> dispatchBehavior [
	^ dispatchBehavior
]

{ #category : 'accessing' }
LibFFITestWorker >> dispatchBehavior: aBlockClosure [
	dispatchBehavior := aBlockClosure
]

{ #category : 'as yet unclassified' }
LibFFITestWorker >> initialize [ 

	super initialize.
	tasks := OrderedCollection new
]

{ #category : 'accessing' }
LibFFITestWorker >> tasks [
	^ tasks
]
