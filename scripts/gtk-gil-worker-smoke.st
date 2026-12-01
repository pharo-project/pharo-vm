"Run this with --gil-worker on an image loaded from gtk-bindings/gil-worker-3.
For a regular-worker control, use an equivalent image loaded from gtk-bindings/main."
| engine clickCount |

GGILMainThreadRunner isAvailable
	ifTrue: [ GGILMainThreadRunner install ]
	ifFalse: [ GMainThreadRunner install ].

clickCount := 0.
engine := GtkApplicationEngine new.
engine whenActivatedDo: [ :app |
	| label runButton quitButton box window |

	Transcript show: 'SMOKE activated'; cr.
	label := GtkLabel newLabel: 'Ready. Click the test button.'.
	runButton := GtkButton newLabel: 'Run callback cycle'.
	quitButton := GtkButton newLabel: 'Quit'.
	box := GtkBox newVertical.
	window := GtkWindow new.

	runButton connectClicked: [
		| thisClick |

		clickCount := clickCount + 1.
		thisClick := clickCount.
		Transcript show: 'SMOKE callback-enter ', thisClick asString; cr.
		label label: 'Callback entered: ', thisClick asString.
		GRunLoop enterSystem: [
			1000 timesRepeat: [ Processor yield ].
			Transcript show: 'SMOKE worker-done ', thisClick asString; cr.
			GRunLoop asyncDefer: [
				label label: 'GTK idle completed: ', thisClick asString.
				Transcript show: 'SMOKE idle-done ', thisClick asString; cr ] ] ].
	quitButton connectClicked: [
		window destroy.
		app quit ].

	box append: label.
	box append: runButton.
	box append: quitButton.
	window
		title: 'GTK worker smoke test';
		child: box.
	engine registerWindow: window.
	window present ].

engine install.
Transcript show: 'SMOKE engine-installed'; cr.
engine forkRun.
Transcript show: 'SMOKE run-scheduled'; cr.
[
	[ engine runLoop isRunning ] whileTrue: [ (Delay forMilliseconds: 100) wait ].
	Transcript show: 'SMOKE runloop-stopped'; cr ] fork.
