Class {
	#name : 'VMFFIGILWorkerCalloutTest',
	#superclass : 'VMAbstractFFITest',
	#instVars : [
		'aFunctionBlock',
		'tfExternalFunction',
		'parametersArray',
		'receiverOop',
		'semaphoreIndex'
	],
	#category : 'VMMakerTests',
	#package : 'VMMakerTests'
}

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> doGILWorkerCallWithArguments: smalltalkValues ofTypes: argumentTypes [

	^ self doGILWorkerCallWithArguments: smalltalkValues ofTypes: argumentTypes returnType: interpreter libFFI void
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> doGILWorkerCallWithArguments: smalltalkValues ofTypes: argumentTypes returnType: returnType [

	aFunctionBlock := [ self fail: 'It should publish and dispatch it through the GIL path, not execute it in simulation' ].

	tfExternalFunction := self
		                      createExternalFunctionFor: aFunctionBlock
		                      withArgumentTypes: argumentTypes
		                      withReturnType: returnType.

	parametersArray := self newArrayWith: smalltalkValues.
	receiverOop := self newObjectWithSlots: 0.
	semaphoreIndex := 99.

	interpreter push: receiverOop.
	interpreter push: tfExternalFunction.
	interpreter push: parametersArray.
	interpreter push: semaphoreIndex.
	interpreter argumentCount: 4.
	interpreter primitiveGILWorkerCallout
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> doDetachableGILWorkerCallWithArguments: smalltalkValues ofTypes: argumentTypes returnType: returnType [

	aFunctionBlock := [ self fail: 'It should dispatch the detachable callout through the worker, not execute it in simulation' ].

	tfExternalFunction := self
		                      createExternalFunctionFor: aFunctionBlock
		                      withArgumentTypes: argumentTypes
		                      withReturnType: returnType.

	parametersArray := self newArrayWith: smalltalkValues.
	receiverOop := self newObjectWithSlots: 0.
	semaphoreIndex := 99.

	interpreter push: receiverOop.
	interpreter push: tfExternalFunction.
	interpreter push: parametersArray.
	interpreter push: semaphoreIndex.
	interpreter argumentCount: 4.
	interpreter primitiveDetachableGILWorkerCallout
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> publishGILEvalTaskForActiveProcess [

	| task |
	task := interpreter worker_task_new_gil_eval.
	interpreter
		publishPendingGILEvalForProcess: interpreter activeProcess
		task: task.
	self deny: interpreter failed.
	^ task
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> resumeContextSwitchSource [

	^ StackInterpreter classPool at: #CSResume
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> initializationOptions [

	^ super initializationOptions , {
		#FEATURE_THREADED_FFI . true }
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testBlockingDirectCallbackLetsInterruptedSemaphoreOwnerRun [
	self assertBlockingDirectCallbackWithInterruptedOwnerBlocking: false
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testBlockingInlineCalloutCallbackProtectsPrimitiveCaller [
	| context callbackContext caller helper template lock callbackProcess function parameters taskAddress |

	caller := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: caller withValue: 2.
	helper := self createProcessFor: interpreter method priority: 1.
	template := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: template.
	context := VMGILContext new
		attachCount: 0;
		activeCalloutDepth: 1;
		task: (LibFFIWorkerTask new type: 3; yourself);
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	callbackContext := VMCallbackContext new trampoline: ExitInterpreter new; yourself.
	lock := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: lock withValue: 0.
	interpreter interpreteBlock: [
		callbackProcess := interpreter activeProcess.
		self assert: context primitiveCalloutActive equals: 0.
		interpreter doWaitSemaphore: lock reEnterInterpreter: false.
		self assert: interpreter activeProcess equals: helper.
		self deny: (self readyProcesses includes: caller).
		self assert: (interpreter directCallbackSchedulingAllowedIn: context).
		interpreter synchronousSignal: lock.
		self assert: interpreter activeProcess equals: callbackProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].
	function := self
		createExternalFunctionFor: [
			"Model the native primitive boundary as well as its nested callback."
			self assert: context primitiveCalloutActive equals: 1.
			[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
				on: ExitInterpreter do: [ :ex | ex return ].
			self assert: interpreter activeProcess equals: caller.
			self assert: context primitiveCalloutActive equals: 1.
			123 ]
		withArgumentTypes: {}
		withReturnType: interpreter libFFI sint32.
	parameters := self newArrayWith: {}.
	receiverOop := self newObjectWithSlots: 1.
	memory storePointer: 0 ofObject: receiverOop
		withValue: (self newExternalAddress: interpreter libFFI testWorker asInteger).
	interpreter push: receiverOop; push: function; push: parameters; push: 99.
	interpreter argumentCount: 3.
	interpreter primitiveGILWorkerCallout.
	self deny: interpreter failed.
	taskAddress := interpreter stackTop.
	self assert: (memory fetchClassOf: taskAddress) equals: memory classExternalAddress.
	self assert: context primitiveCalloutActive equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testDirectCallbackLeaveDoesNotResumeBlockedInterruptedOwner [
	self assertBlockingDirectCallbackWithInterruptedOwnerBlocking: true
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> assertBlockingDirectCallbackWithInterruptedOwnerBlocking: ownerBlocks [
	| callbackContext context owner callbackTemplate callbackProcess lock otherSemaphore idleProcess |

	callbackContext := VMCallbackContext new trampoline: ExitInterpreter new; yourself.
	context := VMGILContext new
		task: (LibFFIWorkerTask new type: 3; yourself);
		attachCount: 0;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	owner := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: owner withValue: 2.
	idleProcess := self createProcessFor: interpreter method priority: 1.
	callbackTemplate := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackTemplate.
	lock := self newObjectWithSlots: 3.
	otherSemaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: lock withValue: 0.
	memory storeInteger: ExcessSignalsIndex ofObject: otherSemaphore withValue: 0.

	interpreter interpreteBlock: [
		callbackProcess := interpreter activeProcess.
		interpreter doWaitSemaphore: lock reEnterInterpreter: false.
		self assert: interpreter activeProcess equals: owner.
		self assert: (memory fetchPointer: MyListIndex ofObject: callbackProcess) equals: lock.
		interpreter synchronousSignal: lock.
		ownerBlocks
			ifTrue: [ interpreter doWaitSemaphore: otherSemaphore reEnterInterpreter: false ]
			ifFalse: [
				interpreter putToSleep: owner yieldingIf: true.
				interpreter transferTo: interpreter removeHighestPriorityRunnableProcessOrNil from: self resumeContextSwitchSource ].
		self assert: interpreter activeProcess equals: callbackProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].
	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter do: [ :ex | ex return ].
	ownerBlocks
		ifTrue: [
			self assert: interpreter activeProcess equals: idleProcess.
			self assert: (memory fetchPointer: MyListIndex ofObject: owner) equals: otherSemaphore ]
		ifFalse: [ self assert: interpreter activeProcess equals: owner ].
	self assert: context savedSuspendedProcess equals: interpreter activeProcess.
	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.
	ownerBlocks ifTrue: [
		self assert: (memory fetchPointer: MyListIndex ofObject: owner) equals: otherSemaphore ].
	self deny: (self readyProcesses includes: interpreter activeProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testBlockingNestedCallbackSchedulesOwnerOnceButNotItsAncestorCallback [
	| context outer inner owner outerProcess |

	owner := self createSuspendedProcessFor: interpreter method priority: 2.
	outerProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	outer := VMCallbackContext new
		savedCallbackProcess: outerProcess;
		savedCallbackSuspendedContext: owner;
		yourself.
	inner := VMCallbackContext new
		savedCallbackProcess: interpreter activeProcess;
		savedCallbackSuspendedContext: outerProcess;
		previousCallbackContext: outer;
		yourself.
	context := VMGILContext new activeCallbackContext: inner; yourself.
	interpreter setCurrentActiveGILContext: context.
	interpreter scheduleInterruptedDirectCallbackProcesses.
	interpreter scheduleInterruptedDirectCallbackProcesses.
	self assert: (self readyProcesses occurrencesOf: owner) equals: 1.
	self deny: (self readyProcesses includes: outerProcess).
	self assert: outer interruptedProcessWasScheduled equals: 1.
	self assert: inner interruptedProcessWasScheduled equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSavedDirectCallbackMethodIsRemappedByScavenge [
	| savedOop callbackContext context |

	savedOop := self newObjectWithSlots: 1.
	memory storePointer: 0 ofObject: savedOop withValue: memory trueObject.
	self assert: (memory isYoung: savedOop).
	callbackContext := VMCallbackContext new savedCallbackNewMethod: savedOop; yourself.
	context := VMGILContext new activeCallbackContext: callbackContext; yourself.
	interpreter setCurrentActiveGILContext: context.
	memory doScavenge: 1.
	self deny: callbackContext savedCallbackNewMethod equals: savedOop.
	self assert: (memory fetchPointer: 0 ofObject: callbackContext savedCallbackNewMethod) equals: memory trueObject
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPrimitiveGILWorkerCalloutPublishesThenServicesPendingTask [

	| task |
	self doGILWorkerCallWithArguments: {} ofTypes: {} returnType: interpreter libFFI sint32.

	self deny: interpreter failed.
	self assert: interpreter hasPendingGILHandoff.
	self assert: interpreter pendingGILContext notNil.
	self assert: interpreter pendingGILTask notNil.
	self assert: interpreter libFFI testWorker tasks isEmpty.

	interpreter servicePendingGILHandoff.

	self deny: interpreter hasPendingGILHandoff.
	self assert: interpreter pendingGILContext isNil.
	self assert: interpreter pendingGILTask isNil.
	self assert: interpreter libFFI testWorker tasks size equals: 1.

	task := interpreter libFFI testWorker tasks first.
	self assert: task type equals: 1.
	self assert: task queueHandle equals: 0.
	self assert: task callbackSemaphore equals: 0.
	self assert: task gilContext equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPrimitiveDetachableGILWorkerCalloutDispatchesDetachedTaskWithoutBorrowingInterpreter [

	| task context worker |
	self
		doDetachableGILWorkerCallWithArguments: {}
		ofTypes: {}
		returnType: interpreter libFFI sint32.

	self deny: interpreter failed.
	self deny: interpreter hasPendingGILHandoff.
	self assert: interpreter pendingGILContext isNil.
	self assert: interpreter pendingGILTask isNil.

	worker := interpreter libFFI testWorker.
	self assert: worker tasks size equals: 1.

	task := worker tasks first.
	context := task gilContext.
	self assert: task type equals: 3.
	self assert: task queueHandle notNil.
	self assert: task callbackSemaphore notNil.
	self assert: context notNil.
	self assert: interpreter currentActiveGILContext identicalTo: context.
	self assert: (interpreter gilContextDetachPolicy: context) equals: interpreter gilContextDetachPolicyImmediate.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateDetached.
	self assert: (interpreter gilContextOwnerState: context) equals: 1.
	self assert: (interpreter gilContextAttachCount: context) equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPrimitiveDetachableGILWorkerCalloutFailsWhenAlreadyAttached [

	| context |
	self publishGILEvalTaskForActiveProcess.
	context := interpreter pendingGILContext.
	interpreter setCurrentActiveGILContext: context.
	interpreter gilContextSessionState: context put: interpreter gilContextStateAttached.
	interpreter gilContextAttachCount: context put: 1.

	self
		doDetachableGILWorkerCallWithArguments: {}
		ofTypes: {}
		returnType: interpreter libFFI sint32.

	self assert: interpreter failed
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testCanIdleWaitForDetachedGILContextOnlyForWorkerOwnedDetachedSession [

	| context |
	self deny: interpreter canIdleWaitForDetachedGILContext.

	context := VMGILContext new
		sessionState: interpreter gilContextStateAttached;
		ownerState: 1;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	self deny: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextSessionState: context put: interpreter gilContextStateDetached.
	self assert: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextOwnerState: context put: 4.
	self deny: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextOwnerState: context put: 3.
	interpreter gilContextSessionState: context put: interpreter gilContextStateAttached.
	interpreter gilContextAttachCount: context put: 1.
	self assert: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextAttachCount: context put: 0.
	self deny: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextSessionState: context put: interpreter gilContextStateAttachedIdle.
	self assert: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextSessionState: context put: interpreter gilContextStateLeaving.
	self assert: interpreter canIdleWaitForDetachedGILContext.

	interpreter gilContextOwnerState: context put: 1.
	interpreter gilContextSessionState: context put: interpreter gilContextStateClosed.
	self deny: interpreter canIdleWaitForDetachedGILContext
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalDuringDirectCallbackCapturesHigherPriorityWaiterWithoutMakingItRunnable [

	| activeProcess callbackContext context semaphore waitingProcess signaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	semaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: semaphore withValue: 0.

	waitingProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter addLastLink: waitingProcess toList: semaphore.

	signaled := interpreter synchronousSignal: semaphore.

	self deny: signaled.
	self assert: context callbackRestoreProcess equals: waitingProcess.
	self assert: (interpreter isEmptyList: semaphore).
	self deny: interpreter activeProcess equals: waitingProcess.
	self deny: (self readyProcesses includes: waitingProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalDuringDirectCallbackQueuesTimerSemaphoreWithoutForcingDetach [

	| activeProcess callbackContext context timerSemaphore waitingProcess signaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	timerSemaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: timerSemaphore withValue: 0.
	memory splObj: TheTimerSemaphore put: timerSemaphore.

	waitingProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter addLastLink: waitingProcess toList: timerSemaphore.

	signaled := interpreter synchronousSignal: timerSemaphore.

	self deny: signaled.
	self assert: context callbackRestoreProcess isNil.
	self assert: (interpreter isEmptyList: timerSemaphore).
	self assert: interpreter activeProcess equals: activeProcess.
	self assert: (self readyProcesses includes: waitingProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalDuringDirectCallbackCapturesNonPreemptiveWaiterWithoutMakingItRunnable [

	| activeProcess callbackContext context semaphore waitingProcess signaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 2.

	semaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: semaphore withValue: 0.

	waitingProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter addLastLink: waitingProcess toList: semaphore.

	signaled := interpreter synchronousSignal: semaphore.

	self deny: signaled.
	self assert: context callbackRestoreProcess equals: waitingProcess.
	self assert: (interpreter isEmptyList: semaphore).
	self assert: interpreter activeProcess equals: activeProcess.
	self deny: (self readyProcesses includes: waitingProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalDuringDirectCallbackResumesWaitingCallbackProcess [

	| activeProcess callbackContext context semaphore waitingCallbackProcess signaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	activeProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	memory
		storePointer: ActiveProcessIndex
		ofObject: interpreter schedulerPointer
		withValue: activeProcess.
	memory
		storePointerUnchecked: MyListIndex
		ofObject: activeProcess
		withValue: memory nilObject.

	semaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: semaphore withValue: 0.

	waitingCallbackProcess := self createSuspendedProcessFor: interpreter method priority: 5.
	callbackContext savedCallbackProcess: waitingCallbackProcess.
	interpreter addLastLink: waitingCallbackProcess toList: semaphore.

	signaled := interpreter synchronousSignal: semaphore.

	self assert: signaled.
	self assert: context callbackRestoreProcess isNil.
	self assert: (interpreter isEmptyList: semaphore).
	self assert: interpreter activeProcess equals: waitingCallbackProcess.
	self deny: (self readyProcesses includes: waitingCallbackProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalWhileFindingRunnableProcessQueuesCallbackProcessWithoutSwitching [

	| activeProcess callbackContext context semaphore waitingCallbackProcess signaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.
	semaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: semaphore withValue: 0.
	waitingCallbackProcess := self createSuspendedProcessFor: interpreter method priority: 5.
	callbackContext savedCallbackProcess: waitingCallbackProcess.
	interpreter addLastLink: waitingCallbackProcess toList: semaphore.
	interpreter instVarNamed: 'deferContextSwitchWhileFindingRunnableProcess' put: true.

	signaled := interpreter synchronousSignal: semaphore.

	interpreter instVarNamed: 'deferContextSwitchWhileFindingRunnableProcess' put: false.
	self deny: signaled.
	self assert: interpreter activeProcess equals: activeProcess.
	self assert: (self readyProcesses includes: waitingCallbackProcess).
	self deny: context callbackRestoreProcess equals: waitingCallbackProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testIdleWaitForDetachedGILContextQueuesExpiredTimerWithoutSwitching [

	| activeProcess callbackContext context timerSemaphore timerProcess |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		attachCount: 1;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.
	timerSemaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: timerSemaphore withValue: 0.
	memory splObj: TheTimerSemaphore put: timerSemaphore.
	timerProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter addLastLink: timerProcess toList: timerSemaphore.
	interpreter instVarNamed: 'nextWakeupUsecs' put: interpreter ioUTCMicroseconds.

	interpreter idleWaitForDetachedGILContextProgress.

	self assert: interpreter activeProcess equals: activeProcess.
	self assert: (self readyProcesses includes: timerProcess).
	self assert: (interpreter instVarNamed: 'nextWakeupUsecs') equals: 0.
	self deny: (interpreter instVarNamed: 'deferContextSwitchWhileFindingRunnableProcess')
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalDuringDirectCallbackQueuesAdditionalWaitersWithoutSwitching [

	| activeProcess callbackContext context firstSemaphore secondSemaphore firstWaitingProcess secondWaitingProcess firstSignaled secondSignaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	firstSemaphore := self newObjectWithSlots: 3.
	secondSemaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: firstSemaphore withValue: 0.
	memory storeInteger: ExcessSignalsIndex ofObject: secondSemaphore withValue: 0.

	firstWaitingProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	secondWaitingProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter addLastLink: firstWaitingProcess toList: firstSemaphore.
	interpreter addLastLink: secondWaitingProcess toList: secondSemaphore.

	firstSignaled := interpreter synchronousSignal: firstSemaphore.
	secondSignaled := interpreter synchronousSignal: secondSemaphore.

	self deny: firstSignaled.
	self deny: secondSignaled.
	self assert: context callbackRestoreProcess equals: firstWaitingProcess.
	self assert: (interpreter isEmptyList: firstSemaphore).
	self assert: (interpreter isEmptyList: secondSemaphore).
	self deny: interpreter activeProcess equals: firstWaitingProcess.
	self deny: interpreter activeProcess equals: secondWaitingProcess.
	self deny: (self readyProcesses includes: firstWaitingProcess).
	self assert: (self readyProcesses includes: secondWaitingProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSynchronousSignalDuringDirectCallbackPrefersHigherPriorityAdditionalWaiter [

	| activeProcess callbackContext context firstSemaphore secondSemaphore firstWaitingProcess secondWaitingProcess firstSignaled secondSignaled |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	firstSemaphore := self newObjectWithSlots: 3.
	secondSemaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: firstSemaphore withValue: 0.
	memory storeInteger: ExcessSignalsIndex ofObject: secondSemaphore withValue: 0.

	firstWaitingProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	secondWaitingProcess := self createSuspendedProcessFor: interpreter method priority: 5.
	interpreter addLastLink: firstWaitingProcess toList: firstSemaphore.
	interpreter addLastLink: secondWaitingProcess toList: secondSemaphore.

	firstSignaled := interpreter synchronousSignal: firstSemaphore.
	secondSignaled := interpreter synchronousSignal: secondSemaphore.

	self deny: firstSignaled.
	self deny: secondSignaled.
	self assert: context callbackRestoreProcess equals: secondWaitingProcess.
	self assert: (interpreter isEmptyList: firstSemaphore).
	self assert: (interpreter isEmptyList: secondSemaphore).
	self deny: interpreter activeProcess equals: firstWaitingProcess.
	self deny: interpreter activeProcess equals: secondWaitingProcess.
	self assert: (self readyProcesses includes: firstWaitingProcess).
	self deny: (self readyProcesses includes: secondWaitingProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testResumeDuringDirectCallbackCapturesHigherPriorityProcessWithoutSwitching [

	| activeProcess callbackContext context resumedProcess wasPreempted |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	resumedProcess := self createSuspendedProcessFor: interpreter method priority: 2.

	wasPreempted := interpreter
		resume: resumedProcess
		preemptedYieldingIf: interpreter preemptionYields
		from: self resumeContextSwitchSource.

	self deny: wasPreempted.
	self assert: context callbackRestoreProcess equals: resumedProcess.
	self assert: interpreter activeProcess equals: activeProcess.
	self deny: (self readyProcesses includes: resumedProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testResumeDuringDirectCallbackPrefersHigherPriorityRestoreProcess [

	| activeProcess callbackContext context firstProcess secondProcess firstPreempted secondPreempted |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	firstProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	secondProcess := self createSuspendedProcessFor: interpreter method priority: 5.

	firstPreempted := interpreter
		resume: firstProcess
		preemptedYieldingIf: interpreter preemptionYields
		from: self resumeContextSwitchSource.
	secondPreempted := interpreter
		resume: secondProcess
		preemptedYieldingIf: interpreter preemptionYields
		from: self resumeContextSwitchSource.

	self deny: firstPreempted.
	self deny: secondPreempted.
	self assert: context callbackRestoreProcess equals: secondProcess.
	self assert: interpreter activeProcess equals: activeProcess.
	self assert: (self readyProcesses includes: firstProcess).
	self deny: (self readyProcesses includes: secondProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testResumeDuringDirectCallbackResumesWaitingCallbackProcess [

	| activeProcess callbackContext context waitingCallbackProcess wasPreempted |
	callbackContext := VMCallbackContext new.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	activeProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	memory
		storePointer: ActiveProcessIndex
		ofObject: interpreter schedulerPointer
		withValue: activeProcess.
	memory
		storePointerUnchecked: MyListIndex
		ofObject: activeProcess
		withValue: memory nilObject.

	waitingCallbackProcess := self createSuspendedProcessFor: interpreter method priority: 5.
	callbackContext savedCallbackProcess: waitingCallbackProcess.

	wasPreempted := interpreter
		resume: waitingCallbackProcess
		preemptedYieldingIf: interpreter preemptionYields
		from: self resumeContextSwitchSource.

	self assert: wasPreempted.
	self assert: context callbackRestoreProcess isNil.
	self assert: interpreter activeProcess equals: waitingCallbackProcess.
	self deny: (self readyProcesses includes: waitingCallbackProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackUsesSuspendedProcessStackAndRestoresCaller [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	context := VMGILContext new
		attachCount: 1;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.

	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self deny: interpreter activeProcess equals: callbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: oldActiveProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 1.
	self assert: callbackContext savedVMThreadId equals: #previousVMThread.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackPromotesAttachedIdleContext [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess task |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		activeCalloutDepth: 1;
		detachPolicy: interpreter gilContextDetachPolicyHybrid;
		sessionState: interpreter gilContextStateAttachedIdle;
		ownerState: 3;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.

	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: oldActiveProcess.
		self assert: (interpreter gilContextAttachCount: context) equals: 1.
		self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateAttached.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateAttachedIdle.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtExitInterpreterToDirectGILCallbackIgnoresGlobalSameThreadCalloutStack [

	| callbackContext callbackProcess context expectedRestoreProcess previousStackProcess |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	context := VMGILContext new
		attachCount: 1;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	expectedRestoreProcess := interpreter activeProcess.
	previousStackProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter pushSameThreadCalloutSuspendedProcess: previousStackProcess.

	interpreter interpreteBlock: [
		self assert: callbackContext savedCallbackSuspendedContext equals: expectedRestoreProcess.
		self assert: (memory splObj: SuspendedProcessInCallout) equals: previousStackProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: expectedRestoreProcess.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: (interpreter popSameThreadCalloutSuspendedProcess) equals: previousStackProcess.
	self assert: (memory splObj: SuspendedProcessInCallout) equals: memory nilObject
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testAttachedCallbackRejectsContextWithoutWorkerOwnership [
	| callbackContext context |

	context := VMGILContext new
		attachCount: 0;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 1;
		yourself.
	callbackContext := VMCallbackContext new activeGILContext: context; yourself.
	interpreter setCurrentActiveGILContext: context.
	interpreter interpreteBlock: [ self fail: 'Callback entered without ownership' ].

	self
		should: [ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		raise: Error
		withExceptionDo: [ :error |
			self assert: error messageText equals: 'Direct GIL callback entered without worker ownership' ].
	self assert: context activeCallbackContext isNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testDetachedCallbackWaitsForUnrelatedPendingCalloutBeforeReattach [

	| callbackContext callbackGILContext callbackTask worker pendingTask pendingContext
	  previousContext handoffSemaphore handbackSemaphore signals waits bCompleted |

	worker := interpreter libFFI testWorker.
	handoffSemaphore := 16rFEED1.
	handbackSemaphore := 16rFEED2.
	interpreter instVarNamed: 'gilHandoffSemaphore' put: handoffSemaphore.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: handbackSemaphore.
	interpreter instVarNamed: 'gilOwnerState' put: 1.

	callbackTask := LibFFIWorkerTask new
		type: 3;
		gilWorker: worker;
		queueHandle: handoffSemaphore;
		callbackSemaphore: handbackSemaphore;
		yourself.
	callbackGILContext := VMGILContext new
		task: callbackTask;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		handoffState: 3;
		yourself.
	callbackTask gilContext: callbackGILContext.
	callbackContext := VMCallbackContext new
		activeGILContext: callbackGILContext;
		trampoline: ExitInterpreter new;
		yourself.

	"Model a native publication: calloc leaves the context all zero until the
	 VM reaches its safe point."
	pendingTask := LibFFIWorkerTask new
		type: 1;
		gilWorker: worker;
		semaphoreIndex: 99;
		yourself.
	pendingContext := VMGILContext new
		task: pendingTask;
		attachCount: 0;
		sessionState: 0;
		ownerState: 0;
		handoffState: 0;
		yourself.
	pendingTask gilContext: pendingContext.
	worker dispatchBehavior: [ :aTask |
		interpreter
			gilContextSessionState: aTask gilContext
			put: interpreter gilContextStateClosed.
		interpreter gilContextOwnerState: aTask gilContext put: 4 ].

	previousContext := VMGILContext new.
	interpreter setCurrentActiveGILContext: previousContext.
	interpreter publishPendingGILHandoffTask: pendingTask context: pendingContext.

	signals := 0.
	waits := 0.
	bCompleted := false.
	interpreter platformSemaphoreSignalBlock: [ :semaphore |
		self assert: semaphore equals: handoffSemaphore.
		signals := signals + 1 ].
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		self assert: semaphore equals: handbackSemaphore.
		waits := waits + 1.
		interpreter
			gilContextSessionState: pendingContext
			put: interpreter gilContextStateClosed.
		interpreter gilContextOwnerState: pendingContext put: 4 ].
	interpreter waitForPendingGILHandoffProgressBlock: [
		self assert: interpreter hasPendingGILHandoff.
		self assert: interpreter pendingGILContext identicalTo: pendingContext.
		self assert: (interpreter gilReattachRequestStateFor: callbackGILContext) equals: 2.
		self deny: (interpreter gilContextOwnerState: callbackGILContext) = 3.

		"B must complete, including its acknowledgment, before A is admitted."
		interpreter servicePendingGILHandoff.
		self deny: interpreter hasPendingGILHandoff.
		self assert: interpreter pendingGILContext isNil.
		self assert: pendingContext handoffState equals: 3.
		self assert: signals equals: 2.
		bCompleted := true.

		interpreter setCurrentActiveGILContext: callbackGILContext.
		interpreter grantGILReattachRequestForSimulation: callbackGILContext ].

	interpreter interpreteBlock: [
		self assert: bCompleted.
		self assert: (interpreter gilContextSessionState: callbackGILContext)
			equals: interpreter gilContextStateAttached.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].
	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: bCompleted.
	self assert: signals = 2 description: 'B grant and acknowledgment; A must not consume the ack'.
	self assert: waits equals: 1.
	self assert: (interpreter gilContextAttachCount: callbackGILContext) equals: 0.
	self assert: (interpreter gilContextSessionState: callbackGILContext)
		equals: interpreter gilContextStateLeaving.
	self assert: (interpreter gilContextOwnerState: callbackGILContext) equals: 3.
	self assert: (interpreter gilReattachRequestStateFor: callbackGILContext) equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testDetachedCallbackWithBorrowedOwnerStateStillWaitsForPendingCallout [

	| callbackContext callbackGILContext callbackTask mainWorker pendingWorker pendingTask
	  pendingContext previousContext handoffSemaphore handbackSemaphore signals gotGrant |

	mainWorker := interpreter libFFI testWorker.
	pendingWorker := LibFFITestWorker new.
	handoffSemaphore := 16rFEED1.
	handbackSemaphore := 16rFEED2.
	interpreter instVarNamed: 'gilHandoffSemaphore' put: handoffSemaphore.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: handbackSemaphore.
	"Model a borrowed handoff owned by another OS thread. The old entry path
	 treated this global state as permission to attach the callback directly."
	interpreter instVarNamed: 'gilOwnerState' put: 2.

	callbackTask := LibFFIWorkerTask new
		type: 3;
		gilWorker: mainWorker;
		queueHandle: handoffSemaphore;
		callbackSemaphore: handbackSemaphore;
		yourself.
	callbackGILContext := VMGILContext new
		task: callbackTask;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		handoffState: 3;
		yourself.
	callbackTask gilContext: callbackGILContext.
	callbackContext := VMCallbackContext new
		activeGILContext: callbackGILContext;
		trampoline: ExitInterpreter new;
		yourself.

	pendingTask := LibFFIWorkerTask new
		type: 1;
		gilWorker: pendingWorker;
		semaphoreIndex: 99;
		yourself.
	pendingContext := VMGILContext new
		task: pendingTask;
		attachCount: 0;
		sessionState: 0;
		ownerState: 0;
		handoffState: 0;
		yourself.
	pendingTask gilContext: pendingContext.
	pendingWorker dispatchBehavior: [ :aTask |
		interpreter
			gilContextSessionState: aTask gilContext
			put: interpreter gilContextStateClosed.
		interpreter gilContextOwnerState: aTask gilContext put: 4 ].

	previousContext := VMGILContext new.
	interpreter setCurrentActiveGILContext: previousContext.
	interpreter publishPendingGILHandoffTask: pendingTask context: pendingContext.

	signals := 0.
	gotGrant := false.
	interpreter platformSemaphoreSignalBlock: [ :semaphore |
		self assert: semaphore equals: handoffSemaphore.
		signals := signals + 1 ].
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		self assert: semaphore equals: handbackSemaphore.
		interpreter
			gilContextSessionState: pendingContext
			put: interpreter gilContextStateClosed.
		interpreter gilContextOwnerState: pendingContext put: 4 ].
	interpreter waitForPendingGILHandoffProgressBlock: [
		self assert: interpreter hasPendingGILHandoff.
		self assert: (interpreter instVarNamed: 'gilOwnerState') equals: 2.
		self assert: (interpreter gilReattachRequestStateFor: callbackGILContext) equals: 2.
		self deny: (interpreter gilContextOwnerState: callbackGILContext) = 3.

		"The borrowed handoff finishes on its own thread; only then may the VM
		 service the publication and admit the callback."
		interpreter instVarNamed: 'gilOwnerState' put: 1.
		interpreter servicePendingGILHandoff.
		self deny: interpreter hasPendingGILHandoff.
		self assert: signals = 2.
		gotGrant := true.
		interpreter setCurrentActiveGILContext: callbackGILContext.
		interpreter grantGILReattachRequestForSimulation: callbackGILContext ].

	interpreter interpreteBlock: [
		self assert: gotGrant.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].
	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: gotGrant.
	self assert: signals = 2 description: 'The callback must not attach while the borrowed handoff is pending'.
	self assert: (interpreter gilContextAttachCount: callbackGILContext) equals: 0.
	self assert: (interpreter gilContextOwnerState: callbackGILContext) equals: 3.
	self assert: (interpreter gilReattachRequestStateFor: callbackGILContext) equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testDetachedCallbackGrantsWithoutPendingHandoff [

	| callbackContext callbackGILContext callbackTask previousContext signals gotGrant |
	callbackTask := LibFFIWorkerTask new
		type: 3;
		gilWorker: interpreter libFFI testWorker;
		queueHandle: 16rFEED1;
		callbackSemaphore: 16rFEED2;
		yourself.
	callbackGILContext := VMGILContext new
		task: callbackTask;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		handoffState: 3;
		yourself.
	callbackTask gilContext: callbackGILContext.
	callbackContext := VMCallbackContext new
		activeGILContext: callbackGILContext;
		trampoline: ExitInterpreter new;
		yourself.
	previousContext := VMGILContext new.
	interpreter setCurrentActiveGILContext: previousContext.
	interpreter instVarNamed: 'gilOwnerState' put: 1.
	signals := 0.
	gotGrant := false.
	interpreter platformSemaphoreSignalBlock: [ :semaphore |
		signals := signals + 1 ].
	interpreter waitForPendingGILHandoffProgressBlock: [
		self deny: interpreter hasPendingGILHandoff.
		self assert: (interpreter gilReattachRequestStateFor: callbackGILContext) equals: 2.
		self assert: interpreter currentActiveGILContext identicalTo: previousContext.
		gotGrant := true.
		interpreter setCurrentActiveGILContext: callbackGILContext.
		interpreter grantGILReattachRequestForSimulation: callbackGILContext ].
	interpreter interpreteBlock: [
		self assert: gotGrant.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].
	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: gotGrant.
	self assert: signals equals: 0.
	self assert: (interpreter gilContextAttachCount: callbackGILContext) equals: 0.
	self assert: (interpreter gilContextOwnerState: callbackGILContext) equals: 3.
	self assert: (interpreter gilReattachRequestStateFor: callbackGILContext) equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testDetachedCallbackDoesNotChangeActiveContextBeforeHandoff [
	| callbackContext context previousContext task template waited |

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 16rFEED1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	callbackContext := VMCallbackContext new
		activeGILContext: context;
		trampoline: ExitInterpreter new;
		yourself.
	previousContext := VMGILContext new.
	interpreter setCurrentActiveGILContext: previousContext.
	template := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: template.
	waited := false.
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		self assert: semaphore equals: 16rFEED1.
		"The other OS thread is still interpreting until it grants this request."
		self assert: interpreter currentActiveGILContext identicalTo: previousContext.
		self assert: callbackContext previousGILContext isNil.
		waited := true.
		"That thread may finish/release its previous context before handoff."
		interpreter setCurrentActiveGILContext: context.
		context ownerState: 2; handoffState: 2 ].
	interpreter interpreteBlock: [
		self assert: waited.
		self assert: interpreter currentActiveGILContext identicalTo: context.
		self assert: callbackContext previousGILContext identicalTo: context.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: waited.
	self assert: interpreter currentActiveGILContext identicalTo: context
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackFirstAttachRestoresCallerAfterReattach [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess task |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.
	context savedSuspendedProcess: oldActiveProcess.
	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self deny: interpreter activeProcess equals: callbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: oldActiveProcess.
		self assert: (interpreter gilContextAttachCount: context) equals: 1.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 0.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateLeaving.
	self assert: (interpreter gilContextOwnerState: context) equals: 3.
	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.
	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: callbackContext savedVMThreadId equals: #previousVMThread.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackFirstAttachRestoresProcessActiveAtCallbackEntry [

	| callbackContext callbackProcess context entryProcess interruptedProcess runnableProcess task |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	entryProcess := interpreter activeProcess.
	interruptedProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	self deny: interruptedProcess equals: entryProcess.
	context savedSuspendedProcess: interruptedProcess.

	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: entryProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: entryProcess.
	self deny: interpreter activeProcess equals: interruptedProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 0.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateLeaving.
	self assert: (interpreter gilContextOwnerState: context) equals: 3.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtExitInterpreterToDirectGILCallbackParksDetachedCallbackProcessAndLeavesRestoreTargetForVMThread [

	| callbackContext callbackTemplate context restoreProcess restoreSuspendedContext runnableProcess task parkedCallbackProcess |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackTemplate := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackTemplate.

	restoreProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	restoreSuspendedContext := self
		newSmallContextReceiver: memory falseObject
		method: interpreter method
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	memory
		storePointer: SuspendedContextIndex
		ofObject: restoreProcess
		withValue: restoreSuspendedContext.
	context savedSuspendedProcess: restoreProcess.

	interpreter interpreteBlock: [
		parkedCallbackProcess := interpreter activeProcess.
		self deny: parkedCallbackProcess equals: callbackTemplate.
		self assert: callbackContext savedCallbackSuspendedContext isNotNil.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self deny: interpreter activeProcess equals: restoreProcess.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: restoreProcess)
		equals: restoreSuspendedContext.
	self
		deny: (memory fetchPointer: SuspendedContextIndex ofObject: parkedCallbackProcess)
			equals: memory nilObject.

	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.

	self assert: interpreter activeProcess equals: restoreProcess.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: restoreProcess)
		equals: memory nilObject.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackClonesCallbackProcessAcrossDetachedCallbacks [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess task callbackProcesses |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.
	callbackProcesses := OrderedCollection new.
	oldActiveProcess := interpreter activeProcess.
	context savedSuspendedProcess: oldActiveProcess.

	2 timesRepeat: [
		interpreter interpreteBlock: [
			self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
			self deny: interpreter activeProcess equals: callbackProcess.
			self assert: callbackContext savedCallbackSuspendedContext equals: oldActiveProcess.
			callbackProcesses add: interpreter activeProcess.
			interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

		[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
			on: ExitInterpreter
			do: [ :ex | ex return ].

		self assert: interpreter activeProcess equals: oldActiveProcess.
		self assert: (interpreter gilContextAttachCount: context) equals: 0.
		self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateLeaving.
		self assert: (interpreter gilContextOwnerState: context) equals: 3.
		interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.
		self assert: interpreter activeProcess equals: oldActiveProcess.
		self assert: callbackContext savedCallbackSuspendedContext isNil.
		interpreter clearPublishedGILHandoff.
		interpreter gilContextSessionState: context put: interpreter gilContextStateDetached ].

	self assert: callbackProcesses size equals: 2.
	self deny: callbackProcesses first equals: callbackProcess.
	self deny: callbackProcesses second equals: callbackProcess.
	self deny: callbackProcesses first equals: callbackProcesses second.
	self assert: (interpreter gilContextDirectCallbackCount: context) equals: 2.
	self assert: (interpreter gilContextDirectCallbackTopLevelCount: context) equals: 2.
	self assert: (interpreter gilContextDirectCallbackReattachCount: context) equals: 2.
	self assert: (interpreter gilContextDirectCallbackCloneCount: context) equals: 2.
	self assert: (interpreter gilContextDirectCallbackMaxAttachCount: context) equals: 1.
	self assert: (interpreter gilContextDirectCallbackSchedulerEscapeCount: context) equals: 0.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackClonesNestedCallbackProcessDuringFirstAttachFromDetached [

	| outerCallbackContext innerCallbackContext callbackProcess context oldActiveProcess runnableProcess task outerCallbackProcess innerCallbackProcess |

	outerCallbackContext := VMCallbackContext new.
	outerCallbackContext trampoline: ExitInterpreter new.
	innerCallbackContext := VMCallbackContext new.
	innerCallbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.
	context savedSuspendedProcess: oldActiveProcess.

		interpreter interpreteBlock: [
			outerCallbackProcess := interpreter activeProcess.
			self assert: interpreter activeProcess equals: outerCallbackContext savedCallbackProcess.
			self deny: outerCallbackProcess equals: callbackProcess.
			self assert: outerCallbackContext savedCallbackSuspendedContext equals: oldActiveProcess.
			self assert: (interpreter gilContextAttachCount: context) equals: 1.

			interpreter interpreteBlock: [
				innerCallbackProcess := interpreter activeProcess.
				self assert: innerCallbackProcess equals: innerCallbackContext savedCallbackProcess.
				self deny: innerCallbackProcess equals: outerCallbackProcess.
				self deny: innerCallbackProcess equals: callbackProcess.
				self assert: innerCallbackContext savedCallbackSuspendedContext equals: outerCallbackProcess.
				self assert: (interpreter gilContextAttachCount: context) equals: 2.
				interpreter ptExitInterpreterToDirectGILCallback: innerCallbackContext ].

		[ interpreter ptEnterInterpreterFromDirectGILCallback: innerCallbackContext ]
			on: ExitInterpreter
			do: [ :ex | ex return ].

			self assert: interpreter activeProcess equals: outerCallbackProcess.
			self assert: outerCallbackContext savedCallbackSuspendedContext equals: oldActiveProcess.
			self assert: (interpreter gilContextAttachCount: context) equals: 1.
			interpreter ptExitInterpreterToDirectGILCallback: outerCallbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: outerCallbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 0.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateLeaving.
	self assert: (interpreter gilContextOwnerState: context) equals: 3.
	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.
	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: outerCallbackContext savedCallbackProcess isNil.
	self assert: innerCallbackContext savedCallbackProcess isNil.
	self assert: outerCallbackContext savedCallbackSuspendedContext isNil.
	self assert: innerCallbackContext savedCallbackSuspendedContext isNil.
	self deny: innerCallbackProcess equals: outerCallbackProcess.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackClonesCallbackProcessForNestedCallbacks [

	| callbackContext callbackProcess context outerCallbackProcess runnableProcess callbackClone usedStackPagesBefore |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	context := VMGILContext new
		attachCount: 1;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	outerCallbackProcess := interpreter activeProcess.
	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.
	usedStackPagesBefore := interpreter stackPages pages count: [ :aPage | aPage isFree not ].

	interpreter interpreteBlock: [
		callbackClone := callbackContext savedCallbackProcess.
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self deny: interpreter activeProcess equals: outerCallbackProcess.
		self deny: interpreter activeProcess equals: callbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: outerCallbackProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: outerCallbackProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 1.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: callbackClone)
		equals: memory nilObject.
	self
		assert: (interpreter stackPages pages count: [ :aPage | aPage isFree not ])
		equals: usedStackPagesBefore.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackClonesNestedCallbackProcessWithoutRunnableProcess [

	| callbackContext callbackProcess context outerCallbackProcess |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	context := VMGILContext new
		attachCount: 1;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	outerCallbackProcess := interpreter activeProcess.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self deny: interpreter activeProcess equals: outerCallbackProcess.
		self deny: interpreter activeProcess equals: callbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: outerCallbackProcess.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: outerCallbackProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 1.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtEnterInterpreterFromDirectGILCallbackClonesCallbackProcessDuringActiveCallout [

	| callbackContext callbackProcess context outerCallbackProcess runnableProcess |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	context := VMGILContext new
		attachCount: 1;
		activeCalloutDepth: 1;
		sessionState: interpreter gilContextStateAttached;
		ownerState: 3;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	outerCallbackProcess := interpreter activeProcess.
	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	interpreter interpreteBlock: [
		self assert: interpreter activeProcess equals: callbackContext savedCallbackProcess.
		self deny: interpreter activeProcess equals: outerCallbackProcess.
		self deny: interpreter activeProcess equals: callbackProcess.
		self assert: callbackContext savedCallbackSuspendedContext equals: outerCallbackProcess.
		self assert: (interpreter gilContextAttachCount: context) equals: 2.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: outerCallbackProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 1.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtExitInterpreterToDirectGILCallbackKeepsActiveCalloutContextAttachedIdleBeforeWorkerDetach [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess task |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		activeCalloutDepth: 1;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.
	context savedSuspendedProcess: oldActiveProcess.
	interpreter interpreteBlock: [
		self assert: (interpreter gilContextAttachCount: context) equals: 1.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 0.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateAttachedIdle.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtExitInterpreterToDirectGILCallbackKeepsHybridContextAttachedWhenNoVMHandoffIsWaiting [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess task |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		activeCalloutDepth: 1;
		detachPolicy: interpreter gilContextDetachPolicyHybrid;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.
	context savedSuspendedProcess: oldActiveProcess.
	interpreter interpreteBlock: [
		self assert: (interpreter gilContextAttachCount: context) equals: 1.
		context handoffState: 3.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 0.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateAttachedIdle.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testPtExitInterpreterToDirectGILCallbackKeepsHybridContextAttachedWhenVMHandoffIsWaiting [

	| callbackContext callbackProcess context oldActiveProcess runnableProcess task |

	callbackContext := VMCallbackContext new.
	callbackContext trampoline: ExitInterpreter new.

	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		activeCalloutDepth: 1;
		detachPolicy: interpreter gilContextDetachPolicyHybrid;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.

	runnableProcess := self createProcessFor: interpreter method priority: 1.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	oldActiveProcess := interpreter activeProcess.
	context savedSuspendedProcess: oldActiveProcess.
	interpreter interpreteBlock: [
		self assert: (interpreter gilContextAttachCount: context) equals: 1.
		context handoffState: 2.
		interpreter ptExitInterpreterToDirectGILCallback: callbackContext ].

	[ interpreter ptEnterInterpreterFromDirectGILCallback: callbackContext ]
		on: ExitInterpreter
		do: [ :ex | ex return ].

	self assert: interpreter activeProcess equals: oldActiveProcess.
	self assert: (interpreter gilContextAttachCount: context) equals: 0.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateAttachedIdle.
	self assert: callbackContext savedCallbackProcess isNil.
	self assert: callbackContext savedCallbackSuspendedContext isNil.
	self assert: runnableProcess isNotNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testCleanupDirectCallbackProcessAfterLeaveRemovesQueuedCallbackProcess [

	| callbackProcess |

	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter putToSleep: callbackProcess yieldingIf: false.

	self assert: (self readyProcesses includes: callbackProcess).

	interpreter cleanupDirectCallbackProcessAfterLeave: callbackProcess.

	self deny: (self readyProcesses includes: callbackProcess).
	self
		assert: (memory fetchPointer: NextLinkIndex ofObject: callbackProcess)
		equals: memory nilObject.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: callbackProcess)
		equals: memory nilObject.
	self
		assert: (memory fetchPointer: MyListIndex ofObject: callbackProcess)
		equals: memory nilObject
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testFreshDirectCallbackProcessDoesNotReuseLinkedRetainedProcess [

	| callbackTemplate context retainedProcess freshProcess suspendedContext |

	callbackTemplate := self createSuspendedProcessFor: interpreter method priority: 1.
	retainedProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackTemplate.
	context := VMGILContext new
		attachCount: 1;
		retainedDirectCallbackProcess: retainedProcess;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	interpreter putToSleep: retainedProcess yieldingIf: false.

	self assert: (self readyProcesses includes: retainedProcess).

	freshProcess := interpreter freshDirectCallbackProcess.

	self deny: freshProcess equals: retainedProcess.
	self assert: (self readyProcesses includes: retainedProcess).
	self assert: context retainedDirectCallbackProcess equals: freshProcess.
	self
		assert: (memory fetchPointer: MyListIndex ofObject: freshProcess)
		equals: memory nilObject.
	suspendedContext := memory
		fetchPointer: SuspendedContextIndex
		ofObject: freshProcess.
	self assert: (interpreter isLiveContext: suspendedContext)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testStableSuspendedContextOfProcessDivorcesMarriedCallbackProcessContext [

	| callbackProcess page suspendedContext |

	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	suspendedContext := memory
		fetchPointer: SuspendedContextIndex
		ofObject: callbackProcess.

	interpreter marryContextInNewStackPageAndInitializeInterpreterRegisters: suspendedContext.
	page := interpreter stackPages stackPageFor:
		(interpreter frameOfMarriedContext: suspendedContext).

	self assert: (interpreter isStillMarriedContext: suspendedContext).
	self
		assert: (interpreter stableSuspendedContextOfProcess: callbackProcess)
		equals: suspendedContext.
	self assert: (interpreter isSingleContext: suspendedContext).
	self assert: (interpreter stackPages isFree: page)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSnapshotSuspendedContextOfProcessClonesContextChain [

	| callbackProcess suspendedContext senderContext snapshot snapshotSender |

	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	suspendedContext := memory
		fetchPointer: SuspendedContextIndex
		ofObject: callbackProcess.
	senderContext := self
		newSmallContextReceiver: memory trueObject
		method: interpreter method
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	memory
		storePointer: SenderIndex
		ofObject: suspendedContext
		withValue: senderContext.

	snapshot := interpreter snapshotSuspendedContextOfProcess: callbackProcess.
	snapshotSender := memory fetchPointer: SenderIndex ofObject: snapshot.

	self deny: snapshot equals: suspendedContext.
	self deny: snapshotSender equals: senderContext.
	self assert: (memory fetchPointer: ReceiverIndex ofObject: snapshot) equals: memory nilObject.
	self assert: (memory fetchPointer: ReceiverIndex ofObject: snapshotSender) equals: memory trueObject.

	memory
		storePointer: ReceiverIndex
		ofObject: suspendedContext
		withValue: memory falseObject.
	memory
		storePointer: SenderIndex
		ofObject: suspendedContext
		withValue: memory nilObject.
	memory
		storePointer: ReceiverIndex
		ofObject: senderContext
		withValue: memory nilObject.

	self assert: (memory fetchPointer: ReceiverIndex ofObject: snapshot) equals: memory nilObject.
	self assert: (memory fetchPointer: ReceiverIndex ofObject: snapshotSender) equals: memory trueObject.
	self assert: (memory fetchPointer: SenderIndex ofObject: snapshot) equals: snapshotSender
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testSnapshotSuspendedContextOfProcessClonesFramePointerSender [

	| callbackProcess suspendedContext senderContext senderFrame snapshot snapshotSender |

	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	suspendedContext := memory
		fetchPointer: SuspendedContextIndex
		ofObject: callbackProcess.
	senderContext := self
		newSmallContextReceiver: memory trueObject
		method: interpreter method
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	interpreter marryContextInNewStackPageAndInitializeInterpreterRegisters: senderContext.
	senderFrame := interpreter frameOfMarriedContext: senderContext.
	memory
		storePointer: SenderIndex
		ofObject: suspendedContext
		withValue: (interpreter withSmallIntegerTags: senderFrame).

	snapshot := interpreter snapshotSuspendedContextOfProcess: callbackProcess.
	snapshotSender := memory fetchPointer: SenderIndex ofObject: snapshot.

	self deny: snapshot equals: suspendedContext.
	self deny: snapshotSender equals: senderContext.
	self assert: (memory isContext: snapshotSender).
	self assert: (memory fetchPointer: ReceiverIndex ofObject: snapshotSender) equals: memory trueObject
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckRunsTimerQueuedDuringDetachedCallbackHandback [

	self assertEventCheckRunsQueuedTimerWithRestoreWaiter: false
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckRunsQueuedTimerBeforeLowerPriorityCallbackRestoreWaiter [

	self assertEventCheckRunsQueuedTimerWithRestoreWaiter: true
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> assertEventCheckRunsQueuedTimerWithRestoreWaiter: withRestoreWaiter [

	| task context activeProcess timerSemaphore timerProcess switched timerSignaled restoreProcess |
	interpreter instVarNamed: 'gilHandoffSemaphore' put: 16rFEED1.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: 16rFEED2.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.
	timerSemaphore := self newObjectWithSlots: 3.
	memory storeInteger: ExcessSignalsIndex ofObject: timerSemaphore withValue: 0.
	memory splObj: TheTimerSemaphore put: timerSemaphore.
	timerProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter addLastLink: timerProcess toList: timerSemaphore.
	withRestoreWaiter ifTrue: [
		restoreProcess := self createSuspendedProcessFor: interpreter method priority: 1 ].
	task := LibFFIWorkerTask new
		type: 3;
		gilWorker: interpreter libFFI testWorker;
		yourself.
	context := VMGILContext new
		task: task;
		savedSuspendedProcess: activeProcess;
		attachCount: 0;
		sessionState: interpreter gilContextStateReattachRequested;
		ownerState: 1;
		handoffState: 1;
		yourself.
	task gilContext: context.
	timerSignaled := false.
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		context activeCallbackContext: VMCallbackContext new.
		self deny: (interpreter synchronousSignal: timerSemaphore).
		self assert: interpreter activeProcess equals: activeProcess.
		self assert: context callbackRestoreProcess isNil.
		self assert: (self readyProcesses includes: timerProcess).
		timerSignaled := true.
		withRestoreWaiter ifTrue: [ context callbackRestoreProcess: restoreProcess ].
		context
			activeCallbackContext: nil;
			sessionState: interpreter gilContextStateDetached;
			ownerState: 1 ].
	interpreter publishPendingGILHandoffTask: task context: context.
	interpreter instVarNamed: 'profileProcess' put: memory nilObject.
	interpreter instVarNamed: 'nextProfileTick' put: 0.
	"The fixture retains raw oops in host-side blocks, outside the simulated roots."
	memory needGCFlag: 0.

	switched := interpreter checkForEventsMayContextSwitch: true.

	self assert: timerSignaled description: 'The simulated callback must signal the timer'.
	self assert: switched description: 'The event check must report the timer preemption'.
	self assert: interpreter activeProcess equals: timerProcess.
	self deny: (self readyProcesses includes: timerProcess).
	self assert: (self readyProcesses includes: activeProcess).
	withRestoreWaiter ifTrue: [ self assert: (self readyProcesses includes: restoreProcess) ].
	self deny: interpreter hasPendingGILHandoff
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> prepareDetachedGILEventCheck [

	| context |
	context := VMGILContext new
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		attachCount: 0;
		yourself.
	interpreter setCurrentActiveGILContext: context.
	interpreter instVarNamed: 'gilOwnerState' put: 1.
	interpreter instVarNamed: 'profileProcess' put: memory nilObject.
	interpreter instVarNamed: 'nextProfileTick' put: 0.
	memory storeInteger: PriorityIndex ofObject: interpreter activeProcess withValue: 1.
	memory needGCFlag: 0.
	^ context
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckRespectsMayContextSwitchBeforeReschedulingDeferredGILWork [

	| activeProcess readyProcess |
	self prepareDetachedGILEventCheck.
	activeProcess := interpreter activeProcess.
	readyProcess := self createProcessFor: interpreter method priority: 2.

	self deny: (interpreter checkForEventsMayContextSwitch: false).
	self assert: interpreter activeProcess equals: activeProcess.
	self assert: (interpreter checkForEventsMayContextSwitch: true).
	self assert: interpreter activeProcess equals: readyProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckDoesNotRescheduleDeferredGILWorkWhileCallbackIsAttached [

	| context activeProcess readyProcess |
	context := self prepareDetachedGILEventCheck.
	activeProcess := interpreter activeProcess.
	readyProcess := self createProcessFor: interpreter method priority: 2.
	{
		[ context sessionState: interpreter gilContextStateAttached ].
		[ interpreter instVarNamed: 'gilOwnerState' put: 2 ].
		[ context attachCount: 1 ].
		[ context activeCallbackContext: VMCallbackContext new ]
	} do: [ :makeUnsafe |
		context sessionState: interpreter gilContextStateDetached;
			attachCount: 0; activeCallbackContext: nil.
		interpreter instVarNamed: 'gilOwnerState' put: 1.
		makeUnsafe value.
		self deny: (interpreter checkForEventsMayContextSwitch: true).
		self assert: interpreter activeProcess equals: activeProcess.
		self assert: (self readyProcesses includes: readyProcess) ]
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckDoesNotRescheduleEqualOrLowerPriorityGILWork [

	| activeProcess readyProcess |
	self prepareDetachedGILEventCheck.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 2.
	self deny: (interpreter checkForEventsMayContextSwitch: true).
	readyProcess := self createProcessFor: interpreter method priority: 2.
	self deny: (interpreter checkForEventsMayContextSwitch: true).
	self assert: interpreter activeProcess equals: activeProcess.
	self assert: (self readyProcesses includes: readyProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckDoesNotRescheduleWithoutGILContext [

	| activeProcess |
	self prepareDetachedGILEventCheck.
	interpreter setCurrentActiveGILContext: nil.
	activeProcess := interpreter activeProcess.
	self createProcessFor: interpreter method priority: 2.
	self deny: (interpreter checkForEventsMayContextSwitch: true).
	self assert: interpreter activeProcess equals: activeProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testEventCheckHandlesEmptyReadyQueuesAfterGILHandback [

	| activeProcess |
	self prepareDetachedGILEventCheck.
	activeProcess := interpreter activeProcess.
	self readyProcesses do: [ :process | interpreter removeProcessFromListIfLinked: process ].
	self deny: (interpreter checkForEventsMayContextSwitch: true).
	self assert: interpreter activeProcess equals: activeProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffReceivesCallbackHandbackBeforeWaiting [

	self assertDetachedCallbackHandbackBeforeWait: true
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testClosedGILCalloutAcknowledgesHandbackAfterClearingPublishedContext [
	self assertClosedGILHandoffAcknowledgementForTaskType: 1
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testClosedGILEvalAcknowledgesHandbackAfterClearingPublishedContext [
	self assertClosedGILHandoffAcknowledgementForTaskType: 2
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> assertClosedGILHandoffAcknowledgementForTaskType: taskType [
	| task context signals waited |

	interpreter instVarNamed: 'gilHandoffSemaphore' put: 16rFEED1.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: 16rFEED2.
	task := LibFFIWorkerTask new
		type: taskType;
		gilWorker: interpreter libFFI testWorker;
		yourself.
	context := VMGILContext new
		task: task;
		ownerState: 1;
		sessionState: interpreter gilContextStatePrepared;
		handoffState: 0;
		yourself.
	task gilContext: context.
	interpreter registerGILContext: context.
	signals := 0.
	waited := false.
	interpreter platformSemaphoreSignalBlock: [ :semaphore |
		self assert: semaphore equals: 16rFEED1.
		signals := signals + 1.
		signals = 1
			ifTrue: [
				self deny: waited.
				self assert: interpreter currentActiveGILContext identicalTo: context.
				self assert: interpreter hasPendingGILHandoff ]
			ifFalse: [
				self assert: waited.
				self deny: interpreter hasPendingGILHandoff.
				self assert: interpreter pendingGILContext isNil.
				self assert: interpreter currentActiveGILContext isNil.
				self assert: (interpreter instVarNamed: 'gilRegisteredContexts') isNil.
				self assert: (interpreter instVarNamed: 'gilOwnerState') equals: 1.
				self assert: task queueHandle equals: 0.
				self assert: task callbackSemaphore equals: 0.
				self assert: task gilContext equals: 0.
				self assert: task gilWorker equals: 0 ] ].
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		self assert: semaphore equals: 16rFEED2.
		self assert: signals equals: 1.
		waited := true.
		context sessionState: interpreter gilContextStateClosed; ownerState: 4 ].
	interpreter publishPendingGILHandoffTask: task context: context.

	self deny: interpreter servicePendingGILHandoff.

	self assert: waited.
	self assert: signals equals: 2
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffReportsBorrowedProcessSwitch [

	self assertBorrowedHandoffSwitches: true returningToOriginal: false
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffReportsBorrowedRoundTripSwitch [

	self assertBorrowedHandoffSwitches: true returningToOriginal: true
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffWithoutTransfersReportsNoSwitch [

	self assertBorrowedHandoffSwitches: false returningToOriginal: true
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> assertBorrowedHandoffSwitches: switches returningToOriginal: returnToOriginal [
	| task context original continuation switched |

	original := interpreter activeProcess.
	continuation := self createSuspendedProcessFor: interpreter method priority: 2.
	interpreter instVarNamed: 'gilHandoffSemaphore' put: 16rFEED1.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: 16rFEED2.
	task := LibFFIWorkerTask new type: 3; yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		savedSuspendedProcess: original;
		sessionState: interpreter gilContextStateReattachRequested;
		ownerState: 1;
		handoffState: 1;
		yourself.
	task gilContext: context.
	interpreter platformSemaphoreSignalBlock: [ :semaphore |
		self assert: semaphore equals: 16rFEED1 ].
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		self assert: semaphore equals: 16rFEED2.
		switches ifTrue: [
			interpreter transferTo: continuation from: self resumeContextSwitchSource.
			returnToOriginal ifTrue: [
				interpreter transferTo: original from: self resumeContextSwitchSource ] ].
		context
			savedSuspendedProcess: interpreter activeProcess;
			sessionState: interpreter gilContextStateDetached;
			ownerState: 1 ].
	interpreter publishPendingGILHandoffTask: task context: context.

	switched := interpreter servicePendingGILHandoff.

	self assert: switched equals: switches.
	self assert: interpreter activeProcess equals: ((switches and: [ returnToOriginal not ])
		ifTrue: [ continuation ] ifFalse: [ original ]).
	self deny: interpreter hasPendingGILHandoff.
	self assert: context handoffState equals: 3
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffReceivesCallbackHandbackWhileWaiting [

	self assertDetachedCallbackHandbackBeforeWait: false
]

{ #category : 'helpers' }
VMFFIGILWorkerCalloutTest >> assertDetachedCallbackHandbackBeforeWait: completeBeforeWait [

	| task context handoffSemaphore handbackSemaphore handbackSignals waits completeCallback |
	handoffSemaphore := 16rFEED1.
	handbackSemaphore := 16rFEED2.
	interpreter instVarNamed: 'gilHandoffSemaphore' put: handoffSemaphore.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: handbackSemaphore.
	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: handoffSemaphore;
		callbackSemaphore: handbackSemaphore;
		gilWorker: interpreter libFFI testWorker;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		savedSuspendedProcess: interpreter activeProcess;
		yourself.
	task gilContext: context.
	handbackSignals := 0.
	waits := 0.
	completeCallback := [
		"Model worker_detach_direct_gil_callback_if_idle's handback condition."
		context sessionState: interpreter gilContextStateDetached; ownerState: 1.
		context handoffState = 2 ifTrue: [ handbackSignals := handbackSignals + 1 ] ].
	interpreter platformSemaphoreSignalBlock: [ :semaphore |
		self assert: semaphore equals: handoffSemaphore.
		self assert: context ownerState equals: 2.
		completeBeforeWait ifTrue: [ completeCallback value ] ].
	interpreter platformSemaphoreWaitBlock: [ :semaphore |
		self assert: semaphore equals: handbackSemaphore.
		completeBeforeWait ifFalse: [ completeCallback value ].
		self assert: handbackSignals = 1
			description: 'Callback detached without signaling handback; the native VM would hang here'.
		handbackSignals := handbackSignals - 1.
		waits := waits + 1 ].

	1 to: 3 do: [ :iteration |
		context
			sessionState: interpreter gilContextStateReattachRequested;
			ownerState: 1;
			handoffState: 1.
		interpreter publishPendingGILHandoffTask: task context: context.
		interpreter servicePendingGILHandoff.

		self deny: interpreter hasPendingGILHandoff.
		self assert: interpreter pendingGILContext isNil.
		self assert: context handoffState equals: 3.
		self assert: context sessionState equals: interpreter gilContextStateDetached.
		self assert: context ownerState equals: 1.
		self assert: interpreter currentActiveGILContext identicalTo: context.
		self assert: handbackSignals equals: 0.
		self assert: waits equals: iteration ].
	self assert: interpreter libFFI testWorker tasks isEmpty
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffRaisesOnBrokenWorkerHandoff [

	| task worker |
	self doGILWorkerCallWithArguments: {} ofTypes: {} returnType: interpreter libFFI sint32.
	worker := interpreter libFFI testWorker.
	worker dispatchBehavior: [ :aTask | aTask gilContext ownerState: 99 ].

	self
		should: [ interpreter servicePendingGILHandoff ]
		raise: Error
		whoseDescriptionIncludes: 'Broken GIL handoff'
		description: 'Broken handoff should raise a VM error'.

	self deny: interpreter hasPendingGILHandoff.
	self assert: interpreter pendingGILContext isNil.
	self assert: interpreter pendingGILTask isNil.
	self assert: worker tasks size equals: 1.

	task := worker tasks first.
	self assert: task queueHandle equals: 0.
	self assert: task callbackSemaphore equals: 0.
	self assert: task gilContext equals: 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffKeepsDetachedEvalContextActive [

	| task context worker |
	task := self publishGILEvalTaskForActiveProcess.
	context := interpreter pendingGILContext.
	worker := interpreter libFFI testWorker.
	worker dispatchBehavior: [ :aTask |
		interpreter gilContextSessionState: aTask gilContext put: interpreter gilContextStateDetached.
		interpreter gilContextOwnerState: aTask gilContext put: 1 ].

	interpreter servicePendingGILHandoff.

	self deny: interpreter failed.
	self deny: interpreter hasPendingGILHandoff.
	self assert: interpreter pendingGILContext isNil.
	self assert: interpreter pendingGILTask isNil.
	self assert: interpreter currentActiveGILContext identicalTo: context.
	self assert: (interpreter gilContextSessionState: context) equals: interpreter gilContextStateDetached.
	self assert: worker tasks size equals: 1.
	self assert: task queueHandle notNil.
	self assert: task callbackSemaphore notNil.
	self assert: task gilContext identicalTo: context
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffResumesHigherPriorityDetachedCallbackRestoreProcess [

	| activeProcess context restoreProcess task |
	interpreter ensureGILSynchronizationPrimitives.
	interpreter instVarNamed: 'gilHandoffSemaphore' put: 16rFEED1.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: 16rFEED2.
	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		gilWorker: interpreter libFFI testWorker;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		handoffState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 1.

	restoreProcess := self createSuspendedProcessFor: interpreter method priority: 2.
	context callbackRestoreProcess: restoreProcess.
	interpreter publishPendingGILHandoffTask: task context: context.

	self assert: interpreter servicePendingGILHandoff.

	self deny: interpreter failed.
	self deny: interpreter hasPendingGILHandoff.
	self assert: context callbackRestoreProcess isNil.
	self assert: interpreter activeProcess identicalTo: restoreProcess.
	self
		assert: (interpreter gilContextSessionState: context)
		equals: interpreter gilContextStateDetached
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testServicePendingGILHandoffTransfersToLowerPriorityDetachedCallbackRestoreProcess [

	| activeProcess context restoreProcess task |
	interpreter ensureGILSynchronizationPrimitives.
	interpreter instVarNamed: 'gilHandoffSemaphore' put: 16rFEED1.
	interpreter instVarNamed: 'gilHandbackSemaphore' put: 16rFEED2.
	task := LibFFIWorkerTask new
		type: 3;
		queueHandle: 1;
		callbackSemaphore: 1;
		gilWorker: interpreter libFFI testWorker;
		yourself.
	context := VMGILContext new
		task: task;
		attachCount: 0;
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		handoffState: 1;
		yourself.
	task gilContext: context.
	interpreter setCurrentActiveGILContext: context.
	activeProcess := interpreter activeProcess.
	memory storeInteger: PriorityIndex ofObject: activeProcess withValue: 2.

	restoreProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	context callbackRestoreProcess: restoreProcess.
	interpreter publishPendingGILHandoffTask: task context: context.

	self assert: interpreter servicePendingGILHandoff.

	self deny: interpreter failed.
	self deny: interpreter hasPendingGILHandoff.
	self assert: context callbackRestoreProcess isNil.
	self assert: interpreter activeProcess identicalTo: restoreProcess.
	self
		assert: (interpreter gilContextSessionState: context)
		equals: interpreter gilContextStateDetached
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testCaptureCurrentProcessStateForGILHandoffSavesInterruptedProcess [

	| context interruptedProcess |
	context := VMGILContext new.
	interruptedProcess := interpreter activeProcess.

	interpreter captureCurrentProcessStateForGILHandoff: context.

	self assert: context savedSuspendedProcess identicalTo: interruptedProcess.
	self assert: context savedNewMethod notNil.
	self assert: context savedPrimFunctionPointer identicalTo: interpreter primitiveFunctionPointer
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testCaptureCurrentVMStateForGILReattachHandoffOverwritesSavedProcessWithCurrentActiveProcess [

	| context staleProcess interruptedProcess |
	context := VMGILContext new.
	staleProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	context savedSuspendedProcess: staleProcess.
	interruptedProcess := interpreter activeProcess.

	interpreter captureCurrentVMStateForGILReattachHandoff: context.

	self assert: context savedSuspendedProcess identicalTo: interruptedProcess.
	self deny: context savedSuspendedProcess identicalTo: staleProcess.
	self assert: context savedSuspendedContext isNil.
	self assert: context savedNewMethod notNil.
	self assert: context savedPrimFunctionPointer identicalTo: interpreter primitiveFunctionPointer
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testRestoreInterruptedProcessAfterGILCallbackHandbackRestoresSchedulerActiveProcess [

	| context interruptedProcess callbackProcess |
	context := VMGILContext new.
	interruptedProcess := interpreter activeProcess.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	context savedSuspendedProcess: interruptedProcess.

	memory
		storePointer: ActiveProcessIndex
		ofObject: interpreter schedulerPointer
		withValue: callbackProcess.
	memory
		storePointerUnchecked: MyListIndex
		ofObject: callbackProcess
		withValue: memory nilObject.

	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.

	self assert: interpreter activeProcess identicalTo: interruptedProcess.
	self deny: interpreter activeProcess identicalTo: callbackProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testRestoreInterruptedProcessAfterGILCallbackHandbackUsesCallbackSelectedRestoreProcess [

	| context interruptedProcess callbackSelectedProcess callbackSuspendedContext |
	context := VMGILContext new.
	interruptedProcess := interpreter activeProcess.
	callbackSelectedProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	context
		savedSuspendedProcess: interruptedProcess;
		callbackRestoreProcess: callbackSelectedProcess.

	callbackSuspendedContext := self
		newSmallContextReceiver: memory falseObject
		method: interpreter method
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	memory
		storePointer: SuspendedContextIndex
		ofObject: callbackSelectedProcess
		withValue: callbackSuspendedContext.
	memory
		storePointer: ActiveProcessIndex
		ofObject: interpreter schedulerPointer
		withValue: callbackSelectedProcess.
	memory
		storePointerUnchecked: MyListIndex
		ofObject: callbackSelectedProcess
		withValue: memory nilObject.

	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.

	self assert: interpreter activeProcess identicalTo: callbackSelectedProcess.
	self deny: interpreter activeProcess identicalTo: interruptedProcess.
	self assert: context callbackRestoreProcess isNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testRestoreInterruptedProcessAfterGILCallbackHandbackReloadsRegistersWhenInterruptedProcessAlreadyActive [

	| context interruptedProcess restoredContext oldFramePointer oldInstructionPointer |
	context := VMGILContext new.
	interruptedProcess := interpreter activeProcess.
	context savedSuspendedProcess: interruptedProcess.
	oldFramePointer := interpreter framePointer.
	oldInstructionPointer := interpreter instructionPointer.

	restoredContext := self
		newSmallContextReceiver: memory falseObject
		method: interpreter method
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	memory
		storePointer: SuspendedContextIndex
		ofObject: interruptedProcess
		withValue: restoredContext.

	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.

	self assert: interpreter activeProcess identicalTo: interruptedProcess.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: interruptedProcess)
		equals: memory nilObject.
	self deny: interpreter framePointer equals: oldFramePointer.
	self deny: interpreter instructionPointer equals: oldInstructionPointer
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testRestoreInterruptedProcessAfterGILCallbackHandbackKeepsCurrentProcessWhileCalloutStillActive [

	| context interruptedProcess callbackProcess |
	context := VMGILContext new
		activeCalloutDepth: 1;
		sessionState: interpreter gilContextStateAttached;
		yourself.
	interruptedProcess := interpreter activeProcess.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	context savedSuspendedProcess: interruptedProcess.

	memory
		storePointer: ActiveProcessIndex
		ofObject: interpreter schedulerPointer
		withValue: callbackProcess.
	memory
		storePointerUnchecked: MyListIndex
		ofObject: callbackProcess
		withValue: memory nilObject.

	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.

	self assert: interpreter activeProcess identicalTo: callbackProcess.
	self deny: interpreter activeProcess identicalTo: interruptedProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testRestoreInterruptedProcessAfterGILCallbackHandbackRestoresDetachedSessionEvenWhileOuterCalloutIsStillActive [

	| context interruptedProcess callbackProcess |
	context := VMGILContext new
		activeCalloutDepth: 1;
		sessionState: interpreter gilContextStateDetached;
		yourself.
	interruptedProcess := interpreter activeProcess.
	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	context savedSuspendedProcess: interruptedProcess.

	memory
		storePointer: ActiveProcessIndex
		ofObject: interpreter schedulerPointer
		withValue: callbackProcess.
	memory
		storePointerUnchecked: MyListIndex
		ofObject: callbackProcess
		withValue: memory nilObject.

	interpreter restoreInterruptedProcessAfterGILCallbackHandback: context.

	self assert: interpreter activeProcess identicalTo: interruptedProcess.
	self deny: interpreter activeProcess identicalTo: callbackProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testGILStateOopsSurviveScavenge [

	| activeContext activeDeferredProcess activeMethod activeSuspendedProcess activeCallbackRestoreProcess callbackProcess pendingContext pendingDeferredProcess pendingMethod pendingSuspendedProcess pendingCallbackRestoreProcess activeCallbackContext nestedCallbackContext activeCallbackProcess activeCallbackSuspendedContext nestedCallbackProcess nestedCallbackSuspendedContext retainedNestedCallbackProcess |

	activeMethod := self newMethodWithBytecodes: #[1 2 3 4].
	activeDeferredProcess := self createSuspendedProcessFor: activeMethod priority: 3.
	activeSuspendedProcess := self createSuspendedProcessFor: activeMethod priority: 4.
	activeCallbackRestoreProcess := self createSuspendedProcessFor: activeMethod priority: 11.

	pendingMethod := self newMethodWithBytecodes: #[5 6 7 8].
	pendingDeferredProcess := self createSuspendedProcessFor: pendingMethod priority: 5.
	pendingSuspendedProcess := self createSuspendedProcessFor: pendingMethod priority: 6.
	pendingCallbackRestoreProcess := self createSuspendedProcessFor: pendingMethod priority: 12.

	callbackProcess := self createSuspendedProcessFor: interpreter method priority: 7.
	retainedNestedCallbackProcess := self createSuspendedProcessFor: interpreter method priority: 10.
	activeCallbackProcess := self createSuspendedProcessFor: activeMethod priority: 8.
	activeCallbackSuspendedContext := self
		newSmallContextReceiver: activeDeferredProcess
		method: activeMethod
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	nestedCallbackProcess := self createSuspendedProcessFor: pendingMethod priority: 9.
	nestedCallbackSuspendedContext := self
		newSmallContextReceiver: pendingDeferredProcess
		method: pendingMethod
		arguments: #()
		temporaries: #()
		ip: self wordSize + 1.
	nestedCallbackContext := VMCallbackContext new
		savedCallbackProcess: nestedCallbackProcess;
		savedCallbackSuspendedContext: nestedCallbackSuspendedContext;
		savedCallbackNewMethod: pendingMethod;
		yourself.
	activeCallbackContext := VMCallbackContext new
		savedCallbackProcess: activeCallbackProcess;
		savedCallbackSuspendedContext: activeCallbackSuspendedContext;
		savedCallbackNewMethod: activeMethod;
		previousCallbackContext: nestedCallbackContext;
		yourself.

	activeContext := VMGILContext new
		deferredProcess: activeDeferredProcess;
		savedSuspendedProcess: activeSuspendedProcess;
		callbackRestoreProcess: activeCallbackRestoreProcess;
		savedNewMethod: activeMethod;
		activeCallbackContext: activeCallbackContext;
		retainedNestedDirectCallbackProcess: retainedNestedCallbackProcess;
		yourself.
	pendingContext := VMGILContext new
		deferredProcess: pendingDeferredProcess;
		savedSuspendedProcess: pendingSuspendedProcess;
		callbackRestoreProcess: pendingCallbackRestoreProcess;
		savedNewMethod: pendingMethod;
		yourself.

	interpreter setCurrentActiveGILContext: activeContext.
	interpreter pendingGILContext: pendingContext.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackProcess.

	memory doScavenge: 1. "TenureByAge"

	self assert: activeContext deferredProcess equals: (memory remapObj: activeDeferredProcess).
	self assert: activeContext savedSuspendedProcess equals: (memory remapObj: activeSuspendedProcess).
	self assert: activeContext callbackRestoreProcess equals: (memory remapObj: activeCallbackRestoreProcess).
	self assert: activeContext savedNewMethod equals: (memory remapObj: activeMethod).
	self assert: activeContext activeCallbackContext savedCallbackProcess equals: (memory remapObj: activeCallbackProcess).
	self assert: activeContext activeCallbackContext savedCallbackSuspendedContext equals: (memory remapObj: activeCallbackSuspendedContext).
	self assert: activeCallbackContext savedCallbackNewMethod equals: (memory remapObj: activeMethod).
	self assert: nestedCallbackContext savedCallbackNewMethod equals: (memory remapObj: pendingMethod).
	self
		assert: activeContext activeCallbackContext previousCallbackContext savedCallbackProcess
		equals: (memory remapObj: nestedCallbackProcess).
	self
		assert: activeContext activeCallbackContext previousCallbackContext savedCallbackSuspendedContext
		equals: (memory remapObj: nestedCallbackSuspendedContext).
	self
		assert: activeContext retainedNestedDirectCallbackProcess
		equals: (memory remapObj: retainedNestedCallbackProcess).

	self assert: pendingContext deferredProcess equals: (memory remapObj: pendingDeferredProcess).
	self assert: pendingContext savedSuspendedProcess equals: (memory remapObj: pendingSuspendedProcess).
	self assert: pendingContext callbackRestoreProcess equals: (memory remapObj: pendingCallbackRestoreProcess).
	self assert: pendingContext savedNewMethod equals: (memory remapObj: pendingMethod).

	self
		assert: (interpreter instVarNamed: 'gilDirectCallbackProcess')
		equals: (memory remapObj: callbackProcess)
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testIdleWaitCappedWhileBorrowedGILWorkerOwnsInterpreter [
	| context |
	context := VMGILContext new
		ownerState: 3;
		sessionState: interpreter gilContextStateAttached;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	self assert: (interpreter gilBoundedRelinquishMicroseconds: 43200000000) equals: 10000.
	self assert: (interpreter gilBoundedRelinquishMicroseconds: -1) equals: 10000.
	self assert: (interpreter gilBoundedRelinquishMicroseconds: 1000) equals: 1000.

	"An attached-idle borrowed session is equally dangerous to sleep in."
	context sessionState: interpreter gilContextStateAttachedIdle.
	self assert: (interpreter gilBoundedRelinquishMicroseconds: 43200000000) equals: 10000.

	interpreter setCurrentActiveGILContext: nil.
	self assert: (interpreter gilBoundedRelinquishMicroseconds: 43200000000) equals: 43200000000
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testIdleWaitUnboundedWhenDetachedGILContextOwnedByVMThread [
	| context |
	context := VMGILContext new
		ownerState: 1;
		sessionState: interpreter gilContextStateDetached;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	self assert: (interpreter gilBoundedRelinquishMicroseconds: 43200000000) equals: 43200000000.
	self assert: (interpreter gilBoundedRelinquishMicroseconds: -1) equals: -1
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testGilCallbackReaderIdentifiesDirectCallbackProcess [
	| context nestedCallbackContext callbackContext process other |
	process := interpreter activeProcess.
	other := self createProcessFor: interpreter method priority: 1.
	nestedCallbackContext := VMCallbackContext new savedCallbackProcess: other; yourself.
	callbackContext := VMCallbackContext new
		savedCallbackProcess: process;
		previousCallbackContext: nestedCallbackContext;
		yourself.
	context := VMGILContext new
		activeCallbackContext: callbackContext;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	self assert: (interpreter gilCallbackReaderIsDirectProcess: process) = 1.
	self assert: (interpreter gilCallbackReaderIsDirectProcess: other) = 1.

	interpreter setCurrentActiveGILContext: nil.
	self assert: (interpreter gilCallbackReaderIsDirectProcess: process) = 0
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testFreshDirectCallbackProcessReusesIdleRetainedProcess [

	| callbackTemplate context retainedProcess freshProcess |

	callbackTemplate := self createSuspendedProcessFor: interpreter method priority: 1.
	retainedProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackTemplate.
	context := VMGILContext new
		attachCount: 1;
		retainedDirectCallbackProcess: retainedProcess;
		activeCallbackContext: VMCallbackContext new;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	freshProcess := interpreter freshDirectCallbackProcess.

	self assert: freshProcess equals: retainedProcess.
	self assert: context retainedDirectCallbackProcess equals: retainedProcess
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testFreshDirectCallbackProcessDoesNotReuseRetainedProcessInterruptedByNestedCallback [
	"A retained process suspended inside a callout under a nested callback is unlinked and
	 inactive, but its continuation is live: it must not be overwritten."

	| callbackTemplate context retainedProcess freshProcess retainedSuspendedContext outerCallbackContext |

	callbackTemplate := self createSuspendedProcessFor: interpreter method priority: 1.
	retainedProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	retainedSuspendedContext := memory fetchPointer: SuspendedContextIndex ofObject: retainedProcess.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackTemplate.
	outerCallbackContext := VMCallbackContext new
		savedCallbackSuspendedContext: retainedProcess;
		yourself.
	context := VMGILContext new
		attachCount: 1;
		retainedDirectCallbackProcess: retainedProcess;
		activeCallbackContext: (VMCallbackContext new
			previousCallbackContext: outerCallbackContext;
			yourself);
		yourself.
	interpreter setCurrentActiveGILContext: context.

	freshProcess := interpreter freshDirectCallbackProcess.

	self deny: freshProcess equals: retainedProcess.
	self assert: context retainedDirectCallbackProcess equals: freshProcess.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: retainedProcess)
		equals: retainedSuspendedContext
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testFreshDirectCallbackProcessDoesNotReuseRetainedProcessAwaitingRestore [

	| callbackTemplate context retainedProcess freshProcess retainedSuspendedContext |

	callbackTemplate := self createSuspendedProcessFor: interpreter method priority: 1.
	retainedProcess := self createSuspendedProcessFor: interpreter method priority: 1.
	retainedSuspendedContext := memory fetchPointer: SuspendedContextIndex ofObject: retainedProcess.
	interpreter instVarNamed: 'gilDirectCallbackProcess' put: callbackTemplate.
	context := VMGILContext new
		attachCount: 1;
		retainedDirectCallbackProcess: retainedProcess;
		callbackRestoreProcess: retainedProcess;
		yourself.
	interpreter setCurrentActiveGILContext: context.

	freshProcess := interpreter freshDirectCallbackProcess.

	self deny: freshProcess equals: retainedProcess.
	self
		assert: (memory fetchPointer: SuspendedContextIndex ofObject: retainedProcess)
		equals: retainedSuspendedContext
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testNewGILContextsAreRegisteredUntilReleased [

	| taskContext inlineContext |

	taskContext := interpreter newGILContextForTask: (LibFFIWorkerTask new type: 3; yourself).
	inlineContext := interpreter
		newInlineGILContextForProcess: interpreter activeProcess
		previousContext: taskContext.

	self assert: interpreter firstRegisteredGILContext equals: inlineContext.
	self assert: (interpreter nextRegisteredGILContextAfter: inlineContext) equals: taskContext.
	self assert: (interpreter nextRegisteredGILContextAfter: taskContext) isNil.

	interpreter releaseGILContext: taskContext.
	self assert: interpreter firstRegisteredGILContext equals: inlineContext.
	self assert: (interpreter nextRegisteredGILContextAfter: inlineContext) isNil.

	interpreter releaseGILContext: inlineContext.
	self assert: interpreter firstRegisteredGILContext isNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testRegisteredGILContextIsUnlinkedFromMiddleOfRegistry [

	| first middle last |

	first := VMGILContext new.
	middle := VMGILContext new.
	last := VMGILContext new.
	interpreter registerGILContext: last.
	interpreter registerGILContext: middle.
	interpreter registerGILContext: first.

	interpreter unregisterGILContext: middle.

	self assert: interpreter firstRegisteredGILContext equals: first.
	self assert: (interpreter nextRegisteredGILContextAfter: first) equals: last.
	self assert: (interpreter nextRegisteredGILContextAfter: last) isNil.
	self assert: middle nextRegisteredContext isNil
]

{ #category : 'tests' }
VMFFIGILWorkerCalloutTest >> testInactiveDetachedGILContextOopsAreRemappedByScavenge [
	"A detached session (e.g. the GTK application loop) is not the active GIL context
	 while other GIL callouts run, yet it owns retained callback processes."

	| detachedContext retainedProcess restoreProcess deferredProcess |

	retainedProcess := self createSuspendedProcessFor: interpreter method priority: 11.
	restoreProcess := self createSuspendedProcessFor: interpreter method priority: 12.
	deferredProcess := self createSuspendedProcessFor: interpreter method priority: 13.
	detachedContext := VMGILContext new
		sessionState: interpreter gilContextStateDetached;
		ownerState: 1;
		retainedDirectCallbackProcess: retainedProcess;
		callbackRestoreProcess: restoreProcess;
		deferredProcess: deferredProcess;
		yourself.
	interpreter registerGILContext: detachedContext.
	interpreter setCurrentActiveGILContext: nil.

	memory doScavenge: 1. "TenureByAge"

	self assert: detachedContext retainedDirectCallbackProcess equals: (memory remapObj: retainedProcess).
	self assert: detachedContext callbackRestoreProcess equals: (memory remapObj: restoreProcess).
	self assert: detachedContext deferredProcess equals: (memory remapObj: deferredProcess)
]
