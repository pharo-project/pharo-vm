"Run on a disposable GTK image with --gil-worker and st. Does not save.
 Queue a native call which makes a GTK callback immediately ready, repeatedly
 exercising queued-callout completion followed by direct callback reattach."
| app presenter runner function callback done callbacks queuedCalls sourceId |

app := SpApplication new useBackend: #Gtk.
[ app run ] fork.
presenter := SpPresenter newApplication: app.
presenter layout: (SpBoxLayout newVertical
	add: (presenter newLabel label: 'GIL handback acknowledgment stress'; yourself);
	yourself).
presenter open.
runner := GGILMainThreadRunner uniqueInstance.
function := TFExternalFunction
	name: 'g_idle_add'
	moduleName: 'libglib-2.0.so.0'
	parameterTypes: { TFBasicType pointer. TFBasicType pointer }
	returnType: TFBasicType uint.
function validate.
done := Semaphore new.
callbacks := 0.
queuedCalls := 0.
callback := GSourceFunc do: [
	callbacks := callbacks + 1.
	done signal ].
callback thunk.
Stdio stdout nextPutAll: 'GIL_HANDBACK_STRESS_STARTED'; lf; flush.
1 to: 1000 do: [ :index |
	runner isInGILWorkerContext ifFalse: [ queuedCalls := queuedCalls + 1 ].
	sourceId := runner invokeFunction: function withArguments: { callback thunk. ExternalAddress null }.
	sourceId > 0 ifFalse: [ self error: 'Could not schedule the native callback' ].
	done wait.
	callbacks = index ifFalse: [ self error: 'Unexpected callback count' ].
	(index \\ 25) = 0 ifTrue: [ Smalltalk garbageCollect ].
	(index \\ 100) = 0 ifTrue: [
		Stdio stdout nextPutAll: 'GIL_HANDBACK_CYCLES='; print: index;
			nextPutAll: ' queued='; print: queuedCalls; lf; flush ].
	1 milliSeconds wait ].
queuedCalls < 100 ifTrue: [ self error: 'Too few queued callouts to exercise handback' ].
Stdio stdout nextPutAll: 'GIL_HANDBACK_STRESS_OK callbacks='; print: callbacks;
	nextPutAll: ' queued='; print: queuedCalls; lf; flush.
Smalltalk snapshot: false andQuit: true.
