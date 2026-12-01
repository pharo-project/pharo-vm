"Mixed direct/queued callback completion regression; does not save the image."
| app presenter runner module invoke start join foreignEntered allowForeignFinish directFinishing outerDone directCallback foreignCallback joinWorker callbackErrors previousExceptionHandler |

app := SpApplication new useBackend: #Gtk.
[ app run ] fork.
presenter := SpPresenter newApplication: app.
presenter layout: (SpBoxLayout newVertical
	add: (presenter newLabel label: 'Callback return gate regression'; yourself);
	yourself).
presenter open.
runner := GGILMainThreadRunner uniqueInstance.
previousExceptionHandler := runner exceptionHandler.
callbackErrors := TFTestCallbackExceptionHandler new.
runner exceptionHandler: callbackErrors.
module := OSEnvironment current at: 'GIL_CONTINUATION_FIXTURE'.
invoke := TFExternalFunction name: 'gil_test_invoke_callback' moduleName: module
	parameterTypes: { TFBasicType pointer } returnType: TFBasicType sint.
start := TFExternalFunction name: 'gil_test_start_foreign_callback' moduleName: module
	parameterTypes: { TFBasicType pointer } returnType: TFBasicType sint.
join := TFExternalFunction name: 'gil_test_join_foreign_callback' moduleName: module
	parameterTypes: #() returnType: TFBasicType sint.
{ invoke. start. join } do: [ :each | each validate ].
foreignEntered := Semaphore new.
allowForeignFinish := Semaphore new.
directFinishing := Semaphore new.
outerDone := Semaphore new.
foreignCallback := GSourceFunc do: [
	runner isInGILWorkerContext
		ifFalse: [ self error: 'Queued callback did not run on the borrowed interpreter' ].
	Stdio stdout nextPutAll: 'RETURN_GATE_QUEUED_ENTER'; lf; flush.
	foreignEntered signal.
	allowForeignFinish wait.
	Stdio stdout nextPutAll: 'RETURN_GATE_QUEUED_FINISH'; lf; flush ].
foreignCallback thunk.
directCallback := GSourceFunc do: [
	runner isInGILWorkerContext
		ifFalse: [ self error: 'Direct callback did not borrow the interpreter' ].
	(runner invokeFunction: start withArguments: { foreignCallback thunk }) = 0
		ifFalse: [ self error: 'Cannot start foreign callback thread' ].
	foreignEntered wait.
	Stdio stdout nextPutAll: 'RETURN_GATE_DIRECT_FINISH_FIRST'; lf; flush.
	directFinishing signal ].
directCallback thunk.
[
	20 timesRepeat: [
		directFinishing wait.
		allowForeignFinish signal ]
] forkAt: Processor userSchedulingPriority.
joinWorker := TFWorker new.
[
	2 seconds wait.
	callbackErrors lastException ifNotNil: [ :error |
			Stdio stdout nextPutAll: 'RETURN_GATE_EXCEPTION '; nextPutAll: error printString; lf; flush ]
] forkAt: Processor userSchedulingPriority.
[
	20 timesRepeat: [
		GQueueIdle uniqueInstance idleAdd: [
			| result |
			result := runner invokeFunction: invoke withArguments: { directCallback thunk }.
			result = 123 ifFalse: [ self error: 'Wrong direct callback result' ].
			Stdio stdout nextPutAll: 'RETURN_GATE_DIRECT_RETURNED'; lf; flush.
			outerDone signal ].
		outerDone wait.
		(joinWorker invokeFunction: join withArguments: #()) = 234
			ifFalse: [ self error: 'Wrong queued callback result' ] ].
	callbackErrors lastException
		ifNotNil: [ :error | self error: 'Callback exception: ', error printString ].
	runner exceptionHandler: previousExceptionHandler.
	Stdio stdout nextPutAll: 'RETURN_GATE_OK cycles=20'; lf; flush.
	Smalltalk snapshot: false andQuit: true
] forkAt: Processor userSchedulingPriority.
