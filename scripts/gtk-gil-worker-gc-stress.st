"Full GCs between and inside direct GTK callbacks while the application loop is detached.
Regression for GIL contexts that were not GC roots when not active (retained callback
processes freed/moved, then reused as the active process). Run with --gil-worker on a
gtk-bindings/gil-worker-3 image. This test does not save."
| app presenter label count done cycles |

cycles := 150.
app := SpApplication new useBackend: #Gtk.
[ app run ] fork.
presenter := SpPresenter newApplication: app.
label := presenter newLabel label: 'GC stress'; yourself.
presenter layout: (SpBoxLayout newVertical add: label; yourself).
presenter open.
count := 0.
done := Semaphore new.
[
	[
		1 to: cycles do: [ :i |
			| idleDone |
			idleDone := Semaphore new.
			GQueueIdle uniqueInstance idleAdd: [
				count := count + 1.
				(i \\ 7) = 0 ifTrue: [ Smalltalk garbageCollect ].
				label label: 'callback ', i printString.
				idleDone signal ].
			idleDone wait.
			label label: 'outside ', i printString.
			(i \\ 3) = 0 ifTrue: [ Smalltalk garbageCollect ] ].
		Stdio stdout nextPutAll: 'GC_STRESS_OK count='; nextPutAll: count printString; lf; flush ]
		on: Error do: [ :e |
			Stdio stdout nextPutAll: 'GC_STRESS_ERROR '; nextPutAll: e description; lf; flush ].
	done signal
] forkAt: Processor userSchedulingPriority.
done wait.
