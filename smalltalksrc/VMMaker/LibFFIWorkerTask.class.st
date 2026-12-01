Class {
	#name : 'LibFFIWorkerTask',
	#superclass : 'VMStructType',
	#instVars : [
		'type',
		'address',
		'anExternalFunction',
		'cif',
		'callParametersAddress',
		'ownedParameterHoldersAddress',
		'returnHolderAddress',
		'semaphoreIndex',
		'queueHandle',
		'callbackSemaphore',
		'gilContext',
		'gilWorker'
	],
	#category : 'VMMaker-FFI',
	#package : 'VMMaker',
	#tag : 'FFI'
}

{ #category : 'translation' }
LibFFIWorkerTask class >> filteredInstVarNames [
	"Eliminate the obvious simulation-only inst vars"
	^ self allInstVarNames copyWithoutAll: #(address)
]

{ #category : 'translation' }
LibFFIWorkerTask class >> instVarNamesAndTypesForTranslationDo: aBinaryBlock [ 

	self filteredInstVarNames do:
		[:ivn|
		aBinaryBlock
			value: ivn
			value: (ivn caseOf: {
						['type']		-> [#int].
						['anExternalFunction']		-> [#'void *'].
						['cif']		-> [#'ffi_cif *'].
						['callParametersAddress']		-> [#'void *'].
						['ownedParameterHoldersAddress']		-> [#'void *'].
						['returnHolderAddress']		-> [#'void *'].
						['semaphoreIndex']		-> [#'int'].
						['queueHandle']		-> [#'void *'].
						['callbackSemaphore']		-> [#'void *'].
						['gilContext']		-> [#'void *'].
						['gilWorker']		-> [#'void *'].
				} otherwise: [ self halt ])]
]

{ #category : 'translation' }
LibFFIWorkerTask class >> printTypedefOn: aStream withTranslations: ivnTranslations [

	"This is already defined in workerTask.h"
]

{ #category : 'translation' }
LibFFIWorkerTask class >> structTypeName [
	
	^ 'WorkerTask'
]

{ #category : 'accessing' }
LibFFIWorkerTask >> anExternalFunction [
	^ anExternalFunction
]

{ #category : 'accessing' }
LibFFIWorkerTask >> anExternalFunction: anObject [
	anExternalFunction := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> type [
	^ type
]

{ #category : 'accessing' }
LibFFIWorkerTask >> type: anObject [
	type := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> asInteger [

	^ address ifNil: [ 
		  address := (Random new nextInteger: 1024) + 16rFF1FF ]
]

{ #category : 'memory access' }
LibFFIWorkerTask >> cCoerce: value to: cTypeString [

	<doNotGenerate>

	^value
		ifNil: [value]
		ifNotNil: [value coerceTo: cTypeString sim: cif interpreter]
]

{ #category : 'accessing' }
LibFFIWorkerTask >> cif [
	^ cif
]

{ #category : 'accessing' }
LibFFIWorkerTask >> cif: anObject [
	cif := anObject
]

{ #category : 'operations' }
LibFFIWorkerTask >> doFreeFromTask: anAddress [

	<cmacro: '(aTask,anAddress) (free(anAddress))'>
	
]

{ #category : 'operations' }
LibFFIWorkerTask >> freeTask [

	self freeTaskParameters.
	self freeTaskReturnHolder.
	self freeTaskStruct
]

{ #category : 'operations' }
LibFFIWorkerTask >> freeTaskParameters [

	self ownedParameterHoldersAddress
		ifNotNil: [ :anAddress | | parameters |
			parameters := self cCoerce: anAddress to: #'void **'.
			0 to: self cif nargs - 1 do: [ :i |
				(parameters at: i) ifNotNil: [ :anParameterAddress |
					self doFreeFromTask: anParameterAddress ] ].
			self doFreeFromTask: parameters ]
]

{ #category : 'operations' }
LibFFIWorkerTask >> freeTaskReturnHolder [

	self returnHolderAddress
		ifNotNil: [ :anAddress | self doFreeFromTask: anAddress ]
]

{ #category : 'operations' }
LibFFIWorkerTask >> freeTaskStruct [

	self doFreeFromTask: self asInteger
]

{ #category : 'accessing' }
LibFFIWorkerTask >> callbackSemaphore [
	^ callbackSemaphore
]

{ #category : 'accessing' }
LibFFIWorkerTask >> callbackSemaphore: anObject [
	callbackSemaphore := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> gilContext [
	^ gilContext
]

{ #category : 'accessing' }
LibFFIWorkerTask >> gilContext: anObject [
	gilContext := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> gilWorker [
	^ gilWorker
]

{ #category : 'accessing' }
LibFFIWorkerTask >> gilWorker: anObject [
	gilWorker := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> callParametersAddress [
	^ callParametersAddress
]

{ #category : 'accessing' }
LibFFIWorkerTask >> callParametersAddress: anObject [
	callParametersAddress := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> ownedParameterHoldersAddress [
	^ ownedParameterHoldersAddress
]

{ #category : 'accessing' }
LibFFIWorkerTask >> ownedParameterHoldersAddress: anObject [
	ownedParameterHoldersAddress := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> queueHandle [
	^ queueHandle
]

{ #category : 'accessing' }
LibFFIWorkerTask >> queueHandle: anObject [
	queueHandle := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> returnHolderAddress [
	^ returnHolderAddress
]

{ #category : 'accessing' }
LibFFIWorkerTask >> returnHolderAddress: anObject [
	returnHolderAddress := anObject
]

{ #category : 'accessing' }
LibFFIWorkerTask >> semaphoreIndex [
	^ semaphoreIndex
]

{ #category : 'accessing' }
LibFFIWorkerTask >> semaphoreIndex: anObject [
	semaphoreIndex := anObject
]
