"Run only on a disposable recovered Pulsar image with --gil-worker and st.
 This exercises the real UI without compiling or opening repository tools.
 On success it saves the disposable image and quits, allowing restart tests."
| application browser editor initialCount |

application := PulsarApplication new.
[ application run ] fork.
[ application pulsarBrowser isNil ] whileTrue: [ 100 milliSeconds wait ].
browser := application pulsarBrowser.
initialCount := browser editors size.
Stdio stdout nextPutAll: 'CLOSE_EDITOR_STRESS_STARTED'; lf; flush.
1 to: 100 do: [ :index |
	application defer: [
		editor := browser addPresenterClass: PulsarWelcomeView ].
	20 milliSeconds wait.
	application defer: [ editor panelWidget close ].
	20 milliSeconds wait.
	(index \\ 5) = 0 ifTrue: [ Smalltalk garbageCollect ].
	(index \\ 10) = 0 ifTrue: [
		Stdio stdout nextPutAll: 'CLOSE_EDITOR_CYCLES='; print: index; lf; flush ] ].
application defer: [
	browser editors size = initialCount ifFalse: [
		self error: 'Editor count did not return to its baseline' ].
	(application windows anySatisfy: [ :each | each isKindOf: PulsarDebugger ]) ifTrue: [
		self error: 'A Pulsar debugger opened during close-editor stress' ] ].
Stdio stdout nextPutAll: 'CLOSE_EDITOR_STRESS_OK cycles=100'; lf; flush.
Smalltalk snapshot: true andQuit: true.
