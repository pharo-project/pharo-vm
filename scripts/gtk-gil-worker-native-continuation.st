"Pass the fixture .so path in GIL_CONTINUATION_FIXTURE. This test does not save."
| app presenter runner function callback helperStart callbackDone callerDone nativeReturned callbackCount |

app := SpApplication new useBackend: #Gtk.
[ app run ] fork.
presenter := SpPresenter newApplication: app.
presenter layout: (SpBoxLayout newVertical
	add: (presenter newLabel label: 'Native continuation regression'; yourself);
	yourself).
presenter open.
runner := GGILMainThreadRunner uniqueInstance.
helperStart := Semaphore new.
callbackDone := Semaphore new.
callerDone := Semaphore new.
nativeReturned := false.
callbackCount := 0.
function := TFExternalFunction
	name: 'gil_test_invoke_callback'
	moduleName: (OSEnvironment current at: 'GIL_CONTINUATION_FIXTURE')
	parameterTypes: { TFBasicType pointer }
	returnType: TFBasicType sint.
function validate.
callback := GSourceFunc do: [
	callbackCount := callbackCount + 1.
	callbackCount = 1 ifTrue: [ Smalltalk garbageCollect ].
	Stdio stdout nextPutAll: 'NATIVE_CALLBACK_ENTER'; lf; flush.
	helperStart signal.
	callbackDone wait.
	nativeReturned ifTrue: [ self error: 'Primitive caller resumed before callback returned' ].
	Stdio stdout nextPutAll: 'NATIVE_CALLBACK_RETURN'; lf; flush ].
callback thunk.
[
	20 timesRepeat: [
		helperStart wait.
		Stdio stdout nextPutAll: 'NATIVE_HELPER_RAN'; lf; flush.
		callbackDone signal ]
] forkAt: Processor userSchedulingPriority.
GQueueIdle uniqueInstance idleAdd: [
	Stdio stdout nextPutAll: 'NATIVE_OUTER_GIL='; nextPutAll: runner isInGILWorkerContext printString;
		nextPutAll: ' priority='; nextPutAll: Processor activePriority printString; lf; flush.
	[
		| result |
		Stdio stdout nextPutAll: 'NATIVE_CALLER_GIL='; nextPutAll: runner isInGILWorkerContext printString; lf; flush.
		runner isInGILWorkerContext ifFalse: [
			Stdio stdout nextPutAll: 'NATIVE_TEST_INVALID'; lf; flush.
			callerDone signal.
			Processor activeProcess terminate ].
		20 timesRepeat: [
			result := runner invokeFunction: function withArguments: { callback thunk }.
			result = 123 ifFalse: [ self error: 'Incorrect native result: ', result printString ] ].
		callbackCount = 20 ifFalse: [ self error: 'Missing callbacks' ].
		nativeReturned := true.
		Stdio stdout nextPutAll: 'NATIVE_RESULT_OK'; lf; flush.
		callerDone signal
	] forkAt: Processor userSchedulingPriority.
	callerDone wait.
	Stdio stdout nextPutAll: 'NATIVE_OUTER_CALLBACK_DONE'; lf; flush ].
