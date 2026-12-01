Class {
	#name : 'VMGILContext',
	#superclass : 'VMStructType',
	#instVars : [
		'trampoline',
		'savedCStackPointer',
		'savedCFramePointer',
		'savedPrimFunctionPointer',
		'savedReenterInterpreter',
		'savedSuspendedProcess',
		'savedSuspendedContext',
		'callbackRestoreProcess',
		'savedNewMethod',
		'attachCount',
		'sessionState',
		'handoffState',
		'ownerState',
		'task',
		'deferredProcess',
		'previousContext',
		'activeCallbackContext',
		'attachedThreadId',
		'waitingThreadId',
		'resumeSemaphore',
		'detachSemaphore',
		'detachPolicy',
		'pendingReason',
		'activeCalloutDepth',
		'primitiveCalloutActive',
		'directCallbackCount',
		'directCallbackTopLevelCount',
		'directCallbackReattachCount',
		'directCallbackCloneCount',
		'directCallbackStickyCount',
		'retainedDirectCallbackProcess',
		'retainedNestedDirectCallbackProcess',
		'directCallbackMaxAttachCount',
		'directCallbackSchedulerEscapeCount',
		'directCallbackLastSchedulerEscapeSource',
		'lastDirectCallbackLeaveUsecs',
		'nextRegisteredContext'
	],
	#category : 'VMMaker-Support',
	#package : 'VMMaker',
	#tag : 'Support'
}

