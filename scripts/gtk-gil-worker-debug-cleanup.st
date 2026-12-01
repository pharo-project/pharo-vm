"Remove temporary diagnostics from the backed-up test image, then save and quit."

GtkRunLoop compile: 'forceDefer: aBlock
	| sem result |

	self shouldExecuteDirectly ifTrue: [ ^ aBlock value ].
	callerProcess := Processor activeProcess.
	sem := Semaphore new.
	mutex critical: [
		GQueueIdle uniqueInstance idleAdd: [
			result := [
				aBlock
					on: Exception
					fork: [ :e |
						logger error: e.
						e pass ] ]
				ensure: [ sem signal ] ] ].
	sem wait.
	callerProcess := nil.
	^ result' classified: 'private'.
(GtkRunLoop includesSelector: #traceDeferPhase:semaphore:)
	ifTrue: [ GtkRunLoop removeSelector: #traceDeferPhase:semaphore: ].
{ GMainThreadRunner. GGILMainThreadRunner } do: [ :runnerClass |
	runnerClass compile: 'invokeFunction: function withArguments: aCollection

	logger trace: function functionName.
	^ super invokeFunction: function withArguments: aCollection' classified: 'executing' ].
TFForkCallbackExceptionHandler compile: 'handleExceptionDuring: aBlock

	aBlock on: Exception fork: [ :e | e pass ]' classified: 'errors'.
Smalltalk globals removeKey: #LastFFIDirectCallbackException ifAbsent: [ ].
Stdio stdout nextPutAll: 'GIL_DEBUG_CLEANUP_OK'; lf; flush.
Smalltalk snapshot: true andQuit: true.
