"I exercise same-thread callback re-entry under GIL ownership, preserving
 runnable processes and keeping nested native continuations on separate readers."
Class {
	#name : 'VMFFISameThreadGILCallbacksTest',
	#superclass : 'VMAbstractFFITest',
	#category : 'VMMakerTests',
	#package : 'VMMakerTests'
}

{ #category : 'helpers' }
VMFFISameThreadGILCallbacksTest >> initializationOptions [

	^ super initializationOptions , {
		#FEATURE_THREADED_FFI . true }
]

{ #category : 'helpers' }
VMFFISameThreadGILCallbacksTest >> installGILCallbackTemplate [
	| template context |

	template := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: template.
	context := VMGILContext new
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	^ template
]

{ #category : 'helpers' }
VMFFISameThreadGILCallbacksTest >> enterCallback: aCallbackContext [

	[ interpreter ptEnterInterpreterFromCallback: aCallbackContext ]
		on: ExitInterpreter do: [ :ex | ex return ]
]

{ #category : 'tests' }
VMFFISameThreadGILCallbacksTest >> testCallbackPreservesEveryReadyProcess [
	| template caller readyBefore callbackContext callbackProcess |

	template := self installGILCallbackTemplate.
	caller := interpreter activeProcess.
	readyBefore := self readyProcesses.
	callbackContext := VMCallbackContext new
		trampoline: ExitInterpreter new;
		yourself.
	interpreter interpreteBlock: [
		callbackProcess := interpreter activeProcess.
		self deny: callbackProcess equals: caller.
		self deny: callbackProcess equals: template.
		self assertCollection: self readyProcesses hasSameElements: readyBefore.
		interpreter ptExitInterpreterToCallback: callbackContext ].

	self enterCallback: callbackContext.

	self assert: interpreter activeProcess equals: caller.
	readyBefore do: [ :process |
		self assert: (self readyProcesses includes: process) ].
	self assert: (self readyProcesses includes: callbackProcess).
	self deny: (self readyProcesses includes: caller).
	self deny: (self readyProcesses includes: template)
]

{ #category : 'tests' }
VMFFISameThreadGILCallbacksTest >> testRepeatedCallbacksUseDifferentReaders [
	| template caller callbackContext readers templateContext readyBefore |

	template := self installGILCallbackTemplate.
	templateContext := memory fetchPointer: SuspendedContextIndex ofObject: template.
	caller := interpreter activeProcess.
	readyBefore := self readyProcesses.
	readers := OrderedCollection new.
	callbackContext := VMCallbackContext new
		trampoline: ExitInterpreter new;
		yourself.
	interpreter interpreteBlock: [
		readers add: interpreter activeProcess.
		interpreter ptExitInterpreterToCallback: callbackContext ].

	2 timesRepeat: [ self enterCallback: callbackContext ].

	self assert: readers size equals: 2.
	self deny: readers first equals: readers second.
	self deny: (readers includes: template).
	self assert: interpreter activeProcess equals: caller.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: template)
		equals: templateContext.
	readyBefore , readers do: [ :process |
		self assert: (self readyProcesses includes: process) ]
]

{ #category : 'tests' }
VMFFISameThreadGILCallbacksTest >> testNestedCallbackDoesNotResumeItsOuterReader [
	| template caller outer inner outerReader innerReader callbackCount readyBefore |

	template := self installGILCallbackTemplate.
	caller := interpreter activeProcess.
	readyBefore := self readyProcesses.
	outer := VMCallbackContext new trampoline: ExitInterpreter new; yourself.
	inner := VMCallbackContext new trampoline: ExitInterpreter new; yourself.
	callbackCount := 0.
	interpreter interpreteBlock: [
		callbackCount := callbackCount + 1.
		callbackCount = 1
			ifTrue: [
				outerReader := interpreter activeProcess.
				self enterCallback: inner.
				self assert: interpreter activeProcess equals: outerReader.
				interpreter ptExitInterpreterToCallback: outer ]
			ifFalse: [
				innerReader := interpreter activeProcess.
				self deny: innerReader equals: outerReader.
				self deny: innerReader equals: template.
				interpreter ptExitInterpreterToCallback: inner ] ].

	self enterCallback: outer.

	self assert: callbackCount equals: 2.
	self assert: interpreter activeProcess equals: caller.
	self deny: outerReader equals: template.
	readyBefore do: [ :process |
		self assert: (self readyProcesses includes: process) ].
	self assert: (self readyProcesses includes: outerReader).
	self assert: (self readyProcesses includes: innerReader)
]

{ #category : 'tests' }
VMFFISameThreadGILCallbacksTest >> testPendingContextOnAnotherThreadDoesNotRedirectCallback [
	| template caller readyProcess callbackContext |

	template := self installGILCallbackTemplate.
	caller := interpreter activeProcess.
	readyProcess := self createProcessFor: interpreter method priority: 2.
	interpreter currentThreadActiveGILContextBlock: [ nil ].
	callbackContext := VMCallbackContext new
		trampoline: ExitInterpreter new;
		yourself.
	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: readyProcess.
		self deny: interpreter activeProcess equals: template.
		interpreter ptExitInterpreterToCallback: callbackContext ].

	self enterCallback: callbackContext.

	self assert: interpreter activeProcess equals: caller.
	self assert: (self readyProcesses includes: readyProcess)
]