{ #category : 'translation' }
VMGILContext class >> instVarNamesAndTypesForTranslationDo: aBinaryBlock [
	self instVarNames do:
		[:ivn|
		aBinaryBlock
			value: ivn
			value: (ivn caseOf: {
						['trampoline'] -> [#'jmp_buf'].
							['savedReenterInterpreter'] -> [#'jmp_buf'].
							['savedSuspendedProcess'] -> [#sqInt].
							['savedSuspendedContext'] -> [#sqInt].
							['callbackRestoreProcess'] -> [#sqInt].
							['savedNewMethod'] -> [#sqInt].
							['attachCount'] -> [#sqInt].
							['sessionState'] -> [#sqInt].
							['handoffState'] -> [#sqInt].
							['ownerState'] -> [#sqInt].
							['activeCallbackContext'] -> [#'VMCallbackContext *'].
						['attachedThreadId'] -> [#sqOSThread].
						['waitingThreadId'] -> [#sqOSThread].
						['detachPolicy'] -> [#sqInt].
						['pendingReason'] -> [#sqInt].
						['activeCalloutDepth'] -> [#sqInt].
						['primitiveCalloutActive'] -> [#sqInt].
						['deferredProcess'] -> [#sqInt].
						['previousContext'] -> [#'void *'].
						['directCallbackCount'] -> [#sqInt].
						['directCallbackTopLevelCount'] -> [#sqInt].
						['directCallbackReattachCount'] -> [#sqInt].
						['directCallbackCloneCount'] -> [#sqInt].
						['directCallbackStickyCount'] -> [#sqInt].
						['retainedDirectCallbackProcess'] -> [#sqInt].
						['retainedNestedDirectCallbackProcess'] -> [#sqInt].
						['directCallbackMaxAttachCount'] -> [#sqInt].
						['directCallbackSchedulerEscapeCount'] -> [#sqInt].
						['directCallbackLastSchedulerEscapeSource'] -> [#sqInt].
						['lastDirectCallbackLeaveUsecs'] -> [#usqLong]}
							otherwise: [#'void *'])]
]

{ #category : 'translation' }
VMGILContext class >> needsTypeTag [
	^ true
]

{ #category : 'translation' }
VMGILContext class >> shouldBeGenerated [
	^ false
]

{ #category : 'accessing' }
VMGILContext >> trampoline [
	^ trampoline
]

{ #category : 'accessing' }
VMGILContext >> trampoline: anObject [
	^ trampoline := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedCFramePointer [
	^ savedCFramePointer
]

{ #category : 'accessing' }
VMGILContext >> savedCFramePointer: anObject [
	^ savedCFramePointer := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedCStackPointer [
	^ savedCStackPointer
]

{ #category : 'accessing' }
VMGILContext >> savedCStackPointer: anObject [
	^ savedCStackPointer := anObject
]

{ #category : 'accessing' }
VMGILContext >> handoffState [
	^ handoffState
]

{ #category : 'accessing' }
VMGILContext >> handoffState: anObject [
	^ handoffState := anObject
]

{ #category : 'accessing' }
VMGILContext >> sessionState [
	^ sessionState
]

{ #category : 'accessing' }
VMGILContext >> sessionState: anObject [
	^ sessionState := anObject
]

{ #category : 'accessing' }
VMGILContext >> ownerState [
	^ ownerState
]

{ #category : 'accessing' }
VMGILContext >> ownerState: anObject [
	^ ownerState := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedNewMethod [
	^ savedNewMethod
]

{ #category : 'accessing' }
VMGILContext >> savedNewMethod: anObject [
	^ savedNewMethod := anObject
]

{ #category : 'accessing' }
VMGILContext >> attachCount [
	^ attachCount
]

{ #category : 'accessing' }
VMGILContext >> attachCount: anObject [
	^ attachCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedPrimFunctionPointer [
	^ savedPrimFunctionPointer
]

{ #category : 'accessing' }
VMGILContext >> savedPrimFunctionPointer: anObject [
	^ savedPrimFunctionPointer := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedReenterInterpreter [
	^ savedReenterInterpreter
]

{ #category : 'accessing' }
VMGILContext >> savedReenterInterpreter: anObject [
	^ savedReenterInterpreter := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedSuspendedProcess [
	^ savedSuspendedProcess
]

{ #category : 'accessing' }
VMGILContext >> savedSuspendedProcess: anObject [
	^ savedSuspendedProcess := anObject
]

{ #category : 'accessing' }
VMGILContext >> savedSuspendedContext [
	^ savedSuspendedContext
]

{ #category : 'accessing' }
VMGILContext >> savedSuspendedContext: anObject [
	^ savedSuspendedContext := anObject
]

{ #category : 'accessing' }
VMGILContext >> callbackRestoreProcess [
	^ callbackRestoreProcess
]

{ #category : 'accessing' }
VMGILContext >> callbackRestoreProcess: anObject [
	^ callbackRestoreProcess := anObject
]

{ #category : 'accessing' }
VMGILContext >> task [
	^ task
]

{ #category : 'accessing' }
VMGILContext >> task: anObject [
	^ task := anObject
]

{ #category : 'accessing' }
VMGILContext >> deferredProcess [
	^ deferredProcess
]

{ #category : 'accessing' }
VMGILContext >> deferredProcess: anObject [
	^ deferredProcess := anObject
]

{ #category : 'accessing' }
VMGILContext >> previousContext [
	^ previousContext
]

{ #category : 'accessing' }
VMGILContext >> previousContext: anObject [
	^ previousContext := anObject
]

{ #category : 'accessing' }
VMGILContext >> activeCallbackContext [
	^ activeCallbackContext
]

{ #category : 'accessing' }
VMGILContext >> activeCallbackContext: anObject [
	^ activeCallbackContext := anObject
]

{ #category : 'accessing' }
VMGILContext >> attachedThreadId [
	^ attachedThreadId
]

{ #category : 'accessing' }
VMGILContext >> attachedThreadId: anObject [
	^ attachedThreadId := anObject
]

{ #category : 'accessing' }
VMGILContext >> detachPolicy [
	^ detachPolicy
]

{ #category : 'accessing' }
VMGILContext >> detachPolicy: anObject [
	^ detachPolicy := anObject
]

{ #category : 'accessing' }
VMGILContext >> waitingThreadId [
	^ waitingThreadId
]

{ #category : 'accessing' }
VMGILContext >> waitingThreadId: anObject [
	^ waitingThreadId := anObject
]

{ #category : 'accessing' }
VMGILContext >> resumeSemaphore [
	^ resumeSemaphore
]

{ #category : 'accessing' }
VMGILContext >> resumeSemaphore: anObject [
	^ resumeSemaphore := anObject
]

{ #category : 'accessing' }
VMGILContext >> detachSemaphore [
	^ detachSemaphore
]

{ #category : 'accessing' }
VMGILContext >> detachSemaphore: anObject [
	^ detachSemaphore := anObject
]

{ #category : 'accessing' }
VMGILContext >> pendingReason [
	^ pendingReason
]

{ #category : 'accessing' }
VMGILContext >> pendingReason: anObject [
	^ pendingReason := anObject
]

{ #category : 'accessing' }
VMGILContext >> activeCalloutDepth [
	^ activeCalloutDepth
]

{ #category : 'accessing' }
VMGILContext >> activeCalloutDepth: anObject [
	^ activeCalloutDepth := anObject
]

{ #category : 'accessing' }
VMGILContext >> primitiveCalloutActive [
	^ primitiveCalloutActive
]

{ #category : 'accessing' }
VMGILContext >> primitiveCalloutActive: anInteger [
	primitiveCalloutActive := anInteger
]

{ #category : 'accessing' }
VMGILContext >> directCallbackCount [
	^ directCallbackCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackCount: anObject [
	^ directCallbackCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackTopLevelCount [
	^ directCallbackTopLevelCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackTopLevelCount: anObject [
	^ directCallbackTopLevelCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackReattachCount [
	^ directCallbackReattachCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackReattachCount: anObject [
	^ directCallbackReattachCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackCloneCount [
	^ directCallbackCloneCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackCloneCount: anObject [
	^ directCallbackCloneCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackStickyCount [
	^ directCallbackStickyCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackStickyCount: anObject [
	^ directCallbackStickyCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> retainedDirectCallbackProcess [
	^ retainedDirectCallbackProcess
]

{ #category : 'accessing' }
VMGILContext >> retainedDirectCallbackProcess: anObject [
	^ retainedDirectCallbackProcess := anObject
]

{ #category : 'accessing' }
VMGILContext >> retainedNestedDirectCallbackProcess [
	^ retainedNestedDirectCallbackProcess
]

{ #category : 'accessing' }
VMGILContext >> retainedNestedDirectCallbackProcess: anObject [
	^ retainedNestedDirectCallbackProcess := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackMaxAttachCount [
	^ directCallbackMaxAttachCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackMaxAttachCount: anObject [
	^ directCallbackMaxAttachCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackSchedulerEscapeCount [
	^ directCallbackSchedulerEscapeCount
]

{ #category : 'accessing' }
VMGILContext >> directCallbackSchedulerEscapeCount: anObject [
	^ directCallbackSchedulerEscapeCount := anObject
]

{ #category : 'accessing' }
VMGILContext >> directCallbackLastSchedulerEscapeSource [
	^ directCallbackLastSchedulerEscapeSource
]

{ #category : 'accessing' }
VMGILContext >> directCallbackLastSchedulerEscapeSource: anObject [
	^ directCallbackLastSchedulerEscapeSource := anObject
]

{ #category : 'accessing' }
VMGILContext >> nextRegisteredContext [
	^ nextRegisteredContext
]

{ #category : 'accessing' }
VMGILContext >> nextRegisteredContext: anObject [
	^ nextRegisteredContext := anObject
]

{ #category : 'accessing' }
VMGILContext >> lastDirectCallbackLeaveUsecs [
	^ lastDirectCallbackLeaveUsecs
]

{ #category : 'accessing' }
VMGILContext >> lastDirectCallbackLeaveUsecs: anObject [
	^ lastDirectCallbackLeaveUsecs := anObject
]
