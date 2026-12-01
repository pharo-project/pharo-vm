"Run headless with --worker and GIL_CONTINUATION_FIXTURE; does not save."
| worker frontend callback function callbackCount |

worker := TFWorker new.
callbackCount := 0.
frontend := FFICallback signature: #(int (void *data)) block: [ :data |
	callbackCount := callbackCount + 1.
	0 ].
callback := TFCallback forCallback: frontend
	parameters: { TFBasicType pointer }
	returnType: TFBasicType sint
	runner: worker.
function := TFExternalFunction name: 'gil_test_invoke_callback'
	moduleName: (OSEnvironment current at: 'GIL_CONTINUATION_FIXTURE')
	parameterTypes: { TFBasicType pointer } returnType: TFBasicType sint.
function validate.
20 timesRepeat: [
	(worker invokeFunction: function withArguments: { callback thunk }) = 123
		ifFalse: [ self error: 'Incorrect regular worker callback result' ] ].
callbackCount = 20 ifFalse: [ self error: 'Missing regular worker callbacks' ].
Stdio stdout nextPutAll: 'REGULAR_WORKER_CALLBACK_OK cycles=20'; lf; flush.
Smalltalk snapshot: false andQuit: true.
