Class {
	#name : 'VMMemoryMapTestConfiguration',
	#superclass : 'VMMemoryMapConfigurationFor64Bits',
	#instVars : [
		'newSpaceInitialAddress',
		'oldSpaceInitialAddress',
		'permSpaceInitialAddress'
	],
	#category : 'VMMakerTests-ImageFormat',
	#package : 'VMMakerTests',
	#tag : 'ImageFormat'
}

{ #category : 'initial addresses' }
VMMemoryMapTestConfiguration >> newSpaceInitialAddress [

	^ newSpaceInitialAddress ifNil: [ super newSpaceInitialAddress ]
]

{ #category : 'accessing' }
VMMemoryMapTestConfiguration >> newSpaceInitialAddress: anAddress [

	newSpaceInitialAddress := anAddress
]

{ #category : 'initial addresses' }
VMMemoryMapTestConfiguration >> oldSpaceInitialAddress [

	^ oldSpaceInitialAddress ifNil: [ super oldSpaceInitialAddress ]
]

{ #category : 'accessing' }
VMMemoryMapTestConfiguration >> oldSpaceInitialAddress: anAddress [

	oldSpaceInitialAddress := anAddress
]

{ #category : 'initial addresses' }
VMMemoryMapTestConfiguration >> permSpaceInitialAddress [

	^ permSpaceInitialAddress ifNil: [ super permSpaceInitialAddress ]
]

{ #category : 'accessing' }
VMMemoryMapTestConfiguration >> permSpaceInitialAddress: anAddress [

	permSpaceInitialAddress := anAddress
]
