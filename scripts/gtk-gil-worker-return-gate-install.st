"Install on the backed-up test image with the rebuilt VM, then save and quit."
| gilMethods invocationMethods |

gilMethods := {
'returnCallback: aCallbackInvocation
	"Native entry order, not green-process completion order, determines return."

	aCallbackInvocation isNull ifTrue: [ ^ self ].
	self withCallbackStackLockDo: [
		self callbackInvocationStack
			remove: aCallbackInvocation
			ifAbsent: [ ^ self cannotReturnCallbackFromOldSession: aCallbackInvocation ] ].
	[ aCallbackInvocation returnExecution ]
		whileFalse: [ self waitForCallbackReturnOrderingOn: aCallbackInvocation ]'.
'waitForCallbackReturnOrderingOn: aCallbackInvocation
	| semaphore semaphoreIndex |

	semaphore := Semaphore new.
	semaphoreIndex := Smalltalk registerExternalObject: semaphore.
	[
		(aCallbackInvocation prepareReturnWait: semaphoreIndex)
			ifTrue: [ semaphore wait ]
	] ensure: [
		aCallbackInvocation cancelReturnWait: semaphoreIndex.
		Smalltalk unregisterExternalObject: semaphore ]'.
'withCallbackStackLockDo: aBlock

	^ self stackProtect critical: aBlock' }.
invocationMethods := {
'prepareReturnWait: semaphoreIndex
	<primitive: ''primitivePrepareCallbackReturnWait'' error: errorCode>

	self primitiveFailed'.
'cancelReturnWait: semaphoreIndex
	<primitive: ''primitiveCancelCallbackReturnWait'' error: errorCode>

	self primitiveFailed' }.
gilMethods do: [ :source | TFTGILWorker compile: source classified: 'private' ].
invocationMethods do: [ :source | TFCallbackInvocation compile: source classified: 'private' ].
Stdio stdout nextPutAll: 'RETURN_GATE_INSTALLED'; lf; flush.
Smalltalk snapshot: true andQuit: true.
