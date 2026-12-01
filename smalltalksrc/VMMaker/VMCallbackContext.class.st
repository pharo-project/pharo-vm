Class {
	#name : 'VMCallbackContext',
	#superclass : 'VMStructType',
	#instVars : [
		'thunkp',
		'stackp',
		'intregargsp',
		'floatregargsp',
		'savedCStackPointer',
		'savedCFramePointer',
		'savedProcess',
		'savedVMThreadId',
		'activeGILContext',
		'previousGILContext',
		'savedCallbackProcess',
		'savedCallbackSuspendedContext',
		'savedCallbackNewMethod',
		'interruptedProcessWasScheduled',
		'interruptedProcessHasNativeContinuation',
		'callbackSchedulingEnabled',
		'previousCallbackContext',
		'rvs',
		'savedPrimFunctionPointer',
		'trampoline',
		'savedReenterInterpreter'
	],
	#category : 'VMMaker-Support',
	#package : 'VMMaker',
	#tag : 'Support'
}

{ #category : 'translation' }
VMCallbackContext class >> instVarNamesAndTypesForTranslationDo: aBinaryBlock [
	"Define a CallbackContext, the argument to sendInvokeCallbackContext:
	 self typedef"

	self instVarNames do:
		[:ivn|
		aBinaryBlock
			value: ivn
			value: (ivn caseOf: {
						['stackp']				-> [#'sqIntptr_t *'].
						['intregargsp']			-> [#'sqIntptr_t *'].
						['floatregargsp']		-> [#'double *'].
						['savedProcess']			-> [#sqInt].
						['savedVMThreadId']		-> [#sqOSThread].
						['activeGILContext']		-> [#'void *'].
						['previousGILContext']	-> [#'void *'].
						['savedCallbackProcess']	-> [#sqInt].
						['savedCallbackSuspendedContext'] -> [#sqInt].
						['savedCallbackNewMethod'] -> [#sqInt].
						['interruptedProcessWasScheduled'] -> [#sqInt].
						['interruptedProcessHasNativeContinuation'] -> [#sqInt].
						['callbackSchedulingEnabled'] -> [#sqInt].
						['previousCallbackContext'] -> [#'struct _VMCallbackContext *'].
						['rvs']					-> [
								'union {
									sqIntptr_t valword;
								struct { int low, high; } valleint64;
								struct { int high, low; } valbeint64;
								double valflt64;
								struct { void *addr; sqIntptr_t size; } valstruct;
							}'].
						['trampoline']				-> [#'jmp_buf'].
						['savedReenterInterpreter']	-> [#'jmp_buf']}
						otherwise: [#'void *'])]
]

{ #category : 'translation' }
VMCallbackContext class >> needsTypeTag [
	"This allows virtualMachine.h to declare VMCallbackContext  as an
	 opaque type avoiding everyone including setjmp.h & vmCallback.h"
	^true
]

{ #category : 'translation' }
VMCallbackContext class >> printTypedefOn: aStream  withTranslations: ivnTranslations [
	super printTypedefOn: aStream  withTranslations: ivnTranslations.
	aStream
		newLine;
		nextPutAll: '/* The callback return type codes */'; newLine;
		nextPutAll: '#define retword 1'; newLine;
		nextPutAll: '#define retword64 2'; newLine;
		nextPutAll: '#define retdouble 3'; newLine;
		nextPutAll: '#define retstruct 4'; newLine;
		newLine
]

{ #category : 'translation' }
VMCallbackContext class >> shouldBeGenerated [

	^ false
]

{ #category : 'accessing' }
VMCallbackContext >> floatregargsp [
	"Answer the value of floatregargsp"

	^ floatregargsp
]

{ #category : 'accessing' }
VMCallbackContext >> floatregargsp: anObject [
	"Set the value of floatregargsp"

	^floatregargsp := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> intregargsp [
	"Answer the value of intregargsp"

	^ intregargsp
]

{ #category : 'accessing' }
VMCallbackContext >> intregargsp: anObject [
	"Set the value of intregargsp"

	^intregargsp := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> rvs [
	"Answer the value of rvs"

	^ rvs
]

{ #category : 'accessing' }
VMCallbackContext >> rvs: anObject [
	"Set the value of rvs"

	^rvs := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedCFramePointer [
	"Answer the value of savedCFramePointer"

	^ savedCFramePointer
]

{ #category : 'accessing' }
VMCallbackContext >> savedCFramePointer: anObject [
	"Set the value of savedCFramePointer"

	^savedCFramePointer := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedCStackPointer [
	"Answer the value of savedCStackPointer"

	^ savedCStackPointer
]

{ #category : 'accessing' }
VMCallbackContext >> savedCStackPointer: anObject [
	"Set the value of savedCStackPointer"

	^savedCStackPointer := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedProcess [
	"Answer the value of savedProcess"

	^ savedProcess
]

{ #category : 'accessing' }
VMCallbackContext >> savedProcess: anObject [
	"Set the value of savedProcess"

	^ savedProcess := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedVMThreadId [
	"Answer the value of savedVMThreadId"

	^ savedVMThreadId
]

{ #category : 'accessing' }
VMCallbackContext >> savedVMThreadId: anObject [
	"Set the value of savedVMThreadId"

	^ savedVMThreadId := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> activeGILContext [
	^ activeGILContext
]

{ #category : 'accessing' }
VMCallbackContext >> activeGILContext: anObject [
	^ activeGILContext := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> previousGILContext [
	^ previousGILContext
]

{ #category : 'accessing' }
VMCallbackContext >> previousGILContext: anObject [
	^ previousGILContext := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedCallbackProcess [
	"Answer the value of savedCallbackProcess"

	^ savedCallbackProcess
]

{ #category : 'accessing' }
VMCallbackContext >> savedCallbackProcess: anObject [
	"Set the value of savedCallbackProcess"

	^ savedCallbackProcess := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedCallbackSuspendedContext [
	"Answer the value of savedCallbackSuspendedContext"

	^ savedCallbackSuspendedContext
]

{ #category : 'accessing' }
VMCallbackContext >> savedCallbackSuspendedContext: anObject [
	"Set the value of savedCallbackSuspendedContext"

	^ savedCallbackSuspendedContext := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> previousCallbackContext [
	"Answer the value of previousCallbackContext"

	^ previousCallbackContext
]

{ #category : 'accessing' }
VMCallbackContext >> savedCallbackNewMethod [
	^ savedCallbackNewMethod
]

{ #category : 'accessing' }
VMCallbackContext >> interruptedProcessHasNativeContinuation [
	^ interruptedProcessHasNativeContinuation
]

{ #category : 'accessing' }
VMCallbackContext >> interruptedProcessHasNativeContinuation: anInteger [
	interruptedProcessHasNativeContinuation := anInteger
]

{ #category : 'accessing' }
VMCallbackContext >> callbackSchedulingEnabled [
	^ callbackSchedulingEnabled
]

{ #category : 'accessing' }
VMCallbackContext >> callbackSchedulingEnabled: anInteger [
	callbackSchedulingEnabled := anInteger
]

{ #category : 'accessing' }
VMCallbackContext >> savedCallbackNewMethod: anObject [
	^ savedCallbackNewMethod := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> interruptedProcessWasScheduled [
	^ interruptedProcessWasScheduled ifNil: [ 0 ]
]

{ #category : 'accessing' }
VMCallbackContext >> interruptedProcessWasScheduled: anInteger [
	^ interruptedProcessWasScheduled := anInteger
]

{ #category : 'accessing' }
VMCallbackContext >> previousCallbackContext: anObject [
	"Set the value of previousCallbackContext"

	^ previousCallbackContext := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> savedPrimFunctionPointer [
	
	^ savedPrimFunctionPointer

]

{ #category : 'accessing' }
VMCallbackContext >> savedPrimFunctionPointer: anObject [
	
	^ savedPrimFunctionPointer := anObject.

]

{ #category : 'accessing' }
VMCallbackContext >> savedReenterInterpreter [
	"Answer the value of savedReenterInterpreter"

	^ savedReenterInterpreter
]

{ #category : 'accessing' }
VMCallbackContext >> savedReenterInterpreter: anObject [
	"Set the value of savedReenterInterpreter"

	^savedReenterInterpreter := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> stackp [
	"Answer the value of stackp"

	^ stackp
]

{ #category : 'accessing' }
VMCallbackContext >> stackp: anObject [
	"Set the value of stackp"

	^stackp := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> thunkp [
	"Answer the value of thunkp"

	^ thunkp
]

{ #category : 'accessing' }
VMCallbackContext >> thunkp: anObject [
	"Set the value of thunkp"

	^thunkp := anObject
]

{ #category : 'accessing' }
VMCallbackContext >> trampoline [
	"Answer the value of trampoline"

	^ trampoline
]

{ #category : 'accessing' }
VMCallbackContext >> trampoline: anObject [
	"Set the value of trampoline"

	^trampoline := anObject
]
