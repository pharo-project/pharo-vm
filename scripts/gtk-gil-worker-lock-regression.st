"Evaluate with --gil-worker and eval --no-quit on the GTK test image.
The old contract stops after CALLBACK_ENTER. Completion requires the
interrupted lock owner to run and the native callback to hand back the VM."
| app presenter lock callbackEntered completed spins |

app := SpApplication new useBackend: #Gtk.
[ app run ] fork.
presenter := SpPresenter newApplication: app.
presenter layout: (SpBoxLayout newVertical
	add: (presenter newLabel label: 'Callback lock regression'; yourself);
	yourself).
presenter open.
lock := Mutex new.
callbackEntered := false.
completed := Semaphore new.
spins := 0.
[
	lock critical: [
		GRunLoop asyncDefer: [
			Stdio stdout nextPutAll: 'CONTRACT_DIRECT_GIL=';
				nextPutAll: GGILMainThreadRunner uniqueInstance isInGILWorkerContext printString; lf; flush.
			Stdio stdout nextPutAll: 'CONTRACT_CALLBACK_ENTER'; lf; flush.
			Smalltalk garbageCollect.
			callbackEntered := true.
			lock critical: [
				Stdio stdout nextPutAll: 'CONTRACT_LOCK_ACQUIRED'; lf; flush ].
			completed signal ].
		[ callbackEntered ] whileFalse: [ spins := spins + 1 ] ].
	Stdio stdout nextPutAll: 'CONTRACT_OWNER_RELEASED'; lf; flush
] forkAt: Processor userSchedulingPriority.
[
	completed wait.
	Stdio stdout nextPutAll: 'CONTRACT_HANDBACK_OK'; lf; flush
] forkAt: Processor userSchedulingPriority.
