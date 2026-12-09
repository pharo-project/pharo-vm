Class {
	#name : 'StackInterpreterPrimitives',
	#superclass : 'StackInterpreter',
	#pools : [
		'LibFFIConstants',
		'VMBasicConstants'
	],
	#category : 'VMMaker-Interpreter',
	#package : 'VMMaker',
	#tag : 'Interpreter'
}

{ #category : 'translation' }
StackInterpreterPrimitives class >> mustBeGlobalInFile: var [

	^ #( #composedImageWriter #spurImageWriter ) includes: var
]

{ #category : 'initialization' }
StackInterpreterPrimitives >> allocateParameters: anInteger using: allocationBlock [
	<inline: #always>

	anInteger = 0 ifTrue: [ ^ nil ].

	^ self
		cCode: [ allocationBlock value: anInteger ]
		inSmalltalk: [ CArrayAccessor on: (Array new: anInteger) ]
]

{ #category : 'primitive support' }
StackInterpreterPrimitives >> cloneContext: aContext [ 
	| sz cloned spouseFP sp |
	<var: #spouseFP type: #'char *'>
	<var: #sp type: #'sqInt'>
	sz := objectMemory numSlotsOf: aContext.
	cloned := objectMemory eeInstantiateMethodContextSlots: sz.
	cloned ~= 0 ifTrue:
		[0 to: StackPointerIndex do:
			[:i|
			objectMemory
				storePointerUnchecked: i
				ofObject: cloned
				withValue: (self instVar: i ofContext: aContext)].
		MethodIndex to: ReceiverIndex do:
			[:i|
			objectMemory
				storePointerUnchecked: i
				ofObject: cloned
				withValue: (objectMemory fetchPointer: i ofObject: aContext)].
		(self isStillMarriedContext: aContext)
			ifTrue:
				[spouseFP := self frameOfMarriedContext: aContext.
				 sp := (self stackPointerIndexForFrame: spouseFP) - 1.
				 0 to: sp do:
					[:i|
					objectMemory
						storePointerUnchecked: i + CtxtTempFrameStart
						ofObject: cloned
						withValue: (self temporary: i in: spouseFP)]]
			ifFalse:
				[sp := (self fetchStackPointerOf: aContext) - 1.
				 0 to: sp do:
					[:i|
					objectMemory
						storePointerUnchecked: i + CtxtTempFrameStart
						ofObject: cloned
						withValue: (objectMemory fetchPointer: i + CtxtTempFrameStart ofObject: aContext)]]].
	^cloned
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> doPrimitiveSameThreadCallout [
	"Actual primitive implementation of primitiveSameThreadCallout.
	Because of Slang restrictions, making FFI optional requires cutting the primitive in two different methods. Otherwise slang will unconditionally do all local declarations which may refer to invalid types if FFI is not enabled.
	
	Method primitiveSameThreadCallout checks if the feature is available. If so, it calls this method."
	<inline: false>
	<option: #FEATURE_FFI>
	
	| externalFunction cif PARAM_EXTERNALFUNCTION PARAM_ARGUMENTS argumentsArrayOop argumentSize parameters returnHolder |
	<var: #parameters type: #'void **'>
	<var: #returnHolder type: #'void *'>
	<var: #externalFunction type: #'void *'>
	<var: #argHolder type: #'void *'>

	PARAM_EXTERNALFUNCTION := 1.
	PARAM_ARGUMENTS := 0.

	"1. Obtain externalFunction and extract the CIF"
	externalFunction := self getHandler: (self stackValue: PARAM_EXTERNALFUNCTION).
	self failed 
		ifTrue: [ 
			self logDebug: 'Invalid External Function Argument'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	cif := self getHandlerAsCif:(objectMemory
				fetchPointer: 1
				ofObject: (self stackValue: PARAM_EXTERNALFUNCTION)).

	self failed
		ifTrue: [ 
			self logDebug: 'Invalid CIF in ExternalFunction'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	" 2. Prepare Arguments:
	- Verify Arguments is an Array
	- Allocate space for all the arguments in the stack and a holder for the return, and the parameters' pointer C array
	- Marshall arguments and store in the parameter array."
	argumentsArrayOop := self stackValue: PARAM_ARGUMENTS.

	(objectMemory isArray: argumentsArrayOop)
		ifFalse: [ 
			self logDebug: 'Argument Array is not an Array'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	argumentSize := cif numberArguments.

	(objectMemory slotSizeOf: argumentsArrayOop) = argumentSize
		ifFalse: [ 
			self logDebug: 'Argument Array size mismatch'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	parameters := self allocateParameters: argumentSize 
		using: [:aSize | self alloca: (self sizeof: #'void*') * aSize ].

	0 to: argumentSize - 1 do: [ :i | 
		| argType argHolder |
		argType := cif argTypeAt: i.

		argHolder := self alloca: argType size.
		parameters at: i put: argHolder.
	
		self marshallArgumentFrom: argumentsArrayOop atIndex: i into: argHolder ofType: argType type withSize: argType size. 
				
		self failed 
				ifTrue: [ 
					self logDebug: 'Could not convert argument index: %d' _: i + 1.
					^ self primitiveFailFor: PrimErrBadArgument ]].
	
	returnHolder := self alloca: cif returnType size.

	" 3. Call and then return
	- Call
	- Marshall Argument and push it to the stack
	- Return"
	self
		ffi_call: cif
		_: externalFunction
		_: returnHolder
		_: parameters.

	self marshallAndPushReturnValueFrom: returnHolder ofType: cif returnType poping: 3.	
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> doPrimitiveWorkerCallout [
	"Actual primitive implementation of primitiveWorkerCallout.
	Because of Slang restrictions, making FFI optional requires cutting the primitive in two different methods. Otherwise slang will unconditionally do all local declarations which may refer to invalid types if FFI is not enabled.
	
	Method primitiveWorkerCallout checks if the feature is available. If so, it calls this method."
	<inline: false>
	<option: #FEATURE_THREADED_FFI>
	
	<export: true>
	| externalFunction cif PARAM_EXTERNALFUNCTION PARAM_ARGUMENTS PARAM_SEMAPHORE_INDEX PARAM_RECEIVER argumentsArrayOop argumentSize callParameters ownedParameterHolders returnHolder primitiveReceiver worker semaphoreIndex task |
	<var: #callParameters type: #'void **'>
	<var: #ownedParameterHolders type: #'void **'>
	<var: #returnHolder type: #'void *'>
	<var: #task type: #'WorkerTask *'>
	<var: #externalFunction type: #'void *'>
	<var: #argHolder type: #'void *'>

	PARAM_RECEIVER 				:= 3.
	PARAM_EXTERNALFUNCTION 	:= 2.
	PARAM_ARGUMENTS 			:= 1.
	PARAM_SEMAPHORE_INDEX 	:= 0.

	"1. Obtain externalFunction and extract the CIF"
	externalFunction := self getHandler: (self stackValue: PARAM_EXTERNALFUNCTION).
	self failed 
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	cif := self getHandlerAsCif:(objectMemory
				fetchPointer: 1
				ofObject: (self stackValue: PARAM_EXTERNALFUNCTION)).

	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	" 2. Obtain the semaphore index"
	semaphoreIndex := self stackIntegerValue: PARAM_SEMAPHORE_INDEX.
	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	" 3. Obtain the receiver and extract the worker "
	primitiveReceiver := self stackValue: PARAM_RECEIVER.
	worker := self getWorkerFromAddress: (self getHandler: primitiveReceiver).

	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	" 4. Prepare Arguments:
	- Verify Arguments is an Array
	- Allocate space for all the arguments in the stack and a holder for the return, and the parameters' pointer C array
	- Marshall arguments and store in the parameter array."
	argumentsArrayOop := self stackValue: PARAM_ARGUMENTS.

	(objectMemory isArray: argumentsArrayOop)
		ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	argumentSize := cif numberArguments.

	(objectMemory slotSizeOf: argumentsArrayOop) = argumentSize
		ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ].
		
	callParameters := self allocateParameters: argumentSize using: [ :aSize | 
		self calloc: aSize _: (self sizeof: #'void*')].
	ownedParameterHolders := self allocateParameters: argumentSize using: [ :aSize |
		self calloc: aSize _: (self sizeof: #'void*')].

	0 to: argumentSize - 1 do: [ :i | 
		| argType argHolder |
		argType := cif argTypeAt: i.

		argHolder := self malloc: argType size.
		callParameters at: i put: argHolder.
		ownedParameterHolders at: i put: argHolder.
	
		self marshallArgumentFrom: argumentsArrayOop atIndex: i into: argHolder ofType: argType type withSize: argType size.
				
		self failed 
				ifTrue: [ 
					self freeArgumentsArray: callParameters count: argumentSize.
					self free: ownedParameterHolders.
					^ self primitiveFailFor: PrimErrBadArgument ]].
	
	cif returnType size > 0 
		ifTrue: [returnHolder := self malloc: (cif returnType size max: BytesPerWord)]
		ifFalse: [returnHolder := nil].

	" 5. Create the worker task and enqueue it"

	task := self worker_task_new: externalFunction _: cif _: callParameters _: ownedParameterHolders _: returnHolder _: semaphoreIndex.

	self worker_dispatch_callout: worker _: task.

	self pop: 4 thenPush: (objectMemory newExternalAddressWithValue: (self cCoerce: task asInteger to: 'void*'))
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> doPrimitiveGILWorkerCallout [
	"Phase-1 GIL-specific publication path.
	This intentionally does not alter the legacy worker callout primitive.
	It prepares a GIL callout task, publishes it into the interpreter runtime
	state, and forces an interrupt check so the VM-thread safe-point hook can
	service it later."
	<inline: false>
	<option: #FEATURE_THREADED_FFI>

	<export: true>
	| externalFunction cif PARAM_EXTERNALFUNCTION PARAM_ARGUMENTS PARAM_SEMAPHORE_INDEX PARAM_RECEIVER argumentsArrayOop argumentSize callParameters ownedParameterHolders returnHolder semaphoreIndex primitiveReceiver task worker activeGILContext |
	<var: #callParameters type: #'void **'>
	<var: #ownedParameterHolders type: #'void **'>
	<var: #returnHolder type: #'void *'>
	<var: #task type: #'WorkerTask *'>
	<var: #worker type: #'GILWorker *'>
	<var: #externalFunction type: #'void *'>
	<var: #activeGILContext type: #'VMGILContext *'>

	PARAM_RECEIVER 				:= 3.
	PARAM_EXTERNALFUNCTION 	:= 2.
	PARAM_ARGUMENTS 			:= 1.
	PARAM_SEMAPHORE_INDEX 	:= 0.

	externalFunction := self getHandler: (self stackValue: PARAM_EXTERNALFUNCTION).
	self failed
		ifTrue: [
			self logDebug: 'Detachable callout invalid External Function Argument'.
			^ self primitiveFailFor: PrimErrBadArgument ].
	(self cCode: 'externalFunction == 0' inSmalltalk: [ externalFunction isNil ])
		ifTrue: [
			self logDebug: 'Detachable callout null external function handle'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	cif := self getHandlerAsCif: (objectMemory
				fetchPointer: 1
				ofObject: (self stackValue: PARAM_EXTERNALFUNCTION)).

	self failed
		ifTrue: [
			self logDebug: 'Detachable callout invalid CIF in ExternalFunction'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	semaphoreIndex := self stackIntegerValue: PARAM_SEMAPHORE_INDEX.
	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	primitiveReceiver := self stackValue: PARAM_RECEIVER.
	worker := self getGILWorkerFromAddress: (self getHandler: primitiveReceiver).
	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	argumentsArrayOop := self stackValue: PARAM_ARGUMENTS.

	(objectMemory isArray: argumentsArrayOop)
		ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	argumentSize := cif numberArguments.

	(objectMemory slotSizeOf: argumentsArrayOop) = argumentSize
		ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	callParameters := self allocateParameters: argumentSize using: [ :aSize |
		self calloc: aSize _: (self sizeof: #'void*') ].
	ownedParameterHolders := self allocateParameters: argumentSize using: [ :aSize |
		self calloc: aSize _: (self sizeof: #'void*') ].

	0 to: argumentSize - 1 do: [ :i |
		| argType argHolder |
		argType := cif argTypeAt: i.

		argHolder := self malloc: argType size.
		callParameters at: i put: argHolder.
		ownedParameterHolders at: i put: argHolder.

		self marshallArgumentFrom: argumentsArrayOop atIndex: i into: argHolder ofType: argType type withSize: argType size.

		self failed
			ifTrue: [
				self freeArgumentsArray: callParameters count: argumentSize.
				self free: ownedParameterHolders.
				^ self primitiveFailFor: PrimErrBadArgument ] ].

	cif returnType size > 0
		ifTrue: [ returnHolder := self malloc: (cif returnType size max: BytesPerWord) ]
		ifFalse: [ returnHolder := nil ].

	task := self worker_task_new_gil_callout: externalFunction _: cif _: callParameters _: ownedParameterHolders _: returnHolder _: semaphoreIndex.
	task gilWorker: worker.

	"Prefer the GIL context owned by the calling OS thread. The interpreter-wide
	 gilActiveContext is shared with the VM thread and can point to a pending
	 callout from another process while a GTK callback is running here. Any
	 callout issued from the GIL worker thread must execute in place: handing it
	 to the worker would target the same thread and deadlock or fail."
	activeGILContext := self currentThreadActiveGILContext.
	(activeGILContext notNil and: [ activeGILContext ~= 0 ])
		ifTrue: [
			self executePrimitiveCalloutIn: activeGILContext cif: cif
				function: externalFunction returnHolder: returnHolder parameters: callParameters.
			self signalSemaphoreWithIndex: semaphoreIndex.
			^ self pop: 4 thenPush: (objectMemory newExternalAddressWithValue: (self cCoerce: task asInteger to: 'void*')) ].

	self hasPendingGILHandoff ifTrue:
		[
			self
				cCode: 'worker_log_rejected_gil_callout((void *)activeGILContext, (void *)gilActiveContext, (void *)gilPendingContext)'
				inSmalltalk: [ nil ].
			task freeTaskParameters.
			task freeTaskReturnHolder.
			task freeTaskStruct.
			^ self primitiveFailFor: PrimErrInappropriate ].

	self publishPendingGILCallout: task.
	self failed ifTrue: [ ^ self primitiveFailFor: PrimErrNoMemory ].

	self forceInterruptCheck.
	self pop: 4 thenPush: (objectMemory newExternalAddressWithValue: (self cCoerce: task asInteger to: 'void*'))
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> executePrimitiveCalloutIn: context cif: cif function: function returnHolder: returnHolder parameters: parameters [
	"Unlike a detached event loop, this call has an unfinished primitive frame."
	<var: #context type: #'VMGILContext *'>
	<var: #cif type: #'ffi_cif *'>
	<var: #function type: #'void *'>
	<var: #returnHolder type: #'void *'>
	<var: #parameters type: #'void **'>

	context primitiveCalloutActive: 1.
	self
		cCode: 'worker_execute_active_gil_callout(context, cif, function, returnHolder, parameters)'
		inSmalltalk: [ self ffi_call: cif _: function _: returnHolder _: parameters ].
	context primitiveCalloutActive: 0
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> currentThreadActiveGILContext [
	"Answer the GIL context attached to the calling OS thread, or nil.
	 This is the worker runtime's thread-local value. It must be preferred over
	 gilActiveContext whenever deciding whether a callout can execute in place,
	 because gilActiveContext is a single global shared by the VM thread and the
	 GIL worker thread (a pending handoff from another process may overwrite it)."
	<returnTypeC: #'VMGILContext *'>

	^ self
		cCode: '(VMGILContext *)worker_current_thread_active_gil_context()'
		inSmalltalk: [ gilActiveContext ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> doPrimitiveDetachableGILWorkerCallout [
	"Run a long-lived foreign callout on the GIL worker without initially
	borrowing interpreter ownership. The outer foreign call executes detached.
	Callbacks may attach the interpreter temporarily on demand, but this
	primitive must not start from an already attached borrowed session."
	<inline: false>
	<option: #FEATURE_THREADED_FFI>

	| externalFunction cif PARAM_EXTERNALFUNCTION PARAM_ARGUMENTS PARAM_SEMAPHORE_INDEX PARAM_RECEIVER argumentsArrayOop argumentSize callParameters ownedParameterHolders returnHolder semaphoreIndex primitiveReceiver task context worker activeContextState |
	<var: #callParameters type: #'void **'>
	<var: #ownedParameterHolders type: #'void **'>
	<var: #returnHolder type: #'void *'>
	<var: #task type: #'WorkerTask *'>
	<var: #context type: #'VMGILContext *'>
	<var: #worker type: #'GILWorker *'>
	<var: #externalFunction type: #'void *'>

	PARAM_RECEIVER := 3.
	PARAM_EXTERNALFUNCTION := 2.
	PARAM_ARGUMENTS := 1.
	PARAM_SEMAPHORE_INDEX := 0.

	externalFunction := self getHandler: (self stackValue: PARAM_EXTERNALFUNCTION).
	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	(self cCode: 'externalFunction == 0' inSmalltalk: [ externalFunction isNil ])
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	cif := self getHandlerAsCif: (objectMemory
				fetchPointer: 1
				ofObject: (self stackValue: PARAM_EXTERNALFUNCTION)).

	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	semaphoreIndex := self stackIntegerValue: PARAM_SEMAPHORE_INDEX.
	self failed
		ifTrue: [
			self logDebug: 'Detachable callout invalid semaphore index'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	primitiveReceiver := self stackValue: PARAM_RECEIVER.
	worker := self getGILWorkerFromAddress: (self getHandler: primitiveReceiver).
	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	argumentsArrayOop := self stackValue: PARAM_ARGUMENTS.
	(objectMemory isArray: argumentsArrayOop)
		ifFalse: [
			self logDebug: 'Detachable callout argument array is not an Array'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	argumentSize := cif numberArguments.
	(objectMemory slotSizeOf: argumentsArrayOop) = argumentSize
		ifFalse: [
			self logDebug: 'Detachable callout argument array size mismatch'.
			^ self primitiveFailFor: PrimErrBadArgument ].

	callParameters := self allocateParameters: argumentSize using: [ :aSize |
		self calloc: aSize _: (self sizeof: #'void*') ].
	ownedParameterHolders := self allocateParameters: argumentSize using: [ :aSize |
		self calloc: aSize _: (self sizeof: #'void*') ].

	0 to: argumentSize - 1 do: [ :i |
		| argType argHolder |
		argType := cif argTypeAt: i.
		argHolder := self malloc: argType size.
		callParameters at: i put: argHolder.
		ownedParameterHolders at: i put: argHolder.
		self marshallArgumentFrom: argumentsArrayOop atIndex: i into: argHolder ofType: argType type withSize: argType size.
		self failed ifTrue: [
			self logDebug: 'Detachable callout could not convert argument index: %d' _: i + 1.
			self freeArgumentsArray: callParameters count: argumentSize.
			self free: ownedParameterHolders.
			^ self primitiveFailFor: PrimErrBadArgument ] ].

	cif returnType size > 0
		ifTrue: [ returnHolder := self malloc: (cif returnType size max: BytesPerWord) ]
		ifFalse: [ returnHolder := nil ].

	task := self worker_task_new_detachable_gil_callout: externalFunction _: cif _: callParameters _: ownedParameterHolders _: returnHolder _: semaphoreIndex.
	task gilWorker: worker.

	((gilActiveContext notNil and: [ gilActiveContext ~= 0 ])
		and: [ (self gilContextSessionState: gilActiveContext) = self gilContextStateAttached ])
		ifTrue: [
			self logDebug: 'Detachable callout rejected because a borrowed GIL session is already attached'.
			task freeTaskParameters.
			task freeTaskReturnHolder.
			task freeTaskStruct.
			^ self primitiveFailFor: PrimErrInappropriate ].

	(gilActiveContext notNil and: [ gilActiveContext ~= 0 ])
		ifTrue: [
			activeContextState := self gilContextSessionState: gilActiveContext.
			(activeContextState ~= self gilContextStateClosed and: [ activeContextState ~= self gilContextStateBroken ]) ifTrue: [
			self logDebug: 'Detachable callout rejected because another GIL context is still active'.
			task freeTaskParameters.
			task freeTaskReturnHolder.
			task freeTaskStruct.
			^ self primitiveFailFor: PrimErrInappropriate ] ].

	self hasPendingGILHandoff ifTrue:
		[
			self logDebug: 'Detachable callout rejected due to pending GIL handoff'.
			task freeTaskParameters.
			task freeTaskReturnHolder.
			task freeTaskStruct.
			^ self primitiveFailFor: PrimErrInappropriate ].

	self ensureGILSynchronizationPrimitives.
	context := self newGILContextForTask: task.
	self failed ifTrue: [
		task freeTaskParameters.
		task freeTaskReturnHolder.
		task freeTaskStruct.
		^ self primitiveFailFor: PrimErrNoMemory ].

	self gilContextSessionState: context put: self gilContextStateDetached.
	self gilContextOwnerState: context put: 1.
	self gilContextAttachCount: context put: 0.
	self setCurrentActiveGILContext: context.
	task
		queueHandle: gilHandoffSemaphore;
		callbackSemaphore: gilHandbackSemaphore;
		gilContext: context.
	(self cCode: 'worker == 0' inSmalltalk: [ worker isNil ]) ifTrue: [
		task freeTaskParameters.
		task freeTaskReturnHolder.
		task freeTaskStruct.
		self
			cCode: 'gilActiveContext = 0'
			inSmalltalk: [ self setCurrentActiveGILContext: nil ].
		self releaseGILContext: context.
		^ self primitiveFailFor: PrimErrNoMemory ].

	self dispatchDetachedGILWorkerCallout: worker _: task.
	self pop: 4 thenPush: (objectMemory newExternalAddressWithValue: (self cCoerce: task asInteger to: 'void*'))
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> doPrimitiveWorkerExtractReturnValue [
	"Actual primitive implementation of primitiveWorkerExtractReturnValue.
	Because of Slang restrictions, making FFI optional requires cutting the primitive in two different methods. Otherwise slang will unconditionally do all local declarations which may refer to invalid types if FFI is not enabled.
	
	Method primitiveWorkerExtractReturnValue checks if the feature is available. If so, it calls this method."
	<inline: false>
	<option: #FEATURE_THREADED_FFI>
	
	| returnHolder task PARAM_RECEIVER PARAM_TASK_ADDRESS  worker taskAddress primitiveReceiver |
	<var: #returnHolder type: #'void *'>
	<var: #task type: #'WorkerTask *'>
	<var: #worker type: #'Worker *'>

	PARAM_RECEIVER 				:= 1.
	PARAM_TASK_ADDRESS			:= 0.

	"1. Extract Task address and worker"
	taskAddress := self readAddress: (self stackValue: PARAM_TASK_ADDRESS).
	primitiveReceiver := self stackValue: PARAM_RECEIVER.
	worker := self getWorkerFromAddress: (self getHandler: primitiveReceiver).

	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	"2. Get the returnHolder from the task"
	task := self getTaskFromAddress: taskAddress.
	task ifNil: [ ^ self primitiveFailFor: PrimErrBadReceiver ].

	returnHolder := task returnHolderAddress.

	"3. Marshall the return value and push it in the stack"
	self 
		marshallAndPushReturnValueFrom: returnHolder 
		ofType: task cif returnType 
		poping: 2.

	"4. Free the task."
	(task gilContext notNil and: [ task gilContext ~= 0 ]) ifTrue: [
		self currentActiveGILContext = task gilContext ifTrue: [
			self
				cCode: 'gilActiveContext = 0'
				inSmalltalk: [ self setCurrentActiveGILContext: nil ] ].
		self releaseGILContext: task gilContext.
		task gilContext: nil ].
	task freeTaskParameters.
	task freeTaskReturnHolder.
	task freeTaskStruct.
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> ffi_call: aCif _: externalFunctionAddress _: returnHolder _: parameters [

	<doNotGenerate>
	libFFI ffiCall: aCif _: externalFunctionAddress _: returnHolder _: parameters
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> freeArgumentsArray: arguments count: count [

	<var: #aPtr type: #'void *'>
	0 to: count - 1 do: [ :i |
		(arguments at: i) ifNotNil: [ :aPtr | 
			arguments at: i put: nil.
			self free: aPtr ]].
	
	self free: arguments.
	
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> getHandler: anOop [ 

	<api>
	<returnTypeC: #'void *'>

	((objectMemory isPointers: anOop) not or: [ (objectMemory slotSizeOf: anOop) < 1 ])
		ifTrue: [ self primitiveFail. ^ nil ].
		
	^ self readAddress: (objectMemory fetchPointer: 0 ofObject: anOop)

]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> getHandlerAsCif: anOop [

	^ self
		cCode: [ self cCoerce: (self getHandler: anOop) to: 'ffi_cif *' ]
		inSmalltalk: [ libFFI cifAtAddress: (self getHandler: anOop)]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> getTaskFromAddress: anInteger [

	^ self
		  cCode: [ self cCoerce: anInteger to: #'WorkerTask *' ]
		  inSmalltalk: [ libFFI testWorker tasks detect: [ :e | e asInteger = anInteger ] ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> getWorkerFromAddress: anInteger [

	^ self
		  cCode: [ self cCoerce: anInteger to: #'Worker *' ]
		  inSmalltalk: [ 
			self assert: anInteger = libFFI testWorker asInteger.
			libFFI testWorker ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> getGILWorkerFromAddress: anInteger [

	^ self
		  cCode: [ self cCoerce: anInteger to: #'GILWorker *' ]
		  inSmalltalk: [
			self assert: anInteger = libFFI testWorker asInteger.
			libFFI testWorker ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> currentGILWorker [
	<returnTypeC: #'GILWorker *'>

	^ self
		cCode: 'current_gil_worker()'
		inSmalltalk: [ libFFI testWorker ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilWorkerCallbackDetachPolicyForTask: task [
	<var: #task type: #'WorkerTask *'>

	^ self
		cCode: 'gil_worker_callback_detach_policy((GILWorker *)task->gilWorker)'
		inSmalltalk: [ self vmGILCallbackDetachPolicy ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> ioLoadModule: moduleNameString OfLength: moduleNameStringSize [

	<doNotGenerate>
	^0
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> ioLoadSymbol: functionNameIndex OfLength: functionLength FromModule: moduleHandle [

	<doNotGenerate>
	^0
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> isAppropriateForCopyObject: oop [
	(objectMemory isPointersNonImm: oop) ifFalse:
		[^false].
	(objectMemory isContext: oop) ifTrue:
		[^(self isStillMarriedContext: oop) not].
	"Note there is no version in CoInterpreterPrimtiives such as
		(objectMemory isCompiledMethod: oop) ifTrue:
			[^(self methodHasCogMethod: oop) not].
	 because isPointersNonImm: excludes compiled methods and the
	 copy loop in primitiveCopyObject cannot handle compiled methods."
	^true
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> loadModuleByName: moduleNameOop [

	<returnTypeC: #'void*'>
	<var: #moduleNameString type: #'char*'>
	| moduleNameString moduleNameStringSize |
	
	moduleNameString := objectMemory firstIndexableField: moduleNameOop.
	moduleNameStringSize := objectMemory byteSizeOf: moduleNameOop.
		
	^ self ioLoadModule: (self cCoerce: moduleNameString to: #sqInt) OfLength: moduleNameStringSize
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallAndPushReturnValueFrom: returnHolder ofType: ffiType poping: argumentsAndReceiverCount [

	<option: #FEATURE_FFI>
	<var: #ffiType type: #'ffi_type *'>
	<var: #returnHolder type: #'void *'>

	[ ffiType type ]
		caseOf: {
			[ FFI_TYPE_SINT8 ] 	-> [ self pop: argumentsAndReceiverCount thenPushInteger: (objectMemory readSINT8AtPointer: returnHolder) ].
			[ FFI_TYPE_SINT16 ] 	-> [ self pop: argumentsAndReceiverCount thenPushInteger: (objectMemory readSINT16AtPointer: returnHolder) ].
			[ FFI_TYPE_SINT32 ] 	-> [ self 
													pop: argumentsAndReceiverCount 
													thenPush: (objectMemory signed32BitIntegerFor: (objectMemory readSINT32AtPointer: returnHolder)) ].
			[ FFI_TYPE_SINT64 ] 	-> [ self 
													pop: argumentsAndReceiverCount 
													thenPush: (objectMemory signed64BitIntegerFor: (objectMemory readSINT64AtPointer: returnHolder)) ].

			[ FFI_TYPE_UINT8 ] 	-> [ self pop: argumentsAndReceiverCount thenPushInteger: (objectMemory readUINT8AtPointer: returnHolder) ].
			[ FFI_TYPE_UINT16 ] 	-> [ self pop: argumentsAndReceiverCount thenPushInteger: (objectMemory readUINT16AtPointer: returnHolder) ].
			[ FFI_TYPE_UINT32 ] 	-> [ self 
													pop: argumentsAndReceiverCount 
													thenPush: (objectMemory positive32BitIntegerFor: (objectMemory readUINT32AtPointer: returnHolder)) ].
			[ FFI_TYPE_UINT64 ] 	-> [ self 
													pop: argumentsAndReceiverCount 
													thenPush: (objectMemory positive64BitIntegerFor: (objectMemory readUINT64AtPointer: returnHolder)) ].

			[ FFI_TYPE_POINTER ] 	-> [ self pop: argumentsAndReceiverCount thenPush: (objectMemory newExternalAddressWithValue: (objectMemory readPointerAtPointer: returnHolder)) ].

			[ FFI_TYPE_STRUCT ] 	-> [ self pop: argumentsAndReceiverCount thenPush: (self newByteArrayWithStructContent: returnHolder size: ffiType size) ].

			[ FFI_TYPE_FLOAT ] 	-> [ self pop: argumentsAndReceiverCount thenPushFloat: (objectMemory readFloat32AtPointer: returnHolder) ].
			[ FFI_TYPE_DOUBLE ] 	-> [ self pop: argumentsAndReceiverCount thenPushFloat: (objectMemory readFloat64AtPointer: returnHolder) ].
			[ FFI_TYPE_VOID ] 		-> [ self pop: argumentsAndReceiverCount - 1 "Pop the arguments leaving the receiver" ]}
			otherwise: [ self primitiveFailFor: PrimErrBadArgument ]

]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallArgumentFrom: argumentsArrayOop atIndex: i into: argHolder ofType: argType withSize: argTypeSize [

	<option: #FEATURE_FFI>
	<var: #argHolder type: #'void *'>
	[ argType ]
		caseOf:
			{([ FFI_TYPE_POINTER ]
				-> [ self marshallPointerFrom: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_STRUCT ]
				-> [ self marshallStructFrom: argumentsArrayOop at: i into: argHolder withSize: argTypeSize ]).
			([ FFI_TYPE_FLOAT ]
				-> [ self marshallFloatFrom: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_DOUBLE ]
				-> [ self marshallDoubleFrom: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_SINT8 ]
				-> [ self marshallSInt8From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_UINT8 ]
				-> [ self marshallUInt8From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_SINT16 ]
				-> [ self marshallSInt16From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_UINT16 ]
				-> [ self marshallUInt16From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_SINT32 ]
				-> [ self marshallSInt32From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_UINT32 ]
				-> [ self marshallUInt32From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_SINT64 ]
				-> [ self marshallSInt64From: argumentsArrayOop at: i into: argHolder ]).
			([ FFI_TYPE_UINT64 ]
				-> [ self marshallUInt64From: argumentsArrayOop at: i into: argHolder ])}
		otherwise: [ self primitiveFailFor: PrimErrBadArgument ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallDoubleFrom: argumentArrayOop at: index into: holder [ 

	| doubleHolder |
	doubleHolder := self cCoerce: holder to: #'double *'.
	
	doubleHolder at: 0 put: (self fetchFloat: index ofObject: argumentArrayOop ).

]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallFloatFrom: argumentArrayOop at: index into: holder [ 
	
	| floatHolder |
	floatHolder := self cCoerce: holder to: #'float *'.
	
	floatHolder at: 0 put: (self fetchFloat: index ofObject: argumentArrayOop ).
	
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallPointerFrom: argumentArrayOop at: index into: holder [ 
	
	| pointerHolder externalAddress |
	pointerHolder := self cCoerce: holder to: #'void **'.
	externalAddress := objectMemory fetchPointer: index ofObject: argumentArrayOop.
	pointerHolder at: 0 put: (self readAddress: externalAddress).
	
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallSInt16From: argumentArrayOop at: index into: holder [

	| intHolder value |

	value := self fetchInteger: index ofObject: argumentArrayOop.	
	value > INT16_MAX ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	value < INT16_MIN ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	intHolder := self cCoerce: holder to: #'int16_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallSInt32From: argumentArrayOop at: index into: holder [

	| intHolder value |

	value := self signed32BitValueOf: (objectMemory fetchPointer: index ofObject: argumentArrayOop).

	self failed ifTrue: [ ^self primitiveFailFor: PrimErrBadArgument ].

	intHolder := self cCoerce: holder to: #'int32_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallSInt64From: argumentArrayOop at: index into: holder [

	| intHolder value |
	
	value := self signed64BitValueOf: (objectMemory fetchPointer: index ofObject: argumentArrayOop).
	
	self failed ifTrue: [ ^ self ].
		
	intHolder := self cCoerce: holder to: #'int64_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallSInt8From: argumentArrayOop at: index into: holder [

	| intHolder value |

	value := self fetchInteger: index ofObject: argumentArrayOop.	
	value > INT8_MAX ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	value < INT8_MIN ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	intHolder := self cCoerce: holder to: #'int8_t *'.
	intHolder at: 0 put: (self fetchInteger: index ofObject: argumentArrayOop ).
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallStructFrom: argumentsArrayOop at: index into: holder withSize: typeSize [ 


	| address srcPtr oop |

	oop := objectMemory fetchPointer: index ofObject: argumentsArrayOop.
	
	(objectMemory fetchClassOf: oop) = objectMemory classExternalAddress
		ifTrue: [
				address := self readAddress: oop.
				address = 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ]]
		ifFalse: [  
			(objectMemory fetchClassOf: oop) = objectMemory classByteArray 
				ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument  ].
				address := objectMemory firstIndexableField: oop ].
	
	srcPtr := objectMemory cCoerce: address to: 'void *'.
	
	self 
		cCode:  [ objectMemory memcpy: holder _:  srcPtr _: typeSize ]
		inSmalltalk: [ 
			holder object 
				replaceFrom: 1 to: typeSize 
				with: (objectMemory cCoerce: srcPtr to: 'char *') startingAt: 0]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallUInt16From: argumentArrayOop at: index into: holder [

	| intHolder value |
	
	value := self fetchInteger: index ofObject: argumentArrayOop.
	value < 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	value > UINT16_MAX ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
		
	intHolder := self cCoerce: holder to: #'uint16_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallUInt32From: argumentArrayOop at: index into: holder [

	| intHolder value |
	
	value := self positive32BitValueOf: (objectMemory fetchPointer: index ofObject: argumentArrayOop).
	
	self failed ifTrue: [ ^self primitiveFailFor: PrimErrBadArgument ].
			
	intHolder := self cCoerce: holder to: #'uint32_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallUInt64From: argumentArrayOop at: index into: holder [

	| intHolder value |

	value := self positive64BitValueOf:( objectMemory fetchPointer: index ofObject: argumentArrayOop ).	

	self failed
		ifTrue: [ ^ self ].
			
	intHolder := self cCoerce: holder to: #'uint64_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> marshallUInt8From: argumentArrayOop at: index into: holder [

	| intHolder value oop |
	
	oop := objectMemory fetchPointer: index ofObject: argumentArrayOop.
	value := (objectMemory isCharacterObject: oop) 
		ifTrue: [ objectMemory characterValueOf: oop ]	
		ifFalse: [ objectMemory integerValueOf: oop ].
	
	value < 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	value > UINT8_MAX ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
		
	intHolder := self cCoerce: holder to: #'uint8_t *'.
	intHolder at: 0 put: value.
		
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> maybeExternalAddressOf: rcvr startingAt: byteOffset size: byteSize [

"Return an int of the address of the byteSize slot (byte, short, int, whatever) at byteOffset in rcvr.
If the rcvr is an ExternalAddress the initial address is its contents. If the receiver is a byte array, the address is inside the byte array"

	| rcvrClass rcvrSize addr |

	(objectMemory isBytes: rcvr) ifFalse:[^self primitiveFail].
	(byteOffset > 0) ifFalse:[^ self primitiveFail].
	
	rcvrClass := objectMemory fetchClassOf: rcvr.
	rcvrSize := objectMemory byteSizeOf: rcvr.
	
	rcvrClass = objectMemory classExternalAddress ifTrue:[
		rcvrSize = BytesPerWord ifFalse:[^self primitiveFail].
		
		addr := objectMemory fetchPointer: 0 ofObject: rcvr.
		addr = 0 ifTrue: [ ^ 0 ].
	] ifFalse:[
		(byteOffset+byteSize-1 <= rcvrSize)
			ifFalse:[ ^ 0].
		addr := self cCoerce: (objectMemory firstIndexableField: rcvr) to: #'sqIntptr_t'.
	].
	addr := addr + byteOffset - 1.
	^ addr
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> newByteArrayWithStructContent: aPointer size: sizeToCopy [ 
	
	| oop targetPointer |
	oop := objectMemory instantiateClass: objectMemory classByteArray indexableSize: sizeToCopy.
	targetPointer := objectMemory firstIndexableField: oop.
	self memcpy: targetPointer _: aPointer _: sizeToCopy.
	^ oop
]

{ #category : 'primitive support' }
StackInterpreterPrimitives >> noInlineLoadFloatOrIntFrom: floatOrInt [
	<inline: #never>
	^objectMemory loadFloatOrIntFrom: floatOrInt
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> popSameThreadCalloutSuspendedProcess [
	
	| aProcess |
	aProcess := objectMemory splObj: SuspendedProcessInCallout.
	
	aProcess = objectMemory nilObject
		ifTrue: [ self error: 'SameThreadCalloutSuspendedProcessStack is empty' ].	
	
	objectMemory 
		splObj: SuspendedProcessInCallout 
		put: (objectMemory fetchPointer: NextLinkIndex ofObject: aProcess).
	
	objectMemory storePointer: NextLinkIndex ofObject: aProcess withValue: objectMemory nilObject.
	
	^ aProcess
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveAllVMParameters: paramsArraySize [

	"See primitiveVMParameter method comment"

	| result |
	result := objectMemory
		          eeInstantiateClassIndex: objectMemory arrayClassIndexPun
		          format: objectMemory arrayFormat
		          numSlots: paramsArraySize.

	1 to: paramsArraySize do: [ :index | 
		objectMemory
			storePointerUnchecked: index - 1
			ofObject: result
			withValue: ((self primitiveGetVMParameter: index) ifNil: [ 
					 objectMemory nilObject ]) ].

	objectMemory beRootIfOld: result.
	self methodReturnValue: result
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveClone [
	"Return a shallow copy of the receiver.
	 Special-case non-single contexts (because of context-to-stack mapping).
	 Can't fail for contexts cuz of image context instantiation code (sigh)."

	| rcvr newCopy |
	rcvr := self stackTop.
	(objectMemory isImmediate: rcvr)
		ifTrue:
			[newCopy := rcvr]
		ifFalse:
			[(objectMemory isContextNonImm: rcvr)
				ifTrue:
					[newCopy := self cloneContext: rcvr]
				ifFalse:
					[(argumentCount = 0
					  or: [(objectMemory isForwarded: rcvr) not])
						ifTrue: [newCopy := objectMemory clone: rcvr]
						ifFalse: [newCopy := 0]].
			newCopy = 0 ifTrue:
				[^self primitiveFailFor: PrimErrNoMemory]].
	self pop: argumentCount + 1 thenPush: newCopy
]

{ #category : 'indexing primitives' }
StackInterpreterPrimitives >> primitiveContextAt [
	"Special version of primitiveAt for accessing contexts.
	 Written to be varargs for use from mirror primitives."
	| index value aContext spouseFP hdr fmt totalLength fixedFields stSize |
	<inline: false>
	<var: #spouseFP type: #'char *'>
	index := self stackTop.
	(objectMemory isIntegerObject: index) ifFalse:
		[self primitiveFailFor: PrimErrBadArgument.
		 ^self].
	index := objectMemory integerValueOf: index.
	aContext := self stackValue: 1.
	"Duplicating much of stObject:at:put: here allows stObject:at:put: to omit tests for contexts."
	hdr := objectMemory baseHeader: aContext.
	(objectMemory isContextHeader: hdr) ifFalse: "might be an instance of a subclass"
		[value := self stObject: aContext at: index.
		 self successful ifTrue:
			[self pop: argumentCount + 1 thenPush: value].
		 ^self].
	self writeBackHeadFramePointers.
	(self isStillMarriedContext: aContext) ifFalse:
		[fmt := objectMemory formatOfHeader: hdr.
		 totalLength := objectMemory lengthOf: aContext format: fmt.
		 fixedFields := objectMemory fixedFieldsOf: aContext format: fmt length: totalLength.
		 stSize := self fetchStackPointerOf: aContext.
		 (index between: 1 and: stSize) ifFalse:
			[self primitiveFailFor: PrimErrBadIndex.
			 ^self].			
		value := self subscript: aContext with: (index + fixedFields) format: fmt.
		self pop: argumentCount + 1 thenPush: value.
		^self].
	spouseFP := self frameOfMarriedContext: aContext.
	(index between: 1 and: (self stackPointerIndexForFrame: spouseFP)) ifFalse:
		[self primitiveFailFor: PrimErrBadIndex.
		 ^self].
	value := self temporary: index - 1 in: spouseFP.
	self pop: argumentCount + 1 thenPush: value
]

{ #category : 'indexing primitives' }
StackInterpreterPrimitives >> primitiveContextAtPut [
	"Special version of primitiveAtPut for accessing contexts.
	 Written to be varargs for use from mirror primitives."
	| index value aContext spouseFP hdr fmt totalLength fixedFields stSize |
	<inline: false>
	<var: #spouseFP type: #'char *'>
	value := self stackTop.
	index := self stackValue: 1.
	aContext := self stackValue: 2.
	(objectMemory isIntegerObject: index) ifFalse:
		[self primitiveFailFor: PrimErrBadArgument.
		 ^self].
	"Duplicating much of stObject:at:put: here allows stObject:at:put: to omit tests for contexts."
	hdr := objectMemory baseHeader: aContext.
	index := objectMemory integerValueOf: index.
	(objectMemory isContextHeader: hdr) ifFalse: "might be an instance of a subclass"
		[^self primitiveFailFor: PrimErrBadReceiver ].
	self writeBackHeadFramePointers.
	(self isStillMarriedContext: aContext) ifFalse:
		[fmt := objectMemory formatOfHeader: hdr.
		 totalLength := objectMemory lengthOf: aContext format: fmt.
		 fixedFields := objectMemory fixedFieldsOf: aContext format: fmt length: totalLength.
		 stSize := self fetchStackPointerOf: aContext.
		 (index between: 1 and: stSize) ifFalse:
			[self primitiveFailFor: PrimErrBadIndex.
			 ^self].
		self subscript: aContext with: (index + fixedFields) storing: value format: fmt.
		self pop: argumentCount + 1 thenPush: value.
		^self].
	spouseFP := self frameOfMarriedContext: aContext.
	(index between: 1 and: (self stackPointerIndexForFrame: spouseFP)) ifFalse:
		[self primitiveFailFor: PrimErrBadIndex.
		 ^self].
	self temporary: index - 1 in: spouseFP put: value.
	self pop: argumentCount + 1 thenPush: value
]

{ #category : 'indexing primitives' }
StackInterpreterPrimitives >> primitiveContextSize [
	"Special version of primitiveSize for accessing contexts.
	 Written to be varargs for use from mirror primitives."
	| rcvr sz hdr fmt totalLength fixedFields |
	<inline: false>
	rcvr := self stackTop.
	hdr := objectMemory baseHeader: rcvr.
	fmt := objectMemory formatOfHeader: hdr.
	totalLength := objectMemory lengthOf: rcvr format: fmt.
	fixedFields := objectMemory fixedFieldsOf: rcvr format: fmt length: totalLength.
	(objectMemory isContextHeader: hdr)
		ifTrue:
			[self writeBackHeadFramePointers.
			sz := self stackPointerForMaybeMarriedContext: rcvr]
		ifFalse: [sz := totalLength - fixedFields].
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: sz)
]

{ #category : 'indexing primitives' }
StackInterpreterPrimitives >> primitiveContextXray [
	"Lift the veil from a context and answer an integer describing its interior state.
	 Used for e.g. VM tests so they can verify they're testing what they think they're testing.
	 0 implies a vanilla heap context.
	 Bit 0 = is or was married to a frame
	 Bit 1 = is still married to a frame
	 Bit 2 = frame is executing machine code
	 Bit 3 = has machine code pc (as opposed to nil or a bytecode pc)
	 Bit 4 = method is currently compiled to machine code"
	| context flags |
	context := self stackTop.
	(self isMarriedOrWidowedContext: context)
		ifTrue:
			[(self checkIsStillMarriedContext: context currentFP: framePointer)
				ifTrue: [flags := 3]
				ifFalse: [flags := 1]]
		ifFalse:
			[flags := 0].
	self pop: 1 thenPush: (objectMemory integerObjectOf: flags)
]

{ #category : 'plugin primitives' }
StackInterpreterPrimitives >> primitiveDoNamedPrimitiveWithArgs [

	"Simulate an primitiveExternalCall invocation (e.g. for the Debugger).  Do not cache anything.
	 e.g. ContextPart>>tryNamedPrimitiveIn: aCompiledMethod for: aReceiver withArgs: arguments"

	<var: #addr declareC: 'void (*addr)()'>
	| argumentArray arraySize methodArg methodHeader moduleName functionName moduleLength functionLength spec addr primRcvr isArray |
	metaAccessorDepth := -2.
	"See checkForAndFollowForwardedPrimitiveState"
	argumentArray := self stackTop.
	methodArg := self stackValue: 2.
	((objectMemory isArray: argumentArray) and: [ 
		 objectMemory isOopCompiledMethod: methodArg ]) ifFalse: [ 
		^ self primitiveFailFor: -2 ]. "invalid args"
	arraySize := objectMemory numSlotsOf: argumentArray.
	(self roomToPushNArgs: arraySize) ifFalse: [ 
		^ self primitiveFailFor: -2 ]. "invalid args"

	methodHeader := objectMemory methodHeaderOf: methodArg.
	(objectMemory literalCountOfMethodHeader: methodHeader) > 2 ifFalse: [ 
		^ self primitiveFailFor: -3 ]. "invalid methodArg state"
	spec := objectMemory fetchPointer: 1 ofObject: methodArg. "first literal"
	isArray := self isInstanceOfClassArray: spec.
	(isArray and: [ 
		 (objectMemory numSlotsOf: spec) = 4 and: [ 
			 (self primitiveIndexOfMethod: methodArg header: methodHeader)
			 = PrimNumberExternalCall ] ]) ifFalse: [ 
		^ self primitiveFailFor: -3 ]. "invalid methodArg state"

	(self argumentCountOfMethodHeader: methodHeader) = arraySize 
		ifFalse: [ ^ self primitiveFailFor: -2 ]. "invalid args (Array args wrong size)"

	"The function has not been loaded yet. Fetch module and function name."
	moduleName := objectMemory fetchPointer: 0 ofObject: spec.
	moduleName = objectMemory nilObject
		ifTrue: [ moduleLength := 0 ]
		ifFalse: [ 
			self success: (objectMemory isBytes: moduleName).
			moduleLength := objectMemory lengthOf: moduleName ].
	functionName := objectMemory fetchPointer: 1 ofObject: spec.
	self success: (objectMemory isBytes: functionName).
	functionLength := objectMemory lengthOf: functionName.
	self successful ifFalse: [ ^ self primitiveFailFor: -3 ]. "invalid methodArg state"

	"Spur needs to know the primitive's accessorDepth."
	addr := self
		        ioLoadExternalFunction:
		        functionName + objectMemory baseHeaderSize
		        OfLength: functionLength
		        FromModule: moduleName + objectMemory baseHeaderSize
		        OfLength: moduleLength
		        AccessorDepthInto: (self
				         addressOf: metaAccessorDepth
				         put: [ :val | metaAccessorDepth := val ]).
	addr = 0 ifTrue: [ metaAccessorDepth := -2 ].
	addr = 0 ifTrue: [ ^ self primitiveFailFor: -1 ]. "could not find function; answer generic failure (see below)"

	"Cannot fail this primitive from now on.  Can only fail the external primitive."
	tempOop := objectMemory
		           eeInstantiateClassIndex: ClassArrayCompactIndex
		           format: objectMemory arrayFormat
		           numSlots: 4.
	objectMemory
		storePointerUnchecked: 0
		ofObject: tempOop
		withValue: (argumentArray := self popStack);
		storePointerUnchecked: 1
		ofObject: tempOop
		withValue: (primRcvr := self popStack);
		storePointerUnchecked: 2 ofObject: tempOop withValue: self popStack;
		"the method"storePointerUnchecked: 3
		ofObject: tempOop
		withValue: self popStack. "the context receiver"
	self push: primRcvr. "replace context receiver with actual receiver"
	argumentCount := arraySize.
	1 to: arraySize do: [ :index | 
		self push:
			(objectMemory fetchPointer: index - 1 ofObject: argumentArray) ].
	self callExternalPrimitive: addr.
	self successful ifFalse: [ "If primitive failed, then restore state for failure code"
		self pop: arraySize + 1.
		self push: (objectMemory fetchPointer: 3 ofObject: tempOop).
		self push: (objectMemory fetchPointer: 2 ofObject: tempOop).
		self push: (objectMemory fetchPointer: 1 ofObject: tempOop).
		self push: (objectMemory fetchPointer: 0 ofObject: tempOop).
		argumentCount := 3.
		"Must reset primitiveFunctionPointer for checkForAndFollowForwardedPrimitiveState"
		primitiveFunctionPointer := #primitiveDoNamedPrimitiveWithArgs.
		"Hack.  A nil prim error code (primErrorCode = 1) is interpreted by the image
		  as meaning this primitive is not implemented.  So to pass back nil as an error
		  code we use -1 to indicate generic failure."
		primFailCode = 1 ifTrue: [ primFailCode := -1 ] ]
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitiveDoPrimitiveWithArgs [
	"Implement either ProtoObject>>tryPrimitive: primIndex withArgs: argArray
	 or Context>>receiver: anObject tryPrimitive: primIndex withArgs: argArray.
	 If this primitive fails, arrange that its error code is a negative integer, to
	 distinguish between this failing and the primitive it invokes failing."

	| argumentArray arraySize index primIdx savedNumArgs rcvr savedTempOop savedTempOop2 |
	"See checkForAndFollowForwardedPrimitiveState"
	metaAccessorDepth := -2.
	(argumentCount between: 2 and: 3) ifFalse: [
		^ self primitiveFailFor: PrimErrUnsupported negated ].
	argumentArray := self stackTop.
	primIdx := self stackValue: 1.
	((objectMemory isArray: argumentArray) and: [
		 objectMemory isIntegerObject: primIdx ]) ifFalse: [
		^ self primitiveFailFor: PrimErrBadArgument negated ].
	arraySize := objectMemory numSlotsOf: argumentArray.
	(self roomToPushNArgs: arraySize) ifFalse: [
		^ self primitiveFailFor: PrimErrLimitExceeded negated ].

	primIdx := objectMemory integerValueOf: primIdx.
	primitiveFunctionPointer := self functionPointerFor: primIdx.
	primitiveFunctionPointer = 0 ifTrue: [
		primitiveFunctionPointer := #primitiveDoPrimitiveWithArgs.
		^ self primitiveFailFor: PrimErrBadIndex negated ].

	"Pop primIndex and argArray, then push args in place..."
	(savedNumArgs := argumentCount) = 3
		ifTrue: [ "...and receiver if the three arg form"
			savedTempOop2 := tempOop2.
			tempOop2 := self stackValue: 3. "actual receiver"
			rcvr := self stackValue: 2. "receiver for primitive"
			(objectMemory isOopForwarded: rcvr) ifTrue: [
				rcvr := objectMemory followForwarded: rcvr ].
			self
				pop: 4;
				"use first arg as receiver"
				push: rcvr ]
		ifFalse: [ self pop: 2 ].
	argumentCount := arraySize.
	index := 1.
	[ index <= arraySize ] whileTrue: [
		self push:
			(objectMemory fetchPointer: index - 1 ofObject: argumentArray).
		index := index + 1 ].

	self isPrimitiveFunctionPointerAnIndex ifTrue: [
		self executeQuickPrimitive.
		tempOop2 := savedTempOop2.
		^ nil ].
	"We use tempOop instead of pushRemappableOop:/popRemappableOop here because in
	 the Cogit primitiveEnterCriticalSection, primitiveSignal, primitiveResume et al longjmp back
	 to either the interpreter or machine code, depending on the process activated.  So if we're
	 executing one of these primitives, control won't actually return here and the matching
	 popRemappableOop: wouldn't occur, potentially overflowing the remap buffer.
	 Note that while recursion could occur (nil tryPrimitive: 118 withArgs: #(118 #(110 #())))
	 it counts as shooting oneself in the foot."
	savedTempOop := tempOop.
	tempOop := argumentArray. "prim might alloc/gc"

	"Run the primitive (sets primFailCode)"
	"See checkForAndFollowForwardedPrimitiveState"
	metaAccessorDepth := primitiveAccessorDepthTable at: primIdx.
	self slowPrimitiveResponse.

	self successful ifFalse: [ "If primitive failed, then restore state for failure code"
		self pop: arraySize.
		savedNumArgs = 3 ifTrue: [
			rcvr := self stackTop.
			self stackTopPut: tempOop2.
			tempOop2 := savedTempOop2.
			self push: rcvr ].
		self pushInteger: primIdx.
		self push: tempOop.
		primitiveFunctionPointer := #primitiveDoPrimitiveWithArgs.
		argumentCount := savedNumArgs.
		tempOop := savedTempOop ]
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitiveExecuteMethod [
	"receiver, args, then method are on top of stack. Execute method against receiver and args.
	 Set primitiveFunctionPointer because no cache lookup has been done for the method, and
	 hence primitiveFunctionPointer is stale."
	| methodArgument primitiveIndex |
	methodArgument := self stackTop.
	(objectMemory isOopCompiledMethod: methodArgument) ifFalse:
		[^self primitiveFailFor: PrimErrBadArgument].
	argumentCount - 1 = (self argumentCountOf: methodArgument) ifFalse:
		[^self primitiveFailFor: PrimErrBadNumArgs].
	newMethod := self popStack.
	primitiveIndex := self primitiveIndexOf: newMethod.
	primitiveFunctionPointer := self functionPointerFor: primitiveIndex.
	argumentCount := argumentCount - 1.
	self executeNewMethod.
	"Recursive xeq affects primErrorCode"
	self initPrimCall
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitiveExecuteMethodArgsArray [
	"receiver, argsArray, then method are on top of stack.  Execute method against
	 receiver and args.  Allow for up to two extra arguments (e.g. for mirror primitives).
	 Set primitiveFunctionPointer because no cache lookup has been done for the
	 method, and hence primitiveFunctionPointer is stale."
	| methodArgument argCnt rcvr argumentArray primitiveIndex |
	methodArgument := self stackTop.
	argumentArray := self stackValue: 1.
	((objectMemory isOopCompiledMethod: methodArgument)
	 and: [objectMemory isArray: argumentArray]) ifFalse:
		[^self primitiveFailFor: PrimErrBadArgument].
	argCnt := self argumentCountOf: methodArgument.
	argCnt = (objectMemory numSlotsOf: argumentArray) ifFalse:
		[^self primitiveFailFor: PrimErrBadNumArgs].
	argumentCount > 2 ifTrue: "CompiledMethod class>>receiver:withArguments:executeMethod:
								SqueakObjectPrimitives class>>receiver:withArguments:apply:
								VMMirror>>ifFail:object:with:executeMethod: et al"
		[rcvr := self stackValue: 2.
		 (argumentCount > 4
		  or: [objectMemory isOopForwarded: rcvr]) ifTrue:
			[^self primitiveFailFor: PrimErrUnsupported].
		self stackValue: argumentCount put: rcvr]. "replace actual receiver with desired receiver"
	"and push the actual arguments"
	self pop: argumentCount.
	0 to: argCnt - 1 do:
		[:i|
		self push: (objectMemory fetchPointer: i ofObject: argumentArray)].
	newMethod := methodArgument.
	primitiveIndex := self primitiveIndexOf: newMethod.
	primitiveFunctionPointer := self functionPointerFor: primitiveIndex.
	argumentCount := argCnt.
	self executeNewMethod.
	"Recursive xeq affects primErrorCode"
	self initPrimCall
]

{ #category : 'plugin primitives' }
StackInterpreterPrimitives >> primitiveExternalCall [

	"Call an external primitive. External primitive methods first literals are an array of
		* The module name (String | Symbol)
		* The function name (String | Symbol)
		* The session ID (SmallInteger) [OBSOLETE], or in Spur, the accessorDepth (Integer)
		* The function index (Integer) in the externalPrimitiveTable
	For fast interpreter dispatch in subsequent invocations the primitiveFunctionPointer
	in the method cache is rewritten, either to the function itself, or to zero if the external
	function is not found.   This allows for fast responses as long as the method stays in
	the cache. The cache rewrite relies on lastMethodCacheProbeWrite which is set in
	addNewMethodToCache:.
	Now that the VM flushes function addresses from its tables, the session ID is obsolete,
	but it is kept for backward compatibility. Also, a failed lookup is reported specially. If a
	method has been  looked up and not been found, the function address is stored as -1
	(i.e., the SmallInteger -1 to distinguish from 16rFFFFFFFF which may be returned from
	lookup), and the primitive fails with PrimErrNotFound."

	<var: #addr declareC: 'void (*addr)()'>
	| lit addr moduleName functionName moduleLength functionLength accessorDepth index |
	((objectMemory isOopCompiledMethod: newMethod) and: [ 
		 (objectMemory literalCountOf: newMethod) > 0 and: [ 
			 lit := self literal: 0 ofMethod: newMethod.
			 (objectMemory isArray: lit) and: [ 
				 (objectMemory numSlotsOf: lit) = 4 and: [ 
					 index := objectMemory fetchPointer: 3 ofObject: lit.
					 objectMemory isIntegerObject: index ] ] ] ]) ifFalse: [ 
		^ self primitiveFailFor: PrimErrBadMethod ].

	"Check for it being a method for primitiveDoPrimitiveWithArgs.
	 Fetch the first literal of the method; check its an Array of length 4.
	 Look at the function index in case it has been loaded before"

	index := objectMemory integerValueOf: index.
	"Check if we have already looked up the function and failed."

	index < 0 ifTrue: [ "Function address was not found in this session, 
		  Void the primitive function."
		self rewriteMethodCacheEntryForExternalPrimitiveToFunction: 0.
		^ self primitiveFailFor: PrimErrNotFound ].

	"Try to call the function directly"
	(index > 0 and: [ index <= MaxExternalPrimitiveTableSize ]) ifTrue: [ 
		addr := externalPrimitiveTable at: index - 1.
		addr ~= 0 ifTrue: [ 
			self rewriteMethodCacheEntryForExternalPrimitiveToFunction:
				(self cCode: 'addr' inSmalltalk: [ 1000 + index ]).
			self callExternalPrimitive: addr. "On Spur, sets primitiveFunctionPointer"
			self maybeRetryPrimitiveOnFailure.
			^ nil ].
		"if we get here, then an index to the external prim was 
		kept on the ST side although the underlying prim 
		table was already flushed"
		^ self primitiveFailFor: PrimErrNamedInternal ].

	"Clean up session id and external primitive index"
	objectMemory
		storePointerUnchecked: 2
		ofObject: lit
		withValue: ConstZero.
	objectMemory
		storePointerUnchecked: 3
		ofObject: lit
		withValue: ConstZero.

	"The function has not been loaded yet. Fetch module and function name."
	moduleName := objectMemory fetchPointer: 0 ofObject: lit.
	moduleName = objectMemory nilObject
		ifTrue: [ moduleLength := 0 ]
		ifFalse: [ 
			(objectMemory isBytes: moduleName) ifFalse: [ 
				self primitiveFailFor: PrimErrBadMethod ].
			moduleLength := objectMemory lengthOf: moduleName ].
	functionName := objectMemory fetchPointer: 1 ofObject: lit.
	(objectMemory isBytes: functionName) ifFalse: [ 
		self primitiveFailFor: PrimErrBadMethod ].
	functionLength := objectMemory lengthOf: functionName.

	"Spur needs to know the primitive's accessorDepth which is stored in the third slot of the first literal."
	addr := self
		        ioLoadExternalFunction:
		        functionName + objectMemory baseHeaderSize
		        OfLength: functionLength
		        FromModule: moduleName + objectMemory baseHeaderSize
		        OfLength: moduleLength
		        AccessorDepthInto:
		        (self
			         addressOf: accessorDepth
			         put: [ :val | accessorDepth := val ]).
	addr = 0
		ifTrue: [ index := -1 ]
		ifFalse: [ "add the function to the external primitive table"
			index := self addToExternalPrimitiveTable: addr.
			objectMemory
				storePointerUnchecked: 2
				ofObject: lit
				withValue: (objectMemory integerObjectOf: accessorDepth) ].

	"Store the index (or -1 if failure) back in the literal"
	objectMemory
		storePointerUnchecked: 3
		ofObject: lit
		withValue: (objectMemory integerObjectOf: index).

	"If the function has been successfully loaded cache and call it"
	index >= 0
		ifTrue: [ 
			self rewriteMethodCacheEntryForExternalPrimitiveToFunction:
				(self cCode: [ addr ] inSmalltalk: [ 1000 + index ]).
			self callExternalPrimitive: addr.
			self maybeRetryPrimitiveOnFailure ]
		ifFalse: [ "Otherwise void the primitive function and fail"
			self rewriteMethodCacheEntryForExternalPrimitiveToFunction: 0.
			self assert:
				(objectMemory fetchPointer: 2 ofObject: lit) = ConstZero.
			self primitiveFailFor: PrimErrNotFound ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveFFIAllocate [
	"Primitive. Allocate an object on the external heap."
	| byteSize addr oop |
	<returnTypeC: #void>
	<var: #addr type: #'void *'>
	<export: true>
	<inline: false>

	byteSize := self stackIntegerValue: 0.
	self failed ifTrue: [ ^ self ].
	
	addr := self malloc: byteSize.
	addr = 0 ifTrue: [^ self primitiveFail].
	
	oop := objectMemory newExternalAddressWithValue: addr.
	
	^ self methodReturnValue: oop
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveFFIFree [
	"Primitive. Free the object pointed to on the external heap."
	| addr oop |
	<returnTypeC: #void>
	<export: true>
	<inline: false>

	oop  := self stackObjectValue: 0.
	addr := self readAddress: oop.
	self failed ifTrue: [ ^ self].

	(addr = 0
	 or: [(addr asUnsignedIntegerPtr bitAnd: (self sizeof: #'sqIntptr_t') - 1) ~= 0
	 or: [objectMemory isInMemory: (self cCoerce: addr to: #sqInt)]]) ifTrue:
		[^ self primitiveFail].
	
	self free: addr.
	
	self writeAddress: oop to: 0.
	^ self methodReturnValue: oop
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveFFIIntegerAt [
	"Answer a (signed or unsigned) n byte integer from the given byte offset
	 in the receiver, using the platform's endianness."
	
	| isSigned byteSize byteOffset rcvr addr value mask valueOop |

	<export: true>
	<var: 'value' type: #usqLong>
	<var: 'mask' type: #usqLong>
	<inline: false>
	
	isSigned := self booleanValueOf: (self stackValue: 0).
	byteSize := self stackIntegerValue: 1.
	byteOffset := self stackIntegerValue: 2.
	rcvr := self stackObjectValue: 3.
	self failed ifTrue:[ ^self ].
		
	(byteOffset > 0
	 and: [(byteSize between: 1 and: 8)
	 and: [(byteSize bitAnd: byteSize - 1) = 0 "a.k.a. isPowerOfTwo"]]) ifFalse:
		[^self primitiveFailFor: PrimErrBadArgument].
	
	addr := self maybeExternalAddressOf: rcvr startingAt: byteOffset size: byteSize.
	addr = 0 ifTrue: [^self primitiveFailFor: PrimErrBadArgument].
	
	byteSize <= 2
		ifTrue:
			[byteSize = 1
				ifTrue: [value := self cCoerce: (objectMemory byteAt: addr) to: #'unsigned char']
				ifFalse: [value := self cCoerce: (objectMemory unalignedShortAt: addr) to: #'unsigned short']]
		ifFalse:
			[byteSize = 4
				ifTrue: [value := self cCoerce: (objectMemory unalignedLong32At: addr) to: #'unsigned int']
				ifFalse: [value := objectMemory unalignedLong64At: addr]].

	byteSize < BytesPerWord
		ifTrue:
			[isSigned ifTrue: "sign extend value"
				[mask := 1 asUnsignedLongLong << (byteSize * 8 - 1).
				value := (value bitAnd: mask-1) - (value bitAnd: mask)].
			 "note: byte/short (&long if BytesPerWord=8) never exceed SmallInteger range"
			 valueOop := objectMemory integerObjectOf: value]
		ifFalse: "general 64 bit integer; note these never fail"
			[isSigned
				ifTrue:
					[byteSize < 8 ifTrue: "sign extend value"
						[mask := 1 asUnsignedLongLong << (byteSize * 8 - 1).
						value := (value bitAnd: mask-1) - (value bitAnd: mask)].
					 self cCode: [] inSmalltalk:
						[(byteSize = 8 and: [(value bitShift: -56) >= 128]) ifTrue:
							[value := value - (1 bitShift: 64)]].
					 valueOop := objectMemory signed64BitIntegerFor: value]
				ifFalse:[valueOop := objectMemory positive64BitIntegerFor: value]].

	^ objectMemory methodReturnValue: valueOop
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveFFIIntegerAtPut [
	"Store a (signed or unsigned) n byte integer at the given byte offset
	 in the receiver, using the platform's endianness."
	
	| isSigned byteSize byteOffset rcvr addr value max valueOop |

	<export: true>
	<var: 'value' type: #sqLong>
	<var: 'max' type: #sqLong>
	<inline: false>
	
	isSigned := self booleanValueOf: (self stackValue: 0).
	byteSize := self stackIntegerValue: 1.
	valueOop := self stackValue: 2.
	byteOffset := self stackIntegerValue: 3.
	rcvr := self stackObjectValue: 4.
	self failed ifTrue:[^ self ].

	(byteOffset > 0 and: [(byteSize between: 1 and: 8) 
		and: [(byteSize bitAnd: byteSize - 1) = 0 "a.k.a. isPowerOfTwo"]]) 
			ifFalse: [^self primitiveFailFor: PrimErrBadArgument ].
		
	addr := self maybeExternalAddressOf: rcvr startingAt: byteOffset size: byteSize.
	addr = 0 ifTrue: [^self primitiveFailFor: PrimErrBadArgument].
	
	value := isSigned 
		ifTrue:[objectMemory signed64BitValueOf: valueOop]
		ifFalse:[objectMemory positive64BitValueOf: valueOop].
	
	self failed ifTrue:[ ^ self].

	byteSize < 8 ifTrue:
		[isSigned
			ifTrue:
				[max := 1 asUnsignedLongLong << (8 * byteSize - 1).
				(value >= (0 - max) and: [value < max]) ifFalse: [^self primitiveFailFor: PrimErrBadArgument]]
			ifFalse:
				[value asUnsignedLongLong < (1 asUnsignedLongLong << (8 * byteSize)) ifFalse: [^self primitiveFailFor: PrimErrBadArgument]]].
	byteSize <= 2
		ifTrue:
			[byteSize = 1
				ifTrue: [objectMemory byteAt: addr put: value]
				ifFalse: [objectMemory unalignedShortAt: addr put: value]]
		ifFalse:
			[byteSize = 4
				ifTrue: [objectMemory unalignedLong32At: addr put: value]
				ifFalse: [objectMemory unalignedLong64At: addr put: value]].
	
	^ self methodReturnValue: valueOop
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitiveFindHandlerContext [
	"Primitive. Search up the context stack for the next method context marked
	 for exception handling starting at the receiver. Return nil if none found"
	| handlerOrNilOrZero |
	self writeBackHeadFramePointers.
	handlerOrNilOrZero := self
							findMethodWithPrimitive: 199
							FromContext: self stackTop
							UpToContext: objectMemory nilObject.
	handlerOrNilOrZero = 0 ifTrue:
		[handlerOrNilOrZero := objectMemory nilObject].
	self pop: 1 thenPush: handlerOrNilOrZero
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitiveFindNextUnwindContext [
	"Primitive. Search up the context stack for the next method context marked for unwind
	 handling from the receiver up to but not including the argument. Return nil if none found."
	| stopContext calleeContext handlerOrNilOrZero |
	<var: #theFP type: #'char *'>
	stopContext := self stackTop.
	calleeContext := self stackValue: 1.
	(stopContext = objectMemory nilObject or: [objectMemory isContext: stopContext]) ifFalse:
		[^self primitiveFail].
	"The following should never be true, but developing full blocks, early in September
	 2016 we were seeing invalid invocations of this primitive..  Hence the assert:"
	self assert: stopContext ~= calleeContext.
	self writeBackHeadFramePointers.
	(self isStillMarriedContext: calleeContext)
		ifTrue:
			[| theFP |
			 theFP := self frameOfMarriedContext: calleeContext.
			 (self isBaseFrame: theFP)
				ifTrue:
					[handlerOrNilOrZero := self findMethodWithPrimitive: 198
												FromContext: (self frameCallerContext: theFP)
												UpToContext: stopContext]
				ifFalse:
					[handlerOrNilOrZero :=  self findMethodWithPrimitive: 198
												FromFP: (self frameCallerFP: theFP)
												UpToContext: stopContext]]
		ifFalse:
			[| startContext |
			 startContext := objectMemory fetchPointer: SenderIndex ofObject: calleeContext.
			 (objectMemory isContext: startContext)
				ifTrue:
					[handlerOrNilOrZero := self findMethodWithPrimitive: 198
												FromContext: startContext
												UpToContext: stopContext]
				ifFalse:
					[handlerOrNilOrZero := 0]].
	handlerOrNilOrZero = 0 ifTrue:
		[handlerOrNilOrZero := objectMemory nilObject].
	self pop: 2 thenPush: handlerOrNilOrZero
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveFlushCacheByMethod [
	"The receiver is a compiledMethod.  Clear all entries in the method lookup cache that refer to this method, presumably because it has been redefined, overridden or removed."
	self flushMethodCacheForMethod: self stackTop
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveFlushCacheBySelector [
	"The receiver is a message selector.  Clear all entries in the method lookup cache
	 with this selector, presumably because an associated method has been redefined."
	| selector probe |
	selector := self stackTop.
	probe := 0.
	1 to: MethodCacheEntries do:
		[:i | (methodCache at: probe + MethodCacheSelector) = selector ifTrue:
			[methodCache at: probe + MethodCacheSelector put: 0].
		probe := probe + MethodCacheEntrySize].
	(selector = (self specialSelector: 16) "at:"
	 or: [selector = (self specialSelector: 17) "at:put:"]) ifTrue:
		[self flushAtCache]
]

{ #category : 'memory space primitives' }
StackInterpreterPrimitives >> primitiveFullGC [
	"Do a full garbage collection.  In SqueakV3ObjectMemory, answer the number
	 of bytes available (including swap space if dynamic memory management is
	 supported).  In Spur, answer the size of the largest free chunk."

	self writeBackHeadFramePointers.
	super primitiveFullGC
]

{ #category : 'I/O primitives' }
StackInterpreterPrimitives >> primitiveGetCurrentWorkingDirectory [
	
	<export: true>
	<var: #aCString type: #'char *'>
	
	| aCString |
	
	aCString := self cCoerce: (self alloca: 255 + 1) to: #'char *'.

	(self ioGetCurrentWorkingDirectory: aCString maxLength: 255 + 1) = -1 
		ifTrue: [ ^ self primitiveFail ].

	self pop: argumentCount+1 thenPush: (objectMemory stringForCString: aCString).
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveGetVMParameter: index [ 
	"See primitiveVMParameter method comment.
		Return an OOP if success.
		Return nil if no argument is available for the index"
	index caseOf: {
			[1]  ->	[^self positiveMachineIntegerFor: objectMemory oldSpaceSize].
			[2]  ->	[^objectMemory integerObjectOf: objectMemory newSpaceSize].
			[3]  ->	[^self positiveMachineIntegerFor: objectMemory totalMemorySize].
			[6]  ->	[^objectMemory integerObjectOf: objectMemory tenuringThreshold].
			[7]  ->	[^objectMemory integerObjectOf: objectMemory statFullGCs].
			[8]  ->	[^objectMemory integerObjectOf: objectMemory statFullGCUsecs + 500 // 1000].
			[9]  ->	[^objectMemory integerObjectOf: objectMemory statScavenges].
			[10] ->	[^objectMemory integerObjectOf: objectMemory statScavengeGCUsecs + 500 // 1000].
			[11] ->	[^objectMemory integerObjectOf: objectMemory statTenures].
			[12] ->	[^objectMemory integerObjectOf: objectMemory maxSlotsForNewSpaceAlloc ]. 
			[13] ->	[^ConstZero]. "Was JITTER VM info"
			[14] ->	[^ConstZero]. "Was JITTER VM info"
			[15] ->	[^ConstZero]. "Was JITTER VM info"
			[16] ->	[^self positive64BitIntegerFor: statIdleUsecs].
			[17] ->	[^(SistaVM and: [self isCog])
						ifTrue: [objectMemory floatObjectOf: self getCogCodeZoneThreshold]
						ifFalse: [ConstZero]].
			[18] ->	[^objectMemory integerObjectOf: objectMemory statCompactionUsecs + 500 // 1000].
			[19] ->	[^objectMemory integerObjectOf: objectMemory scavengeThresholdAsExtent].
			[20] ->	[^objectMemory positive64BitIntegerFor: self ioUTCStartMicroseconds].
			[21] ->	[^objectMemory integerObjectOf: objectMemory rootTableCount].
			[22] ->	[^objectMemory integerObjectOf: objectMemory statRootTableOverflows].
			[23] ->	[^objectMemory integerObjectOf: extraVMMemory].
			[24] ->	[^objectMemory integerObjectOf: objectMemory shrinkThreshold].
			[25] ->	[^objectMemory integerObjectOf: objectMemory growHeadroom].
			[26] ->	[^objectMemory integerObjectOf: self ioHeartbeatMilliseconds].
			[27] ->	[^objectMemory integerObjectOf: objectMemory statMarkCount].
			[28] ->	[^objectMemory integerObjectOf: objectMemory statSweepCount].
			[29] ->	[^objectMemory integerObjectOf: objectMemory statMkFwdCount].
			[30] ->	[^objectMemory integerObjectOf: objectMemory statCompMoveCount].
			[31] ->	[^objectMemory integerObjectOf: objectMemory statGrowMemory].
			[32] ->	[^objectMemory integerObjectOf: objectMemory statShrinkMemory].
			[33] ->	[^objectMemory integerObjectOf: objectMemory statRootTableCount].
			[34] ->	[^objectMemory positive64BitIntegerFor: objectMemory currentAllocatedBytes].
			[35] ->	[^objectMemory integerObjectOf: objectMemory statSurvivorCount].
			[36] ->	[^objectMemory integerObjectOf: (self microsecondsToMilliseconds: objectMemory statGCEndUsecs)].
			[37] ->	[^objectMemory integerObjectOf: objectMemory statSpecialMarkCount].
			[38] ->	[^objectMemory integerObjectOf: objectMemory statIGCDeltaUsecs + 500 // 1000].
			[39] ->	[^ConstZero]. "free"
			[40] ->	[^objectMemory integerObjectOf: objectMemory wordSize].
			[41] ->	[^objectMemory integerObjectOf: self imageFormatVersion].
			[42] ->	[^objectMemory integerObjectOf: numStackPages].
			[43] ->	[^objectMemory integerObjectOf: desiredNumStackPages].
			[44] ->	[^objectMemory integerObjectOf: objectMemory edenBytes].
			[45] ->	[^objectMemory integerObjectOf: desiredEdenBytes].
			[46] ->	[^self getCogCodeSize].
			[47] ->	[^self getDesiredCogCodeSize].
			[48] ->	[^self getCogVMFlags].
			[49] ->	[^objectMemory integerObjectOf: self ioGetMaxExtSemTableSize].
			[52] ->	[^objectMemory integerObjectOf: objectMemory rootTableCapacity].
			[53] ->	[^objectMemory integerObjectOf: objectMemory numSegments].
			[54] ->	[^objectMemory integerObjectOf: objectMemory freeSize].
			[55] ->	[^objectMemory floatObjectOf: objectMemory getHeapGrowthToSizeGCRatio].
			[56] ->	[^self positive64BitIntegerFor: statProcessSwitch].
			[57] ->	[^ConstZero "free"].
			[58] ->	[^self positive64BitIntegerFor: statForceInterruptCheck].
			[59] ->	[^self positive64BitIntegerFor: statCheckForEvents].
			[60] ->	[^self positive64BitIntegerFor: statStackOverflow].
			[61] ->	[^self positive64BitIntegerFor: statStackPageDivorce].
			[62] ->	[^self getCodeCompactionCount].
			[63] ->	[^self getCodeCompactionMSecs].
			[64] ->	[^self getCogMethodCount].
			[65] ->	[^self getCogVMFeatureFlags].
			[66] ->	[^objectMemory integerObjectOf: self stackPageByteSize].
			[67] ->	[^objectMemory integerObjectOf: objectMemory maxOldSpaceSize].
			[68] ->	[^objectMemory floatObjectOf: stackPages statAverageLivePagesWhenMapping].
			[69] ->	[^objectMemory integerObjectOf: stackPages statMaxPageCountWhenMapping].
			[70] ->	[^objectMemory integerObjectOf: (self cCode: 'VM_PROXY_MAJOR' inSmalltalk: [self class vmProxyMajorVersion])].
			[71] ->	[^objectMemory integerObjectOf: (self cCode: 'VM_PROXY_MINOR' inSmalltalk: [self class vmProxyMinorVersion])].
			[72] ->	[^objectMemory integerObjectOf: objectMemory statMarkUsecs + 500 // 1000].
			[73] ->	[^objectMemory integerObjectOf: objectMemory statSweepUsecs + 500 // 1000].
			[74] ->	[^objectMemory integerObjectOf: objectMemory statMaxAllocSegmentTime + 500 // 1000].
			[75] ->	[^self getMethodCompilationCount]. 
			[76] ->	[^self getMethodCompilationMSecs]. 
			[77] ->	[^self getBlockCompilationCount]. 
			[78] ->	[^self getBlockCompilationMSecs].
			[79] ->  [^objectMemory integerObjectOf: self getImageVersion ].
			[80] ->  [^objectMemory integerObjectOf: 
								objectMemory getFromOldSpaceRememberedSet rememberedSetSize].
			[81] ->  [^objectMemory integerObjectOf: 
								objectMemory getFromOldSpaceRememberedSet rememberedSetLimit].
			[82] ->  [^objectMemory integerObjectOf: 
								objectMemory getFromPermToOldSpaceRememberedSet rememberedSetSize].
			[83] ->  [^objectMemory integerObjectOf: 
								objectMemory getFromPermToOldSpaceRememberedSet rememberedSetLimit].
			[84] ->  [^objectMemory integerObjectOf: 
								objectMemory getFromPermToNewSpaceRememberedSet rememberedSetSize].
			[85] ->  [^objectMemory integerObjectOf: 
								objectMemory getFromPermToNewSpaceRememberedSet rememberedSetLimit].
			[86] ->  [^ objectMemory getAvoidSearchingSegmentsWithPinnedObjects ifTrue: [ objectMemory trueObject ] ifFalse: [objectMemory falseObject]]}
		otherwise: [^nil]
]

{ #category : 'memory space primitives' }
StackInterpreterPrimitives >> primitiveIncrementalGC [
	"Do a quick, incremental garbage collection and return the number of bytes immediately available.
	 (Note: more space may be made available by doing a full garbage collection."

	self writeBackHeadFramePointers.
	super primitiveIncrementalGC
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveInstVarAt [
	| index rcvr hdr fmt totalLength fixedFields value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1 "e.g. object:instVarAt:"
		and: [objectMemory isOopForwarded: rcvr]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	(objectMemory isImmediate: rcvr) ifTrue: [^self primitiveFailFor: PrimErrInappropriate].
	index := objectMemory integerValueOf: index.
	hdr := objectMemory baseHeader: rcvr.
	fmt := objectMemory formatOfHeader: hdr.
	totalLength := objectMemory lengthOf: rcvr format: fmt.
	fixedFields := objectMemory fixedFieldsOf: rcvr format: fmt length: totalLength.
	(index >= 1 and: [index <= fixedFields]) ifFalse:
		[^self primitiveFailFor: PrimErrBadIndex].
	(fmt = objectMemory indexablePointersFormat
	 and: [objectMemory isContextHeader: hdr])
		ifTrue: [value := self instVar: index - 1 ofContext: rcvr]
		ifFalse: [value := self subscript: rcvr with: index format: fmt].
	self pop: argumentCount + 1 thenPush: value
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveInstVarAtPut [
	| newValue index rcvr hdr fmt totalLength fixedFields |
	newValue := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 2 "e.g. object:instVarAt:put:"
		and: [objectMemory isOopForwarded: rcvr]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	(objectMemory isImmediate: rcvr) ifTrue:
		[^self primitiveFailFor: PrimErrBadReceiver].
	(objectMemory isObjImmutable: rcvr) ifTrue:
		[^self primitiveFailFor: PrimErrNoModification].
	index := objectMemory integerValueOf: index.
	hdr := objectMemory baseHeader: rcvr.
	fmt := objectMemory formatOfHeader: hdr.
	totalLength := objectMemory lengthOf: rcvr format: fmt.
	fixedFields := objectMemory fixedFieldsOf: rcvr format: fmt length: totalLength.
	(index >= 1 and: [index <= fixedFields]) ifFalse:
		[^self primitiveFailFor: PrimErrBadIndex].
	(fmt = objectMemory indexablePointersFormat
	 and: [objectMemory isContextHeader: hdr])
		ifTrue: [self instVar: index - 1 ofContext: rcvr put: newValue]
		ifFalse: [self subscript: rcvr with: index storing: newValue format: fmt].
	self pop: argumentCount + 1 thenPush: newValue
]

{ #category : 'perm - space' }
StackInterpreterPrimitives >> primitiveIsInPermSpace [

	| rcvr |

	rcvr := self stackTop.		
	self pop: argumentCount + 1 thenPushBool: (objectMemory isPermanent: rcvr).
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadBoolean8FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory booleanObjectOf: value ~= 0)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadBoolean8FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory booleanObjectOf: value ~= 0)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadChar16FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 1) or: [byteSize < 2]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint16AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory characterObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadChar16FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint16AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory characterObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadChar32FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint32AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory characterObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadChar32FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint32AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory characterObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadChar8FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory characterObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadChar8FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory characterObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadFloat32FromBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #float >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self singleFloatAtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory floatObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadFloat32FromExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #float >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self singleFloatAtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory floatObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadFloat64FromBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #double >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 7) or: [byteSize < 8]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self floatAtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory floatObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadFloat64FromExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #double >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self floatAtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory floatObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt16FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 1) or: [byteSize < 2]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self int16AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt16FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self int16AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt32FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self int32AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory signed32BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt32FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self int32AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory signed32BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt64FromBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #sqLong >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 7) or: [byteSize < 8]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self int64AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory signed64BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt64FromExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #sqLong >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self int64AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory signed64BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt8FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self int8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadInt8FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self int8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadPointerFromBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #'char*' >
	
	| index rcvr bytes value byteSize object |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - (BytesPerWord  - 1)) or: [byteSize < BytesPerWord]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self pointerAtPointer: bytes + index.
	object := objectMemory instantiateClass: objectMemory classExternalAddress indexableSize: BytesPerWord.
	self pointerAtPointer: (objectMemory firstIndexableField: object) put: value.
	
	self pop: argumentCount + 1 thenPush: object
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadPointerFromExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #'char*' >
	
	| index rcvr bytes value object |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self pointerAtPointer: bytes + index.
	object := objectMemory instantiateClass: objectMemory classExternalAddress indexableSize: BytesPerWord.
	self pointerAtPointer: (objectMemory firstIndexableField: object) put: value.
	
	self pop: argumentCount + 1 thenPush: object
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveLoadSymbolFromModule [
	"Attempt to find the address of a symbol in a loaded library."

	| symbol module moduleHandle address oop symbolString symbolStringSize |

	<export: true>
	<var: #address type: #'void *'>
	<var: #symbolString type: #'char *'>
	
	self methodArgumentCount = 2 ifFalse:
		[^self primitiveFailFor: PrimErrBadNumArgs].	

	module := self stackValue: 0.
	symbol := self stackValue: 1.

	(objectMemory isBytes: symbol)
		ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	(objectMemory nilObject = module)
		ifFalse: [ (objectMemory nilObject = module or: [objectMemory isBytes: module])
							ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ].
					
						moduleHandle := self loadModuleByName: module.
						self failed ifTrue:[ ^self ]].


	symbolString := objectMemory firstIndexableField: symbol.
	symbolStringSize := objectMemory byteSizeOf: symbol.

	address := self
					ioLoadSymbol: (self cCoerce: symbolString to: #sqInt)
					OfLength: symbolStringSize
					FromModule: moduleHandle.
	
	address = 0 ifTrue:
		[^self primitiveFailFor: PrimErrNotFound].
	
	oop := self newExternalAddressWithValue: address.
	
	^self methodReturnValue: oop
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt16FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 1) or: [byteSize < 2]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint16AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt16FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint16AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt32FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint32AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory positive32BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt32FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint32AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory positive32BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt64FromBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #usqLong >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 7) or: [byteSize < 8]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint64AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory positive64BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt64FromExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #usqLong >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint64AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory positive64BitIntegerFor: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt8FromBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value byteSize |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	value := self uint8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveLoadUInt8FromExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value |
	index := self stackTop.
	rcvr := self stackValue: 1.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 1]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	value := self uint8AtPointer: bytes + index.
	self pop: argumentCount + 1 thenPush: (objectMemory integerObjectOf: value)
	
]

{ #category : 'process primitives' }
StackInterpreterPrimitives >> primitiveLongRunningPrimitive [
	"Primitive. Answer an Array with the current long-running primitive method identified by
	 the heartbeat, the minimum number of milliseconds it was active for, and the milliseconds
	 of GC activity there-in, or nil if none.  Since the longRunningPrimitiveCheckMethod is
	 sampled at interrupt time be careful to validate it before returning it."
	<export: true>
	| lrpcm result primms gcms |
	self methodArgumentCount = 0 ifFalse:
		[^self primitiveFail].
	self sqLowLevelMFence.
	(longRunningPrimitiveStopUsecs > longRunningPrimitiveStartUsecs "a hit"
	 and: [(lrpcm := longRunningPrimitiveCheckMethod) ~= nil			"there is a method"
	 and: [(self addressCouldBeObj: lrpcm)								"method looks valid"
	 and: [(self isFreeObject: lrpcm) not
	 and: [(self isCompiledMethod: lrpcm)]]]])
		ifTrue: [result := objectMemory instantiateClass: (objectMemory splObj: ClassArray) indexableSize: 3.
				primms := (longRunningPrimitiveStopUsecs - longRunningPrimitiveStartUsecs) + 500 // 1000.
				
				gcms := longRunningPrimitiveGCUsecs + 500 // 1000.
				objectMemory storePointer: 0 ofObject: result withValue: lrpcm.
				objectMemory storePointerUnchecked: 1 ofObject: result withValue: (objectMemory integerObjectOf: primms).
				objectMemory storePointerUnchecked: 2 ofObject: result withValue: (objectMemory integerObjectOf: gcms)]
		ifFalse: [result := objectMemory nilObject].
	self pop: 1 thenPush: result.
	self voidLongRunningPrimitive: 'get'
]

{ #category : 'process primitives' }
StackInterpreterPrimitives >> primitiveLongRunningPrimitiveSemaphore [
	"Primitive. Install the semaphore to be used for collecting long-running primitives, 
	 or nil if no semaphore should be used."
	| sema |
	<export: true>
	sema := self stackValue: 0.
	((objectMemory isIntegerObject: sema)
	or: [self methodArgumentCount ~= 1]) ifTrue:
		[^self primitiveFail].
	sema = objectMemory nilObject
		ifTrue:
			[longRunningPrimitiveCheckSemaphore := nil]
		ifFalse:
			[(objectMemory isSemaphoreOop: sema) ifFalse:
				[^self primitiveFail].
			 longRunningPrimitiveCheckSemaphore := sema].
	self voidLongRunningPrimitive: 'install'.
	self pop: 1
]

{ #category : 'perm - space' }
StackInterpreterPrimitives >> primitiveMoveToPermSpace [

	| rcvr permObject |
	rcvr := self stackTop.
	
	(objectMemory getMemoryMap isPermanentObject: rcvr)
		ifTrue: [ ^ self ].
	
	permObject := objectMemory moveToPermSpace: rcvr.	
	self successful ifFalse: [ ^ self ].
	
	self pop: argumentCount + 1 thenPush: permObject.
]

{ #category : 'perm - space' }
StackInterpreterPrimitives >> primitiveMoveToPermSpaceAllOldObjects [
	
	objectMemory moveToPermSpaceAllOldObjects
]

{ #category : 'perm - space' }
StackInterpreterPrimitives >> primitiveMoveToPermSpaceInBulk [

	| rcvr |
	rcvr := self stackTop.
	
	(objectMemory isArrayNonImm: rcvr)
		ifFalse: [ 
			self primitiveFailFor: PrimErrBadReceiver. 
			^ self].
	
	objectMemory moveToPermSpaceInBulk: rcvr.	
	self successful ifFalse: [ ^ self ].
	
	self pop: argumentCount + 1 thenPush: rcvr.
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveObjectPointsTo [
	"This primitive is assumed to be fast (see e.g. MethodDictionary>>includesKey:) so make it so.
	 N.B.  Works forrectly for cogged methods too."
	| rcvr thang header fmt numSlots methodHeader |
	thang := self stackTop.
	rcvr := self stackValue: 1.
	(objectMemory isImmediate: rcvr) ifTrue:
		[^self pop: 2 thenPushBool: false].

	"Inlined version of lastPointerOf: for speed in determining if rcvr is a context."
	header := objectMemory baseHeader: rcvr.
	fmt := objectMemory formatOfHeader: header.
	(objectMemory isPointersFormat: fmt)
		ifTrue:
			[(fmt = objectMemory indexablePointersFormat
			  and: [objectMemory isContextHeader: header]) 
				ifTrue:
	 				[(self isMarriedOrWidowedContext: rcvr) ifTrue:
						[self writeBackHeadFramePointers.
						 (self isStillMarriedContext: rcvr) ifTrue:
							[^self pop: 2
									thenPushBool: (self marriedContext: rcvr
														pointsTo: thang
														stackDeltaForCurrentFrame: 2)]].
					"contexts end at the stack pointer"
					numSlots := CtxtTempFrameStart + (self fetchStackPointerOf: rcvr)]
				ifFalse:
					[numSlots := objectMemory numSlotsOf: rcvr]]
		ifFalse:
			[fmt < objectMemory firstCompiledMethodFormat "no pointers" ifTrue:
				[^self pop: 2 thenPushBool: false].
			"CompiledMethod: contains both pointers and bytes:"
			methodHeader := objectMemory methodHeaderOf: rcvr.
			methodHeader = thang ifTrue: [^self pop: 2 thenPushBool: true].
			numSlots := (objectMemory literalCountOfMethodHeader: methodHeader) + LiteralStart].

	self assert: numSlots - 1 * objectMemory bytesPerOop + objectMemory baseHeaderSize = (objectMemory lastPointerOf: rcvr).
	objectMemory baseHeaderSize
		to: numSlots - 1 * objectMemory bytesPerOop + objectMemory baseHeaderSize
		by: objectMemory bytesPerOop
		do: [:i|
			(objectMemory longAt: rcvr + i) = thang ifTrue:
				[^self pop: 2 thenPushBool: true]].
	self pop: 2 thenPushBool: false
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitivePerform [

	<returnTypeC: #void>
	| newReceiver lookupClassTag performMethod |
	performMethod := newMethod.
	messageSelector := self stackValue: argumentCount - 1.
	newReceiver := self stackValue: argumentCount.

	"NOTE: the following lookup may fail and be converted to #doesNotUnderstand:,
	 so we must adjust argumentCount and slide args now, so that will work."

	"Slide arguments down over selector"
	argumentCount := argumentCount - 1.
	argumentCount to: 1 by: -1 do: [ :i | 
		stackPages
			unsignedLongAt: stackPointer + (i * objectMemory wordSize)
			put: (stackPages unsignedLongAt: stackPointer + ((i - 1) * objectMemory wordSize))].
	self pop: 1.
	lookupClassTag := objectMemory fetchClassTagOf: newReceiver.
	self sendBreakpoint: messageSelector receiver: newReceiver.
	self printSends ifTrue: [ 
		self
			printActivationNameForSelector: messageSelector
			startClass: (objectMemory classForClassTag: lookupClassTag);
			cr ].
	self findNewMethodInClassTag: lookupClassTag.

	"Only test CompiledMethods for argument count - other objects will have to take their chances"
	((objectMemory isOopCompiledMethod: newMethod) and: [ 
		 (self argumentCountOf: newMethod) = argumentCount ]) ifFalse: [ "Slide the args back up (sigh) and re-insert the selector."
		self unPop: 1.
		1 to: argumentCount by: 1 do: [ :i | 
			stackPages
				unsignedLongAt: stackPointer + (i - 1 * objectMemory wordSize)
				put:
				(stackPages unsignedLongAt: stackPointer + (i * objectMemory wordSize)) ].
		stackPages
			unsignedLongAt: stackPointer + (argumentCount * objectMemory wordSize)
			put: messageSelector.
		argumentCount := argumentCount + 1.
		newMethod := performMethod.
		"Must reset primitiveFunctionPointer for checkForAndFollowForwardedPrimitiveState"
		primitiveFunctionPointer := #primitivePerform.
		^ self primitiveFailFor: PrimErrBadNumArgs ].

	self executeNewMethod.
	"Recursive xeq affects primErrorCode"
	self initPrimCall
]

{ #category : 'memory space primitives' }
StackInterpreterPrimitives >> primitivePin [
	"Pin or unpin the receiver, i.e. make it immobile or mobile, based on the argument.
	 Answer whether the object was already pinned. N.B. pinning does *not* prevent
	 an object from being garbage collected."
	| obj boolean wasPinned |
	obj := self stackValue: 1.
	((objectMemory isImmediate: obj)
	 or: [objectMemory isForwarded: obj]) ifTrue:
		[^self primitiveFailFor: PrimErrBadReceiver].

	boolean := self stackTop.
	(boolean = objectMemory falseObject
	 or: [boolean = objectMemory trueObject]) ifFalse:
		[^self primitiveFailFor: PrimErrBadArgument].

	(objectMemory isPinned: obj)
		ifTrue:
			[wasPinned := objectMemory trueObject.
			 boolean ~= wasPinned ifTrue:
				[objectMemory setIsPinnedOf: obj to: false]]
		ifFalse:
			[wasPinned := objectMemory falseObject.
			 boolean = objectMemory trueObject ifTrue:
				[((objectMemory isContext: obj)
				  and: [self isStillMarriedContext: obj]) ifTrue:
					[^self primitiveFailFor: PrimErrBadReceiver].
				 (objectMemory pinObject: obj) = 0 ifTrue:
					[^self primitiveFailFor: PrimErrNoMemory]]].
	
	self pop: argumentCount + 1 thenPush: wasPinned
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveSameThreadCallout [
	"Because of Slang restrictions, making FFI optional requires cutting the primitive in two different methods. Otherwise slang will unconditionally do all local declarations which may refer to invalid types if FFI is not enabled.
	
	Method primitiveSameThreadCallout checks if the feature is available. If so, it calls the actual implementation: doPrimitiveSameThreadCallout."
	<export: true>
	
	self cppIf: FEATURE_FFI ifTrue: [
		self doPrimitiveSameThreadCallout.
	] ifFalse: [ 
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'memory space primitives' }
StackInterpreterPrimitives >> primitiveSetGCSemaphore [
	"Primitive. Indicate the semaphore to be signalled for upon garbage collection"
	| index |
	<export: true>
	index := self stackIntegerValue: 0.
	self successful ifTrue:[
		gcSemaphoreIndex := index.
		self pop: argumentCount.
	]
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveSetVMParameter: index arg: argOop [
	"See primitiveVMParameter method comment"

	| arg result |
	"argOop read & checks; in most cases this is an integer parameter.  In some it is either an integer or a Float"
	index
		caseOf: {
				([ 17 ] -> [
					 ((objectMemory isFloatInstance: argOop) or: [
						  objectMemory isIntegerObject: argOop ]) ifFalse: [
						 ^ self primitiveFailFor: PrimErrBadArgument ] ]).
				([ 55 ] -> [
					 ((objectMemory isFloatInstance: argOop) or: [
						  objectMemory isIntegerObject: argOop ]) ifFalse: [
						 ^ self primitiveFailFor: PrimErrBadArgument ] ]).
				([ 68 ] -> [
					 ((objectMemory isFloatInstance: argOop) or: [
						  objectMemory isIntegerObject: argOop ]) ifFalse: [
						 ^ self primitiveFailFor: PrimErrBadArgument ] ]).
				([ 86 ] -> [
					 (objectMemory isBooleanObject: argOop) ifFalse: [
						 ^ self primitiveFailFor: PrimErrBadArgument ].
					 arg := objectMemory booleanValueOf: argOop ]) }
		otherwise: [
				(objectMemory isIntegerObject: argOop) ifFalse: [
					^ self primitiveFailFor: PrimErrBadArgument ].
				arg := objectMemory integerValueOf: argOop ].

	"assume failure, then set success for handled indices"
	self primitiveFailFor: PrimErrBadArgument.
	index
		caseOf: {
				([ 5 ] -> [ "Nothing?" ]).
				([ 6 ] -> [
					 result := objectMemory integerObjectOf:
						           objectMemory tenuringThreshold.
					 primFailCode := objectMemory tenuringThreshold: arg ]).
				([ 11 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory integerObjectOf:
								           objectMemory statTenures.
							 objectMemory statTenures: arg.
							 self initPrimCall ] ]).
				([ 12 ] -> [
					 result := objectMemory integerObjectOf:
						           objectMemory maxSlotsForNewSpaceAlloc.
					 objectMemory setMaxSlotsForNewSpaceAlloc: arg.
					 self initPrimCall ]).
				([ 17 ] -> [
					 (SistaVM and: [ self isCog ]) ifTrue: [
							 result := objectMemory floatObjectOf:
								           self getCogCodeZoneThreshold.
							 primFailCode := self setCogCodeZoneThreshold:
								                 (self noInlineLoadFloatOrIntFrom: argOop) ] ]).
				([ 23 ] -> [
					 result := objectMemory integerObjectOf: extraVMMemory.
					 extraVMMemory := arg.
					 self initPrimCall ]).
				([ 24 ] -> [
					 arg > 0 ifTrue: [
							 result := objectMemory integerObjectOf:
								           objectMemory shrinkThreshold.
							 objectMemory shrinkThreshold: arg.
							 self initPrimCall ] ]).
				([ 25 ] -> [
					 arg > 0 ifTrue: [
							 result := objectMemory integerObjectOf:
								           objectMemory growHeadroom.
							 objectMemory growHeadroom: arg.
							 self initPrimCall ] ]).
				([ 26 ] -> [
					 arg >= 0 ifTrue: [ "0 turns off the heartbeat"
							 result := objectMemory integerObjectOf:
								           self ioHeartbeatMilliseconds.
							 self ioSetHeartbeatMilliseconds: arg.
							 self initPrimCall ] ]).
				([ 34 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory positive64BitIntegerFor:
								           objectMemory currentAllocatedBytes.
							 objectMemory setCurrentAllocatedBytesTo: arg.
							 self initPrimCall ] ]).
				([ 43 ] -> [
					 (arg between: 0 and: 65535) ifTrue: [
							 result := objectMemory integerObjectOf: desiredNumStackPages.
							 desiredNumStackPages := arg.
							 self initPrimCall ] ]).
				([ 45 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory integerObjectOf: desiredEdenBytes.
							 desiredEdenBytes := arg.
							 self initPrimCall ] ]).
				([ 47 ] -> [
					 (self isCog and: [ arg between: 0 and: self maxCogCodeSize ])
						 ifTrue: [
								 result := objectMemory integerObjectOf:
									           self getDesiredCogCodeSize.
								 self setDesiredCogCodeSize: arg.
								 self initPrimCall ] ]).
				([ 48 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory integerObjectOf: self getCogVMFlags.
							 self initPrimCall. "i.e. setCogVMFlags: can fail"
							 self setCogVMFlags: arg ] ]).
				([ 49 ] -> [
					 (arg between: 0 and: 65535) ifTrue: [
							 result := objectMemory integerObjectOf:
								           self ioGetMaxExtSemTableSize.
							 self initPrimCall. "i.e. ioSetMaxExtSemTableSize: is allowed to fail"
							 self setMaxExtSemSizeTo: arg ] ]).
				([ 55 ] -> [
					 result := objectMemory floatObjectOf:
						           objectMemory getHeapGrowthToSizeGCRatio.
					 primFailCode := objectMemory setHeapGrowthToSizeGCRatio:
						                 (self noInlineLoadFloatOrIntFrom: argOop) ]).
				([ 67 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory integerObjectOf:
								           objectMemory maxOldSpaceSize.
							 primFailCode := objectMemory setMaxOldSpaceSize: arg ] ]).
				([ 68 ] -> [
					 result := objectMemory floatObjectOf:
						           stackPages statAverageLivePagesWhenMapping.
					 self initPrimCall. "i.e. statAverageLivePagesWhenMapping: is allowed to fail"
					 stackPages statAverageLivePagesWhenMapping:
						 (self noInlineLoadFloatOrIntFrom: argOop) ]).
				([ 69 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory integerObjectOf:
								           stackPages statMaxPageCountWhenMapping.
							 stackPages statMaxPageCountWhenMapping: arg.
							 self initPrimCall ] ]).
				([ 74 ] -> [
					 arg >= 0 ifTrue: [
							 result := objectMemory integerObjectOf:
								           objectMemory statMaxAllocSegmentTime + 500 // 1000.
							 objectMemory statMaxAllocSegmentTime: arg. "usually 0"
							 self initPrimCall ] ]).
				([ 79 ] -> [
					 (arg between: 0 and: 65535) ifTrue: [
							 result := objectMemory integerObjectOf: self getImageVersion.
							 self setImageVersion: arg.
							 self initPrimCall ] ]).
				([ 86 ] -> [
					 result := objectMemory
						           getAvoidSearchingSegmentsWithPinnedObjects
						           ifTrue: [ objectMemory trueObject ]
						           ifFalse: [ objectMemory falseObject ].

					 objectMemory setAvoidSearchingSegmentsWithPinnedObjects: arg.
					 self initPrimCall ]) }
		otherwise: [ ].

	self successful
		ifTrue: [ "return old value" self methodReturnValue: result ]
		ifFalse: [ "attempting to write a read-only or non-existent parameter"
			self primitiveFailFor: PrimErrInappropriate ]
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveSignalAtMilliseconds [
	"Cause the time semaphore, if one has been registered, to be
	 signalled when the microsecond clock is greater than or equal to
	 the given tick value. A tick value of zero turns off timer interrupts."
	| msecsObj msecs deltaMsecs sema |
	<var: #msecs type: #usqInt>
	<var: #deltaMsecs type: #sqLong>
	msecsObj := self stackTop.
	sema := self stackValue: 1.
	msecs := self positive32BitValueOf: msecsObj.
	
	self successful ifTrue:
		[(objectMemory isSemaphoreOop: sema) ifTrue:
			[objectMemory splObj: TheTimerSemaphore put: sema.
			 deltaMsecs := msecs - (self ioMSecs bitAnd: MillisecondClockMask).
			 deltaMsecs < 0 ifTrue:
				[deltaMsecs := deltaMsecs + MillisecondClockMask + 1].
			 nextWakeupUsecs := self ioUTCMicroseconds + (deltaMsecs * 1000).
			 ^self pop: 2].
		 sema = objectMemory nilObject ifTrue:
			[objectMemory
				storePointer: TheTimerSemaphore
				ofObject: objectMemory specialObjectsOop
				withValue: objectMemory nilObject.
			 nextWakeupUsecs := 0.
			 ^self pop: 2]].
	self primitiveFailFor: PrimErrBadArgument
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveSignalAtUTCMicroseconds [
	"Cause the time semaphore, if one has been registered, to be
	 signalled when the microsecond clock is greater than or equal to
	 the given tick value. A tick value of zero turns off timer interrupts."
	| usecsObj sema usecs |
	<var: #usecs type: #usqLong>
	usecsObj := self stackTop.
	sema := self stackValue: 1.
	usecs := self positive64BitValueOf: usecsObj.
	self successful ifTrue:
		[(objectMemory isSemaphoreOop: sema) ifTrue:
			[objectMemory splObj: TheTimerSemaphore put: sema.
			 nextWakeupUsecs := usecs.
			 ^self pop: 2].
		 sema = objectMemory nilObject ifTrue:
			[objectMemory
				storePointer: TheTimerSemaphore
				ofObject: objectMemory specialObjectsOop
				withValue: objectMemory nilObject.
			 nextWakeupUsecs := 0.
			 ^self pop: 2]].
	self primitiveFailFor: PrimErrBadArgument
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveSlotAt [
	"Answer a slot in an object.  This numbers all slots from 1, ignoring the distinction between
	 named and indexed inst vars.  In objects with both named and indexed inst vars, the named
	 inst vars precede the indexed ones.  In non-object indexed objects (objects that contain
	 bits, not object references) this primitive answers the raw integral value at each slot. 
	 e.g. for Strings it answers the character code, not the Character object at each slot."
	| index rcvr fmt numSlots |
	index := self stackTop.
	rcvr := self stackValue: 1.
	(objectMemory isIntegerObject: index) ifFalse:
		[^self primitiveFailFor: PrimErrBadArgument].
	(objectMemory isImmediate: rcvr) ifTrue:
		[^self primitiveFailFor: PrimErrBadReceiver].
	fmt := objectMemory formatOf: rcvr.
	index := (objectMemory integerValueOf: index) - 1.

	fmt <= objectMemory lastPointerFormat ifTrue:
		[numSlots := objectMemory numSlotsOf: rcvr.
		 (self asUnsigned: index) < numSlots ifTrue:
			[| value numLiveSlots |
			 (objectMemory isContextNonImm: rcvr)
				ifTrue:
					[self writeBackHeadFramePointers.
					 numLiveSlots := (self stackPointerForMaybeMarriedContext: rcvr) + CtxtTempFrameStart.
					 value := (self asUnsigned: index) < numLiveSlots
								ifTrue: [self instVar: index ofContext: rcvr]
								ifFalse: [objectMemory nilObject]]
				ifFalse:
					[value := objectMemory fetchPointer: index ofObject: rcvr].
			 self pop: argumentCount + 1 thenPush: value.
			 ^0].
		 ^self primitiveFailFor: PrimErrBadIndex].

	fmt >= objectMemory firstByteFormat ifTrue:
		[fmt >= objectMemory firstCompiledMethodFormat ifTrue:
			[^self primitiveFailFor: PrimErrUnsupported].
		 numSlots := objectMemory numBytesOfBytes: rcvr.
		 (self asUnsigned: index) < numSlots ifTrue:
			[self pop: argumentCount + 1 thenPushInteger: (objectMemory fetchByte: index ofObject: rcvr).
			 ^0].
		 ^self primitiveFailFor: PrimErrBadIndex].

	fmt >= objectMemory firstShortFormat ifTrue:
		[numSlots := objectMemory num16BitUnitsOf: rcvr.
		 (self asUnsigned: index) < numSlots ifTrue:
			[self pop: argumentCount + 1 thenPushInteger: (objectMemory fetchUnsignedShort16: index ofObject: rcvr).
			 ^0].
		 ^self primitiveFailFor: PrimErrBadIndex].

	fmt = objectMemory sixtyFourBitIndexableFormat ifTrue:
		[numSlots := objectMemory num64BitUnitsOf: rcvr.
		 (self asUnsigned: index) < numSlots ifTrue:
			[self pop: argumentCount + 1
				thenPush: (self positive64BitIntegerFor: (objectMemory fetchLong64: index ofObject: rcvr)).
			 ^0].
		 ^self primitiveFailFor: PrimErrBadIndex].

	fmt >= objectMemory firstLongFormat ifTrue:
		[numSlots := objectMemory num32BitUnitsOf: rcvr.
		 (self asUnsigned: index) < numSlots ifTrue:
			[self pop: argumentCount + 1
				thenPush: (self positive32BitIntegerFor: (objectMemory fetchLong32: index ofObject: rcvr)).
			 ^0].
		 ^self primitiveFailFor: PrimErrBadIndex].

	^self primitiveFailFor: PrimErrBadReceiver
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveSlotAtPut [

	"Assign a slot in an object.  This numbers all slots from 1, ignoring the distinction between
	 named and indexed inst vars.  In objects with both named and indexed inst vars, the named
	 inst vars precede the indexed ones.  In non-object indexed objects (objects that contain
	 bits, not object references) this primitive assigns a raw integral value at each slot."

	| newValue index rcvr fmt numSlots value |
	newValue := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	(objectMemory isIntegerObject: index) ifFalse: [ 
		^ self primitiveFailFor: PrimErrBadArgument ].
	(objectMemory isImmediate: rcvr) ifTrue: [ 
		^ self primitiveFailFor: PrimErrBadReceiver ].
	(objectMemory isObjImmutable: rcvr) ifTrue: [ 
		^ self primitiveFailFor: PrimErrNoModification ].

	fmt := objectMemory formatOf: rcvr.
	index := (objectMemory integerValueOf: index) - 1.

	fmt <= objectMemory lastPointerFormat ifTrue: [ 
		numSlots := objectMemory numSlotsOf: rcvr.
		(self asUnsigned: index) < numSlots ifTrue: [ 
			(objectMemory isContextNonImm: rcvr)
				ifTrue: [ 
				self instVar: index ofContext: rcvr put: newValue ]
				ifFalse: [ 
				objectMemory
					storePointer: index
					ofObject: rcvr
					withValue: newValue ].
			self pop: argumentCount + 1 thenPush: newValue.
			^ 0 ].
		^ self primitiveFailFor: PrimErrBadIndex ].

	value := self positiveMachineIntegerValueOf: newValue.
	self failed ifTrue: [ 
		primFailCode := PrimErrBadArgument.
		^ 0 ].

	fmt >= objectMemory firstByteFormat ifTrue: [ 
		fmt >= objectMemory firstCompiledMethodFormat ifTrue: [ 
			^ self primitiveFailFor: PrimErrUnsupported ].
		(self asUnsigned: value) > 16rFF ifTrue: [ 
			^ self primitiveFailFor: PrimErrBadArgument ].
		numSlots := objectMemory numBytesOfBytes: rcvr.
		(self asUnsigned: index) < numSlots ifTrue: [ 
			objectMemory storeByte: index ofObject: rcvr withValue: value.
			self pop: argumentCount + 1 thenPush: newValue.
			^ 0 ].
		^ self primitiveFailFor: PrimErrBadIndex ].

	fmt >= objectMemory firstShortFormat ifTrue: [ 
		(self asUnsigned: value) > 16rFFFF ifTrue: [ 
			^ self primitiveFailFor: PrimErrBadArgument ].
		numSlots := objectMemory num16BitUnitsOf: rcvr.
		(self asUnsigned: index) < numSlots ifTrue: [ 
			objectMemory storeShort16: index ofObject: rcvr withValue: value.
			self pop: argumentCount + 1 thenPush: newValue.
			^ 0 ].
		^ self primitiveFailFor: PrimErrBadIndex ].

	(objectMemory bytesPerOop = 8 and: [ 
		 fmt = objectMemory sixtyFourBitIndexableFormat ]) ifTrue: [ 
		numSlots := objectMemory num64BitUnitsOf: rcvr.
		(self asUnsigned: index) < numSlots ifTrue: [ 
			objectMemory storeLong64: index ofObject: rcvr withValue: value.
			self pop: argumentCount + 1 thenPush: newValue.
			^ 0 ].
		^ self primitiveFailFor: PrimErrBadIndex ].

	fmt >= objectMemory firstLongFormat ifTrue: [ 
		(objectMemory wordSize > 4 and: [ 
			 (self asUnsigned: value) > 16rFFFFFFFF ]) ifTrue: [ 
			^ self primitiveFailFor: PrimErrBadArgument ].
		numSlots := objectMemory num32BitUnitsOf: rcvr.
		(self asUnsigned: index) < numSlots ifTrue: [ 
			objectMemory storeLong32: index ofObject: rcvr withValue: value.
			self pop: argumentCount + 1 thenPush: newValue.
			^ 0 ].
		^ self primitiveFailFor: PrimErrBadIndex ].

	^ self primitiveFailFor: PrimErrBadReceiver
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreBoolean8IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 2 ]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	valueObject = objectMemory trueObject ifTrue: [
		value := 1
	] ifFalse: [
		valueObject = objectMemory falseObject
			ifTrue: [ value := 0 ]
			ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ]
	].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreBoolean8IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index)
	 or: [argumentCount > 2 ]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	valueObject = objectMemory trueObject ifTrue: [
		value := 1
	] ifFalse: [
		valueObject = objectMemory falseObject
			ifTrue: [ value := 0 ]
			ifFalse: [ ^ self primitiveFailFor: PrimErrBadArgument ]
	].
	
	self uint8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreChar16IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isCharacterObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory characterValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 1) or: [byteSize < 2]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint16AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreChar16IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isCharacterObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory characterValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint16AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreChar32IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isCharacterObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self characterValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint32AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreChar32IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isCharacterObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self characterValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint32AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreChar8IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isCharacterObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory characterValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreChar8IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isCharacterObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory characterValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreFloat32IntoBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #double >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isFloatObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory floatValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self singleFloatAtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreFloat32IntoExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #double >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isFloatObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory floatValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self singleFloatAtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreFloat64IntoBytes [
	<var: #bytes type: #'char*' >
	<var: #value type: #double >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isFloatObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory floatValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 7) or: [byteSize < 8]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self floatAtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreFloat64IntoExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #value type: #double >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isFloatObject: valueObject) not or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory floatValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self floatAtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt16IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 1) or: [byteSize < 2]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self int16AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt16IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self int16AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt32IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self signed32BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].

	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self int32AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt32IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self signed32BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self int32AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt64IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self signed64BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 7) or: [byteSize < 8]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self int64AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt64IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self signed64BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self int64AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt8IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self int8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreInt8IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self int8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStorePointerIntoBytes [
	<var: #bytes type: #'char*' >
	<var: #valueBytes type: #'char*' >
	
	| index rcvr bytes valueBytes valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 argumentCount > 2 ]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	valueBytes := objectMemory firstBytePointerOfDataObject: valueObject.
	valueBytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - (BytesPerWord  - 1)) or: [byteSize < BytesPerWord]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self pointerAtPointer: bytes + index put: (self pointerAtPointer: valueBytes).
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStorePointerIntoExternalAddress [
	<var: #bytes type: #'char*' >
	<var: #valueBytes type: #'char*' >
	
	| index rcvr bytes valueBytes valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 argumentCount > 2 ]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	valueBytes := objectMemory firstBytePointerOfDataObject: valueObject.
	valueBytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self pointerAtPointer: bytes + index put: (self pointerAtPointer: valueBytes).
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'object access primitives' }
StackInterpreterPrimitives >> primitiveStoreStackp [
	"Atomic store into context stackPointer. 
	Also ensures that any newly accessible cells are initialized to nil "
	| ctxt newStackp theFP thePage onCurrentPage stackp |
	<var: #theFP type: #'char *'>
	<var: #thePage type: #'StackPage *'>
	ctxt := self stackValue: 1.
	newStackp := self stackIntegerValue: 0.
	(self successful
	 and: [newStackp between: 0 and: (objectMemory numSlotsOf: ctxt) - CtxtTempFrameStart]) ifFalse:
		[^self primitiveFail].
	self writeBackHeadFramePointers.
	(self isStillMarriedContext: ctxt) ifTrue:
		[theFP := self frameOfMarriedContext: ctxt.
		 thePage := stackPages stackPageFor: theFP.
		 ((onCurrentPage := thePage = stackPage)
		 and: [theFP = framePointer]) ifTrue:
			[^self primitiveFail]. "Probably easy to do this right here right now (just move stackPointer).  But fail for now."
		 self divorceFrame: theFP andContext: ctxt.
		 onCurrentPage
			ifTrue:
				[self setStackPointersFromPage: stackPage]
			ifFalse:
				[self assert: stackPage = (stackPages stackPageFor: framePointer).
				 stackPages markStackPageMostRecentlyUsed: stackPage]].
	stackp := self fetchStackPointerOf: ctxt.
	"Nil any newly accessible cells"
	stackp + 1 to: newStackp do:
		[:i | objectMemory storePointerUnchecked: i + CtxtTempFrameStart - 1 ofObject: ctxt withValue: objectMemory nilObject].
	self storeStackPointerValue: newStackp inContext: ctxt.
	self ensureContextIsExecutionSafeAfterAssignToStackPointer: ctxt.
	self pop: 1
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt16IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	value < 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 1) or: [byteSize < 2]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint16AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt16IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	value < 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint16AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt32IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self positive32BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 3) or: [byteSize < 4]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint32AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt32IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self positive32BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint32AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt64IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self positive64BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= (byteSize - 7) or: [byteSize < 8]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint64AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt64IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := self positive64BitValueOf: valueObject.
	self failed ifTrue: [ ^ nil ].
	
	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint64AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt8IntoBytes [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject byteSize |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	value < 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	bytes := objectMemory firstBytePointerOfDataObject: rcvr.
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	byteSize := objectMemory numBytesOf: rcvr.
	(index < 0 or: [index >= byteSize]) ifTrue:
		[^self primitiveFailFor: PrimErrBadIndex].
	
	self uint8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'ffi - memory accessor primitives' }
StackInterpreterPrimitives >> primitiveStoreUInt8IntoExternalAddress [
	<var: #bytes type: #'char*' >
	
	| index rcvr bytes value valueObject |
	valueObject := self stackTop.
	index := self stackValue: 1.
	rcvr := self stackValue: 2.
	((objectMemory isNonIntegerObject: index) or: [
	 (objectMemory isNonIntegerObject: valueObject) or: [
	 argumentCount > 2 ]]) ifTrue:
		[^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	value := objectMemory integerValueOf: valueObject.
	value < 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	bytes := self pointerAtPointer: (objectMemory firstBytePointerOfDataObject: rcvr).
	bytes == 0 ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].
	
	self uint8AtPointer: bytes + index put: value.
	self pop: argumentCount + 1 thenPush: valueObject
	
]

{ #category : 'control primitives' }
StackInterpreterPrimitives >> primitiveTerminateTo [
	"Primitive. Terminate up the context stack from the receiver up to but not including
	 the argument, if previousContext is on my Context stack. Make previousContext my
	 sender. This prim has to shadow the code in ContextPart>terminateTo: to be correct."
	| thisCtx currentCtx aContextOrNil contextsFP contextsSP contextsIP nextCntx stackedReceiverOffset 
	  theFP newFP newSP pageToStopOn thePage frameAbove |
	<var: #contextsFP type: #'char *'>
	<var: #theFP type: #'char *'>
	<var: #newFP type: #'char *'>
	<var: #newSP type: #'char *'>
	<var: #contextsIP type: #usqInt>
	<var: #frameAbove type: #'char *'>
	<var: #contextsSP type: #'char *'>
	<var: #source type: #'char *'>
	<var: #pageToStopOn type: #'StackPage *'>
	<var: #thePage type: #'StackPage *'>

	aContextOrNil := self stackTop.
	(aContextOrNil = objectMemory nilObject or: [objectMemory isContext: aContextOrNil]) ifFalse:
		[^self primitiveFail].
	thisCtx := self stackValue: 1.
	thisCtx = aContextOrNil ifTrue:
		[^self primitiveFail].		

	"All stackPages need to have current head pointers to avoid confusion."
	self writeBackHeadFramePointers.

	"If we're searching for aContextOrNil it might be on a stack page.  Helps to know
	 if we can free a whole page or not, or if we can short-cut the termination."
	(aContextOrNil ~= objectMemory nilObject and: [self isStillMarriedContext: aContextOrNil])
		ifTrue: [contextsFP := self frameOfMarriedContext: aContextOrNil.
				pageToStopOn := stackPages stackPageFor: contextsFP]
		ifFalse: [pageToStopOn := 0].

	"if thisCtx is married ensure it is a base frame.  Then we can assign its sender."
	(self isStillMarriedContext: thisCtx)
		ifTrue:
			[theFP := self frameOfMarriedContext: thisCtx.
			 "Optimize terminating thisContext.  Move its frame down to be next to
			  aContextOrNil's frame. Common in the exception system and so helps to be fast."
			 (theFP = framePointer
			  and: [pageToStopOn = stackPage]) ifTrue:
				[(self frameCallerFP: theFP) ~= contextsFP ifTrue:
					[stackedReceiverOffset := self frameStackedReceiverOffset: theFP.
					 frameAbove := self findFrameAbove: contextsFP inPage: pageToStopOn.
					 contextsIP := (self frameCallerSavedIP: frameAbove) asUnsignedInteger.
					 newSP := self frameCallerSP: frameAbove.
					 newFP := newSP - stackedReceiverOffset - objectMemory wordSize.
					 theFP + stackedReceiverOffset
						to: stackPointer
						by: objectMemory wordSize negated
						do: [:source|
							newSP := newSP - objectMemory wordSize.
							stackPages unsignedLongAt: newSP put: (stackPages unsignedLongAt: source)].
					 stackPages unsignedLongAt: newFP + FoxSavedFP put: contextsFP.
					 stackPages unsignedLongAt: newFP + FoxCallerSavedIP put: contextsIP.
					 self assert: (objectMemory isContext: thisCtx).
					 objectMemory storePointerUnchecked: SenderIndex
						ofObject: thisCtx
						withValue: (self withSmallIntegerTags: newFP).
					 objectMemory storePointerUnchecked: InstructionPointerIndex
						ofObject: thisCtx
						withValue: (self withSmallIntegerTags: contextsFP).
					 framePointer := newFP.
					 stackPointer := newSP].
				self pop: 1.
				self assert: stackPage = stackPages mostRecentlyUsedPage.
				^nil].
			 theFP := self ensureIsBaseFrame: theFP. "May cause a GC!!"
			 currentCtx := self frameCallerContext: theFP.
			 "May also reclaim aContextOrNil's page, hence..."
			 (aContextOrNil ~= objectMemory nilObject and: [self isStillMarriedContext: aContextOrNil])
				ifTrue: [contextsFP := self frameOfMarriedContext: aContextOrNil.
						pageToStopOn := stackPages stackPageFor: contextsFP]
				ifFalse: [pageToStopOn := 0]]
		ifFalse:
			[currentCtx := objectMemory fetchPointer: SenderIndex ofObject: thisCtx].

	(self context: thisCtx hasSender: aContextOrNil) ifTrue:
		["Need to walk the stack freeing stack pages and nilling contexts."
		[currentCtx = aContextOrNil
		 or: [currentCtx = objectMemory nilObject]] whileFalse:
			[self assert: (objectMemory isContext: currentCtx).
			 (self isMarriedOrWidowedContext: currentCtx)
				ifTrue:
					[theFP := self frameOfMarriedContext: currentCtx.
					thePage := stackPages stackPageFor: theFP.
					"If externalEnsureIsBaseFrame: above has moved thisContext to its own stack
					 then we will always terminate to a frame on a different page.  But if we are
					 terminating some other context to a context somewhere on the current page
					 we must save the active frames above that context.  Things will look e.g. like this:
		thisCtx			499383332 s MethodContext(ContextPart)>resume:
						499380484 s BlockClosure>ensure:
						499377320 s MethodContext(ContextPart)>handleSignal:
						499373760 s MethodContext(ContextPart)>handleSignal:
						499372772 s MessageNotUnderstood(Exception)>signal
						499369068 s CodeSimulationTests(Object)>doesNotUnderstand: absentMethod
						499368708 s [] in CodeSimulationTests>testDNU
							(sender is 0xbffc2480 I CodeSimulationTests>runSimulated:)
						------------
		framePointer	0xbffc234c M MethodContext(ContextPart)>doPrimitive:method:receiver:args:
						0xbffc2378 M MethodContext(ContextPart)>tryPrimitiveFor:receiver:args:
						0xbffc23ac M MethodContext(ContextPart)>send:to:with:super:
						0xbffc23e4 M MethodContext(ContextPart)>send:super:numArgs:
						0xbffc2418 M MethodContext(InstructionStream)>interpretNextInstructionFor:
						0xbffc2434 M MethodContext(ContextPart)>step
						0xbffc2458 I MethodContext(ContextPart)>runSimulated:contextAtEachStep:
						------------
(499368708's sender)	0xbffc2480 I CodeSimulationTests>runSimulated:
						0xbffc249c M CodeSimulationTests>testDNU
						0xbffc24bc I CodeSimulationTests(TestCase)>performTest
						0xbffc24dc I [] in CodeSimulationTests(TestCase)>runCase
		aContextOrNil	0xbffc24fc M BlockClosure>ensure:
						0xbffc2520 I CodeSimulationTests(TestCase)>runCase
						0xbffc253c M [] in TestResult>runCase:
					When we find this case we move the frames above to a new page by making the
					frame above currentCtx a base frame, i.e. making 0xbffc2458 in the above example
					a base frame.  But in this iteration of the loop we don't move down a frame i.e. currentCtx
					doesn't change on this iteration."
					thePage = stackPage
						ifTrue:
							[frameAbove := self findFrameAbove: theFP inPage: thePage.
							self assert: frameAbove ~= 0.
							frameAbove := self ensureIsBaseFrame: frameAbove. "May cause a GC!! May also reclaim aContextOrNil's page, hence..."
							(aContextOrNil ~= objectMemory nilObject and: [self isStillMarriedContext: aContextOrNil])
								ifTrue: [contextsFP := self frameOfMarriedContext: aContextOrNil.
										pageToStopOn := stackPages stackPageFor: contextsFP]
								ifFalse: [pageToStopOn := 0]]
						ifFalse:
							[thePage = pageToStopOn
								ifTrue:
									["We're here.  Cut back the stack to aContextOrNil's frame,
									  push its instructionPointer if it's not already a head frame,
									  and we're done."
									 frameAbove := self findFrameAbove: contextsFP inPage: thePage.
									 frameAbove ~= 0 ifTrue:
										[contextsSP := (self frameCallerSP: frameAbove) - objectMemory wordSize.
										 stackPages unsignedLongAt: contextsSP put: (self frameCallerSavedIP: frameAbove).
										 self setHeadFP: contextsFP andSP: contextsSP inPage: thePage].
									 currentCtx := aContextOrNil]
								ifFalse:
									["We can free the entire page without further ado."
									 currentCtx := self frameCallerContext: thePage baseFP.
									 "for a short time invariant is violated; assert follows"
									 stackPages freeStackPageNoAssert: thePage]]]
				ifFalse:
					[nextCntx := objectMemory fetchPointer: SenderIndex ofObject: currentCtx.
					 self markContextAsDead: currentCtx.
					 currentCtx := nextCntx]]].
	self assert: stackPages pageListIsWellFormed.
	(self isMarriedOrWidowedContext: thisCtx)
		ifTrue:
			[self assert: (self checkIsStillMarriedContext: thisCtx currentFP: framePointer).
			 self assert: (self isBaseFrame: (self frameOfMarriedContext: thisCtx)).
			 theFP := self frameOfMarriedContext: thisCtx.
			 self frameCallerContext: theFP put: aContextOrNil]
		ifFalse: [objectMemory storePointer: SenderIndex ofObject: thisCtx withValue: aContextOrNil].
	self pop: 1.
	self assert: stackPage = stackPages mostRecentlyUsedPage
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveVMParameter [
	"Behaviour depends on argument count:
		0 args:	return an Array of VM parameter values;
		1 arg:	   return the indicated VM parameter;
		2 args:	set the VM indicated parameter.

	The description of each parameter is available in the Image (`VirtualMachine>>#parameterLabels`)
	Do not forget to update it when new parameters are added.
	Otherwise the *real* list is in the code: `StackInterpreterPrimitives>>#primitiveGetVMParameter:`"

	| paramsArraySize index |
	paramsArraySize := 86.
	argumentCount = 0 ifTrue: [^self primitiveAllVMParameters: paramsArraySize].
	argumentCount > 2 ifTrue: [^self primitiveFailFor: PrimErrBadNumArgs].
	
	"index read & checks"
	index := self stackValue: (argumentCount = 1 ifTrue: [0] ifFalse: [1]).
	(objectMemory isIntegerObject: index) ifFalse: [^self primitiveFailFor: PrimErrBadArgument].
	index := objectMemory integerValueOf: index.
	(index < 1 or: [index > paramsArraySize]) ifTrue: [^self primitiveFailFor: PrimErrBadIndex].
	
	argumentCount = 1 ifTrue:	 "read VM parameter; written this way to avoid branch limits in V3 bytecode set"
		[| result |
		 result := self primitiveGetVMParameter: index.
		 ^self methodReturnValue: (result ifNil: [objectMemory nilObject])].

	"write a VM parameter"
	self primitiveSetVMParameter: index arg: self stackTop
]

{ #category : 'other primitives' }
StackInterpreterPrimitives >> primitiveVMVersion [

	<export: true>
	
	| resultArray |
	
	resultArray := objectMemory instantiateClass: objectMemory classArray indexableSize: 3.
	self failed ifTrue: [ ^ self ].
	
	objectMemory storeInteger: 0 ofObject: resultArray withValue: PharoVM_VERSION_MAJOR.
	objectMemory storeInteger: 1 ofObject: resultArray withValue: PharoVM_VERSION_MINOR.
	objectMemory storeInteger: 2 ofObject: resultArray withValue: PharoVM_VERSION_PATCH.
	
	self pop: 1 thenPush: resultArray

]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveVoidReceiver [
	"Potentially crash the VM by voiding the receiver.  A subsequent inst var
	 access in the caller's frame should indirect through a null pointer."
	<export: true>
	stackPages longAtPointer: (self frameReceiverLocation: framePointer) put: 0
]

{ #category : 'system control primitives' }
StackInterpreterPrimitives >> primitiveVoidVMState [
	"Void all internal VM state in the stack and machine code zones"
	| activeContext |
	self push: instructionPointer.
	activeContext := self voidVMStateForSnapshotFlushingExternalPrimitivesIf: false.
	self marryContextInNewStackPageAndInitializeInterpreterRegisters: activeContext
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveWorkerCallout [
	"Because of Slang restrictions, making FFI optional requires cutting the primitive in two different methods. Otherwise slang will unconditionally do all local declarations which may refer to invalid types if FFI is not enabled.
	
	Method primitiveWorkerCallout checks if the feature is available. If so, it calls the actual implementation: doPrimitiveWorkerCallout."
	<export: true>
	
	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		self doPrimitiveWorkerCallout.
	] ifFalse: [ 
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveGILWorkerCallout [
	"Separate phase-1 GIL callout entry point.
	This is intentionally distinct from primitiveWorkerCallout so legacy
	threaded FFI behavior remains unchanged while the GIL path is developed."
	<export: true>

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		self doPrimitiveGILWorkerCallout.
	] ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveDetachableGILWorkerCallout [
	<export: true>

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		self doPrimitiveDetachableGILWorkerCallout.
	] ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveGILWorkerDeferProcess [
	<export: true>

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		self doPrimitiveGILWorkerDeferProcess.
	] ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveDetachGILWorkerContext [
	<export: true>
	self primitiveFailFor: PrimErrInappropriate
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveActivatePendingGILWorkerDetach [
	<export: true>

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		| primitiveReceiver |
		primitiveReceiver := self stackTop.
		self
			cCode: 'worker_activate_pending_gil_detach()'
			inSmalltalk: [ nil ].
		self pop: 1 thenPush: primitiveReceiver
	] ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveIsInGILWorkerContext [
	<export: true>
	| context |
	<var: #context type: #'VMGILContext *'>

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		context := self currentThreadActiveGILContext.
		self pop: 1 thenPush: ((context notNil and: [ context ~= 0 ])
			ifTrue: [ objectMemory trueObject ]
			ifFalse: [ objectMemory falseObject ]) ]
	ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveReattachGILWorkerContext [
	<export: true>
	self primitiveFailFor: PrimErrInappropriate
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveRegisterGILDirectCallbackProcess [
	<export: true>
	| primitiveReceiver callbackProcess |

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		primitiveReceiver := self stackValue: 1.
		callbackProcess := self stackValue: 0.
		(objectMemory isPointersNonImm: callbackProcess) ifFalse: [
			^ self primitiveFailFor: PrimErrBadArgument ].
		gilDirectCallbackProcess := callbackProcess.
		self pop: 2 thenPush: primitiveReceiver
	] ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveWorkerExtractReturnValue [
	"Because of Slang restrictions, making FFI optional requires cutting the primitive in two different methods. Otherwise slang will unconditionally do all local declarations which may refer to invalid types if FFI is not enabled.
	
	Method primitiveWorkerExtractReturnValue checks if the feature is available. If so, it calls the actual implementation: doPrimitiveWorkerExtractReturnValue."
	<export: true>
	
	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		self doPrimitiveWorkerExtractReturnValue.
	] ifFalse: [ 
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> ptEnterInterpreterFromCallback: aPointer [

	" Enter the interpreter from a callback in the VM thread.
	The VM is suspended in a callout or primitive, which are not safe suspension points. 
	The callback has been put in a queue for further processing from the image.
	We first put the VM in a runnable state by putting it in a safe suspension point first
	   => we suspend the active process and store it for further resuming
	Then we enter the interpreter."
	<api>
	<returnTypeC: #sqInt>
	<var: #aPointer type: #'void *'>
	<var: #vmCallbackContext type: #'VMCallbackContext *'>
	<var: #context type: #'VMGILContext *'>
	
	| vmCallbackContext suspendedProcess callbackProcess context |
	
	vmCallbackContext := self 
		cCode: [self cCoerce: aPointer to: #'VMCallbackContext *'] 
		inSmalltalk: [aPointer].

	"I am the entry point when arriving for a callback"
	
	vmCallbackContext savedPrimFunctionPointer: primitiveFunctionPointer.	
	self saveCStackStateForCallbackContext: vmCallbackContext.		
	
	"We need to preserve newMethod explicitly since it is not activated yet
	and therefore no context has been created for it. If the caller primitive
	for any reason decides to fail we need to make sure we execute the correct
	method and not the one 'last used' in the call back"	
	self push: newMethod.
	
	context := self currentThreadActiveGILContext.
	callbackProcess := 0.
	(context notNil and: [ context ~= 0 ]) ifTrue: [
		callbackProcess := self freshSameThreadGILCallbackProcess ].
	(callbackProcess notNil and: [ callbackProcess ~= 0 ])
		ifTrue: [
			"Transfer directly to the reader. Suspending via wakeHighestPriority
			 first would dequeue an unrelated runnable process and strand it."
			suspendedProcess := self activeProcess.
			self transferTo: callbackProcess from: CSCallbackEnter ]
		ifFalse: [ suspendedProcess := self supendActiveProcess ].
	self pushSameThreadCalloutSuspendedProcess: suspendedProcess.
	
	self enterSmalltalkExecutive.	
	
	"NEVER REACHED"
	^ 1
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> freshSameThreadGILCallbackProcess [
	"Keep the shared reader as a suspended template. A same-thread callback
	 may nest while its outer reader still owns a native continuation."
	| callbackProcessTemplate suspendedContext |

	callbackProcessTemplate := gilDirectCallbackProcess.
	(callbackProcessTemplate isNil or: [ callbackProcessTemplate = 0 ]) ifTrue: [
		^ 0 ].
	callbackProcessTemplate = self activeProcess ifTrue: [
		self error: 'Same-thread GIL callback template must stay suspended' ].
	suspendedContext := self snapshotSuspendedContextOfProcess: callbackProcessTemplate.
	^ self
		cloneProcess: gilDirectCallbackProcess
		withSuspendedContext: suspendedContext
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> ptEnterInterpreterFromDirectGILCallback: aPointer [
	"Enter the interpreter from a callback associated with the current GIL
	worker context. If the outer callout is detached, only the first callback
	attachs the interpreter back to the worker; nested callbacks merely bump
	the attach count."
	<api>
	<export: true>
	<returnTypeC: #sqInt>
	<var: #aPointer type: #'void *'>
	<var: #vmCallbackContext type: #'VMCallbackContext *'>

	| vmCallbackContext callbackProcess context task suspendedProcess attachCount callbackGILContext previousGILContext |
	<var: #context type: #'VMGILContext *'>
	<var: #callbackGILContext type: #'VMGILContext *'>
	<var: #previousGILContext type: #'VMGILContext *'>
	<var: #task type: #'WorkerTask *'>
	<var: #suspendedProcess type: #sqInt>
	<var: #attachCount type: #sqInt>

		vmCallbackContext := self
			cCode: [ self cCoerce: aPointer to: #'VMCallbackContext *' ]
			inSmalltalk: [ aPointer ].
	callbackGILContext := self
		cCode: 'vmCallbackContext->activeGILContext'
		inSmalltalk: [ vmCallbackContext activeGILContext ].
	(callbackGILContext notNil and: [ callbackGILContext ~= 0 ])
		ifTrue: [ context := callbackGILContext ]
		ifFalse: [ context := gilActiveContext ].
	(context isNil or: [ context = 0 ]) ifTrue: [
		self error: 'Direct GIL callback entered without an active GIL context' ].
	self
		cCode: 'if (worker_current_thread_active_gil_context() != context) error("Direct GIL callback entered on the wrong OS thread")'
		inSmalltalk: [ nil ].

	attachCount := self gilContextAttachCount: context.
	attachCount := attachCount + 1.
	self gilContextAttachCount: context put: attachCount.
	self noteDirectCallbackEnterIn: context attachCount: attachCount.

	attachCount = 1 ifTrue: [
		(self gilContextSessionState: context) = self gilContextStateDetached
			ifTrue: [
				self noteDirectCallbackReattachIn: context.
				task := self gilContextTask: context.
				(task isNil or: [ task = 0 ]) ifTrue:
					[self error: 'Detached GIL callback missing task context' ].
				"Register a reattach request without touching the active pending
				 handoff pair. A different VM callout may still be waiting for its
				 safe point, and clearing that publication is not a reservation.
				 The VM finishes/acknowledges it and publishes this request itself."
				(self registerGILReattachRequestFor: context) ifFalse: [
					self error: 'Could not register detached GIL callback reattach request' ].
				"Wake the VM even when no callout publication is pending; the
				 request itself is the reason the VM must reach a safe point."
				self forceInterruptCheck.
				self
					cCode: 'aioInterruptPoll()'
					inSmalltalk: [ nil ].
				(self waitForGILReattachGrantFor: context) ifFalse: [
					self error: 'Detached GIL callback lost its reattach grant' ].
				self clearGILReattachRequestFor: context.
				(self gilContextOwnerState: context) = 2 ifFalse: [
					self error: 'Detached GIL callback entered without a reattach grant' ].
				self gilContextOwnerState: context put: 3.
				self gilContextSessionState: context put: self gilContextStateAttached.
				self gilContextPendingReason: context put: 0 ]
			ifFalse: [
				(self gilContextSessionState: context) = self gilContextStateAttachedIdle
					ifTrue: [ self gilContextSessionState: context put: self gilContextStateAttached ]
					ifFalse: [
						(self gilContextSessionState: context) = self gilContextStateAttached ifFalse: [
							self error: 'Direct GIL callback expected a detached, attached, or attached-idle context before first attach' ] ] ] ].
	attachCount > 1 ifTrue: [
		(self gilContextSessionState: context) = self gilContextStateAttached ifFalse: [
			self error: 'Nested direct GIL callback entered while context is not attached' ] ].

	"Only now does this thread own the interpreter. Until the detached handoff
	 completes the VM thread may still change/release gilActiveContext and use
	 ioVMThread. Do not publish our identity or retain its old context while
	 waiting, or callback leave can restore a context that has already been freed."
	(self gilContextOwnerState: context) = 3 ifFalse: [
		self error: 'Direct GIL callback entered without worker ownership' ].
	self
		cCode: 'vmCallbackContext->savedVMThreadId = ioVMThread'
		inSmalltalk: [ vmCallbackContext savedVMThreadId: #previousVMThread ].
	self
		cCode: 'ioVMThread = ioCurrentOSThread()'
		inSmalltalk: [ nil ].
	previousGILContext := gilActiveContext.
	vmCallbackContext previousGILContext: previousGILContext.
	self setCurrentActiveGILContext: context.

		vmCallbackContext previousCallbackContext:
			(self
				cCode: 'context->activeCallbackContext'
				inSmalltalk: [ context activeCallbackContext ]).
		self
			cCode: 'context->activeCallbackContext = vmCallbackContext'
			inSmalltalk: [ context activeCallbackContext: vmCallbackContext ].

	vmCallbackContext savedPrimFunctionPointer: primitiveFunctionPointer.
	self saveCStackStateForCallbackContext: vmCallbackContext.
	vmCallbackContext savedCallbackNewMethod: newMethod.
	vmCallbackContext interruptedProcessWasScheduled: 0.
	vmCallbackContext callbackSchedulingEnabled: 0.
	vmCallbackContext interruptedProcessHasNativeContinuation:
		((context primitiveCalloutActive = 1) ifTrue: [ 1 ] ifFalse: [ 0 ]).
	"The callback runs above this boundary; nested primitives mark their own."
	context primitiveCalloutActive: 0.

		vmCallbackContext savedCallbackProcess: nil.
		vmCallbackContext savedCallbackSuspendedContext: nil.
		callbackProcess := self freshDirectCallbackProcess.
	(callbackProcess notNil and: [ callbackProcess ~= 0 ]) ifTrue: [
		vmCallbackContext savedCallbackProcess: callbackProcess.
		"Mirror the same-thread callback path here: remember the currently
		 active process so callback leave can resume it, then perform a normal
		 process transfer into the callback clone. The transfer stores the
		 caller's current suspended context in-place, which is exactly what we
		 need on repeated direct callbacks."
		suspendedProcess := self activeProcess.
		vmCallbackContext savedCallbackSuspendedContext: suspendedProcess.
		self transferTo: callbackProcess from: CSCallbackEnter ].
	self enterSmalltalkExecutive.

	"NEVER REACHED"
	^ 1
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> ptReattachInterpreterForDetachedGILCallout: aPointer [
	<api>
	<export: true>
	<returnTypeC: #sqInt>
	<var: #aPointer type: #'void *'>
	self
		cCode: '(void)aPointer'
		inSmalltalk: [ nil ].
	^ 1
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> ptExitInterpreterToCallback: aPointer [
	<api>
	<returnTypeC: #sqInt>
	<var: #aPointer type: #'void *'>
	<var: #vmCallbackContext type: #'VMCallbackContext *'>

	| vmCallbackContext suspendedProcess |

	vmCallbackContext := self 
		cCode: [self cCoerce: aPointer to: #'VMCallbackContext *']
		inSmalltalk: [ aPointer ].
	
	suspendedProcess := self popSameThreadCalloutSuspendedProcess.
	self putToSleep: self activeProcess yieldingIf: preemptionYields.
	self transferTo: suspendedProcess from: CSCallbackLeave.
	
	newMethod := self popStack.
	
	self restoreCStackStateForCallbackContext: vmCallbackContext.			
	primitiveFunctionPointer := vmCallbackContext savedPrimFunctionPointer.
	
	self siglong: vmCallbackContext trampoline jmp: 1.

	"NEVER REACHED"	
	^ 1

]

{ #category : 'ffi' }
StackInterpreterPrimitives >> ptExitInterpreterToDirectGILCallback: aPointer [
	<api>
	<export: true>
	<returnTypeC: #sqInt>
	<var: #aPointer type: #'void *'>
	<var: #vmCallbackContext type: #'VMCallbackContext *'>

		| vmCallbackContext suspendedProcess context attachCount callbackProcess task |
	<var: #context type: #'VMGILContext *'>
	<var: #suspendedProcess type: #sqInt>
	<var: #attachCount type: #sqInt>
	<var: #task type: #'WorkerTask *'>

	vmCallbackContext := self
		cCode: [ self cCoerce: aPointer to: #'VMCallbackContext *' ]
		inSmalltalk: [ aPointer ].
	callbackProcess := vmCallbackContext savedCallbackProcess.
	suspendedProcess := ((callbackProcess notNil
		and: [ callbackProcess ~= 0 ])
			ifTrue: [ vmCallbackContext savedCallbackSuspendedContext ]
			ifFalse: [ 0 ]).
		context := gilActiveContext.
		(context isNil or: [ context = 0 ]) ifTrue: [
			self error: 'Direct GIL callback exit without an active GIL context' ].
		((self
			cCode: 'context->activeCallbackContext == vmCallbackContext'
			inSmalltalk: [ context activeCallbackContext == vmCallbackContext ])) ifFalse: [
				self error: 'Direct GIL callback exit order mismatch' ].
		attachCount := self gilContextAttachCount: context.
		attachCount <= 0 ifTrue: [
			self error: 'Direct GIL callback exit underflowed the attach count' ].
		attachCount := attachCount - 1.
		self gilContextAttachCount: context put: attachCount.
		attachCount = 0 ifTrue: [
			task := self gilContextTask: context.
			(self cCode: 'task == 0' inSmalltalk: [ task isNil ]) ifTrue: [
				self error: 'Direct GIL callback exit missing task context' ].
				(self shouldKeepDirectGILCallbackAttachedAfterLeave: context)
				ifTrue: [ self gilContextSessionState: context put: self gilContextStateAttachedIdle ]
				ifFalse: [ self gilContextSessionState: context put: self gilContextStateLeaving ] ].
		(suspendedProcess notNil and: [ suspendedProcess ~= 0 ]) ifTrue: [
			"Direct callback processes are re-entered explicitly and reset from
			 the callback template before reuse. transferTo: has to restore the
			 suspended process as usual, but afterwards the callback process must
			 not keep a married stack page that will never be resumed."
			vmCallbackContext interruptedProcessWasScheduled ~= 0 ifTrue: [
				suspendedProcess := self removeHighestPriorityRunnableProcessOrNil.
				suspendedProcess = 0 ifTrue: [
					self error: 'No runnable continuation after direct callback' ] ].
			self transferTo: suspendedProcess from: CSCallbackLeave.
			(attachCount = 0 and: [ vmCallbackContext interruptedProcessWasScheduled ~= 0 ]) ifTrue: [
				context savedSuspendedProcess: suspendedProcess.
				context savedSuspendedContext: nil ].
			self cleanupDirectCallbackProcessAfterLeave: callbackProcess ].
		self
			cCode: 'context->activeCallbackContext = vmCallbackContext->previousCallbackContext'
			inSmalltalk: [ context activeCallbackContext: vmCallbackContext previousCallbackContext ].
		self
			cCode: 'vmCallbackContext->previousCallbackContext = 0'
			inSmalltalk: [ vmCallbackContext previousCallbackContext: nil ].
		self
			cCode: 'vmCallbackContext->savedCallbackProcess = 0'
			inSmalltalk: [ vmCallbackContext savedCallbackProcess: nil ].
		self
			cCode: 'vmCallbackContext->savedCallbackSuspendedContext = 0'
			inSmalltalk: [ vmCallbackContext savedCallbackSuspendedContext: nil ].
		newMethod := vmCallbackContext savedCallbackNewMethod.
		vmCallbackContext savedCallbackNewMethod: 0.
		context primitiveCalloutActive: vmCallbackContext interruptedProcessHasNativeContinuation.
		self restoreCStackStateForCallbackContext: vmCallbackContext.
		primitiveFunctionPointer := vmCallbackContext savedPrimFunctionPointer.
		self
			cCode: 'ioVMThread = vmCallbackContext->savedVMThreadId'
			inSmalltalk: [ nil ].
		self forceInterruptCheck.
		self setCurrentActiveGILContext:
			(self
				cCode: 'vmCallbackContext->previousGILContext'
				inSmalltalk: [ vmCallbackContext previousGILContext ]).
		self
			cCode: 'vmCallbackContext->activeGILContext = 0; vmCallbackContext->previousGILContext = 0'
			inSmalltalk: [
				vmCallbackContext activeGILContext: nil.
				vmCallbackContext previousGILContext: nil ].
	self siglong: vmCallbackContext trampoline jmp: 1.

	"NEVER REACHED"
	^ 1
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> ptEnterInterpreterFromGILWorkerContext: aPointer [
	<api>
	<returnTypeC: #sqInt>
	<var: #aPointer type: #'void *'>
	<var: #vmGILContext type: #'VMGILContext *'>
	| vmGILContext deferredProcess |

	vmGILContext := self
		cCode: [ self cCoerce: aPointer to: #'VMGILContext *' ]
		inSmalltalk: [ aPointer ].
	self
		cCode: 'vmGILContext->waitingThreadId = ioVMThread'
		inSmalltalk: [ vmGILContext waitingThreadId: #previousVMThread ].
	self
		cCode: 'vmGILContext->attachedThreadId = ioCurrentOSThread()'
		inSmalltalk: [ vmGILContext attachedThreadId: #currentVMThread ].
	self
		cCode: 'ioVMThread = ioCurrentOSThread()'
		inSmalltalk: [ nil ].

	deferredProcess := vmGILContext deferredProcess.
	self saveCurrentCStackStateForGILContext: vmGILContext.
	self gilContextAttachCount: vmGILContext put: 1.
	self gilContextSessionState: vmGILContext put: self gilContextStateAttached.
	self transferTo: deferredProcess from: CSCallbackEnter.
	self enterSmalltalkExecutive.

	"NEVER REACHED in the successful path"
	^ 1
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> pushSameThreadCalloutSuspendedProcess: aSuspendedProcess [

	objectMemory
		storePointer: NextLinkIndex
		ofObject: aSuspendedProcess
		withValue: (objectMemory splObj: SuspendedProcessInCallout).

	objectMemory splObj: SuspendedProcessInCallout put: aSuspendedProcess
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> freshDirectCallbackProcess [
	| callbackProcessTemplate context suspendedContext cloned retainedProcess attachCount |

	callbackProcessTemplate := gilDirectCallbackProcess.
	(callbackProcessTemplate isNil or: [ callbackProcessTemplate = 0 ]) ifTrue: [ ^ 0 ].
	context := self currentActiveGILContext.
	callbackProcessTemplate = self activeProcess ifTrue: [
		"The image's direct-callback loop can be the active process while it
		 executes a callback. A native callback nested inside it must run on
		 the current process; cloning from an active template would resume the
		 template loop again. Top-level callbacks still require a suspended
		 template."
		((context notNil and: [ context ~= 0 ])
			and: [ (self gilContextAttachCount: context) > 1 ])
				ifTrue: [ ^ 0 ].
		self error: 'Direct callback template process must stay suspended' ].

	((context notNil) and: [ context ~= 0 ]) ifTrue: [
		attachCount := self gilContextAttachCount: context.
		retainedProcess := attachCount = 1
			ifTrue: [ self gilContextRetainedDirectCallbackProcess: context ]
			ifFalse: [
				attachCount = 2
					ifTrue: [ self gilContextRetainedNestedDirectCallbackProcess: context ]
					ifFalse: [ 0 ] ].
		((attachCount <= 2)
			and: [ retainedProcess notNil
			and: [ retainedProcess ~= 0
			and: [ retainedProcess ~= objectMemory nilObject
			and: [ retainedProcess ~= self activeProcess
			and: [ (self processIsLinked: retainedProcess) not ] ] ] ] ]) ifTrue: [
				"An unlinked, inactive process may still own a live continuation (e.g. it is
				 suspended inside a callout under a nested callback, or parked waiting to be
				 restored). Reusing it would overwrite its suspended context and orphan its
				 frames, so clone instead."
				(self gilProcessIsReferencedByLiveCallbackState: retainedProcess)
					ifTrue: [
						self
							noteRetainedDirectCallbackProcessStillLive: retainedProcess
							attachCount: attachCount ]
					ifFalse: [
						self noteDirectCallbackStickyReuseIn: context.
						^ self prepareRetainedDirectCallbackProcess: retainedProcess ] ] ].
	suspendedContext := self snapshotSuspendedContextOfProcess: callbackProcessTemplate.
	cloned := self
		cloneProcess: callbackProcessTemplate
		withSuspendedContext: suspendedContext.
	((context notNil) and: [ context ~= 0 ]) ifTrue: [
		self noteDirectCallbackCloneIn: context.
		attachCount := self gilContextAttachCount: context.
		attachCount = 1
			ifTrue: [ self gilContextRetainedDirectCallbackProcess: context put: cloned ]
			ifFalse: [
				attachCount = 2 ifTrue: [
					self gilContextRetainedNestedDirectCallbackProcess: context put: cloned ] ] ].
	^ cloned
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilProcessIsReferencedByLiveCallbackState: aProcess [
	"Answer whether aProcess is still referenced by the GIL contexts or the callback
	 contexts on their active callback chains, i.e. it may own a live continuation."
	<inline: false>
	<var: #context type: #'VMGILContext *'>
	<var: #callbackContext type: #'VMCallbackContext *'>
	| context callbackContext |
	context := self currentActiveGILContext.
	[ self cCode: 'context != 0' inSmalltalk: [ context notNil and: [ context ~= 0 ] ] ] whileTrue: [
		((self cCode: 'context->savedSuspendedProcess' inSmalltalk: [ context savedSuspendedProcess ]) = aProcess
			or: [ (self gilContextCallbackRestoreProcess: context) = aProcess
			or: [ (self cCode: 'context->deferredProcess' inSmalltalk: [ context deferredProcess ]) = aProcess ] ])
				ifTrue: [ ^ true ].
		callbackContext := self
			cCode: 'context->activeCallbackContext'
			inSmalltalk: [ context activeCallbackContext ].
		[ self cCode: 'callbackContext != 0'
			inSmalltalk: [ callbackContext notNil and: [ callbackContext ~= 0 ] ] ] whileTrue: [
			((self cCode: 'callbackContext->savedCallbackProcess' inSmalltalk: [ callbackContext savedCallbackProcess ]) = aProcess
				or: [ (self cCode: 'callbackContext->savedCallbackSuspendedContext' inSmalltalk: [ callbackContext savedCallbackSuspendedContext ]) = aProcess ])
					ifTrue: [ ^ true ].
			callbackContext := self
				cCode: 'callbackContext->previousCallbackContext'
				inSmalltalk: [ callbackContext previousCallbackContext ] ].
		context := self gilContextPreviousContext: context ].
	^ false
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> noteRetainedDirectCallbackProcessStillLive: aProcess attachCount: attachCount [
	"Report (rate limited) that a retained direct callback process could not be reused
	 because it is still referenced by live callback state."
	<inline: false>
	<var: #aProcess type: #sqInt>
	<var: #attachCount type: #sqInt>
	self
		cCode: '{ static sqInt refusedCount = 0; refusedCount++; if (refusedCount <= 32 || (refusedCount % 1024) == 0) logError("GIL RETAINED DIRECT CALLBACK PROCESS STILL LIVE process=0x%lx attachCount=%ld refused=%ld; cloning instead", (long)aProcess, (long)attachCount, (long)refusedCount); }'
		inSmalltalk: [ aProcess. attachCount ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> prepareRetainedDirectCallbackProcess: callbackProcess [
	| callbackProcessTemplate suspendedContext |

	callbackProcessTemplate := gilDirectCallbackProcess.
	(callbackProcessTemplate isNil or: [ callbackProcessTemplate = 0 ]) ifTrue: [
		self error: 'Direct callback template process is missing' ].
	callbackProcess = self activeProcess ifTrue: [
		self error: 'Retained direct callback process must stay suspended' ].

	suspendedContext := self snapshotSuspendedContextOfProcess: callbackProcessTemplate.
	objectMemory
		storePointer: NextLinkIndex
		ofObject: callbackProcess
		withValue: objectMemory nilObject.
	objectMemory
		storePointer: SuspendedContextIndex
		ofObject: callbackProcess
		withValue: suspendedContext.
	objectMemory
		storePointer: MyListIndex
		ofObject: callbackProcess
		withValue: objectMemory nilObject.

	^ callbackProcess
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> processIsLinked: aProcess [
	| owningList |
	<inline: false>
	<var: #owningList type: #sqInt>

	owningList := objectMemory
		fetchPointer: MyListIndex
		ofObject: aProcess.
	^ (owningList ~= objectMemory nilObject) and: [ owningList ~= 0 ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> parkActiveProcessForCallbackLeaveTo: aProcess from: sourceCode [
	"Save the current callback process state and hand scheduler ownership back to
	 aProcess without restoring its stack on the current worker thread. This is
	 used when a detached direct callback returns control to the VM thread that is
	 waiting in servicePendingGILHandoff."
	| activeContext sched oldProc |

	statProcessSwitch := statProcessSwitch + 1.
	sched := self schedulerPointer.
	oldProc := objectMemory fetchPointer: ActiveProcessIndex ofObject: sched.
	self recordContextSwitchFrom: oldProc in: sourceCode.
	activeContext := self snapshotLiveActiveProcessContext.
	objectMemory storePointer: SuspendedContextIndex ofObject: oldProc withValue: activeContext.
	objectMemory storePointer: ActiveProcessIndex ofObject: sched withValue: aProcess.
	objectMemory storePointerUnchecked: MyListIndex ofObject: aProcess withValue: objectMemory nilObject
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> removeProcessFromListIfLinked: aProcess [
	| owningList |
	<inline: false>
	<var: #owningList type: #sqInt>

	owningList := objectMemory
		fetchPointer: MyListIndex
		ofObject: aProcess.
	((owningList ~= objectMemory nilObject) and: [ owningList ~= 0 ]) ifTrue: [
		self removeProcess: aProcess fromList: owningList ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> cleanupDirectCallbackProcessAfterLeave: callbackProcess [
	| callbackPage suspendedContext |
	<inline: false>
	<var: #callbackPage type: #'StackPage *'>

	(callbackProcess isNil or: [ callbackProcess = 0 ]) ifTrue: [ ^ self ].

	self removeProcessFromListIfLinked: callbackProcess.

	suspendedContext := objectMemory
		fetchPointer: SuspendedContextIndex
		ofObject: callbackProcess.
	((objectMemory isContext: suspendedContext)
		and: [ self isMarriedOrWidowedContext: suspendedContext ]) ifTrue: [
			self writeBackHeadFramePointers.
			(self isWidowedContext: suspendedContext) ifTrue: [
				self error: 'Direct callback process suspended context became widowed' ].
			callbackPage := stackPages stackPageFor:
				(self frameOfMarriedContext: suspendedContext).
			self divorceFramesIn: callbackPage.
			stackPages freeStackPage: callbackPage ].

	objectMemory
		storePointerUnchecked: NextLinkIndex
		ofObject: callbackProcess
		withValue: objectMemory nilObject.
	objectMemory
		storePointerUnchecked: SuspendedContextIndex
		ofObject: callbackProcess
		withValue: objectMemory nilObject.
	objectMemory
		storePointerUnchecked: MyListIndex
		ofObject: callbackProcess
		withValue: objectMemory nilObject
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> shouldKeepDirectGILCallbackAttachedAfterLeave: context [
	| callbackRestoreProcess |
	<var: #context type: #'VMGILContext *'>
	<var: #callbackRestoreProcess type: #sqInt>

	(self gilContextActiveCalloutDepth: context) > 0 ifFalse: [
		^ false ].

	callbackRestoreProcess := self gilContextCallbackRestoreProcess: context.
	^ (callbackRestoreProcess isNil)
		or: [ callbackRestoreProcess = 0
		or: [ callbackRestoreProcess = objectMemory nilObject ] ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> liveActiveProcessContext [
	| activeContext |

	self writeBackHeadFramePointers.
	activeContext := self ensureFrameIsMarried: framePointer SP: stackPointer.
	self updateStateOfSpouseContextForFrame: framePointer WithSP: stackPointer.
	objectMemory
		storePointerUnchecked: InstructionPointerIndex
		ofObject: activeContext
		withValue: (self contextInstructionPointer: instructionPointer frame: framePointer).
	^ activeContext
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> snapshotLiveActiveProcessContext [

	^ self snapshotContextChain: self liveActiveProcessContext
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> snapshotContextChain: aContext [
	| contextToClone cloned sender clonedSender |

	((aContext = 0) or: [ aContext = objectMemory nilObject ]) ifTrue: [ ^ aContext ].
	contextToClone := aContext.
	(objectMemory isContext: contextToClone) ifFalse: [
		(objectMemory isIntegerObject: contextToClone) ifFalse: [ ^ objectMemory nilObject ].
		contextToClone := self contextForFramePointerSender: contextToClone.
		(((contextToClone = 0) or: [ contextToClone = objectMemory nilObject ])
			or: [ (objectMemory isContext: contextToClone) not ])
			ifTrue: [ ^ objectMemory nilObject ] ].

	cloned := self cloneContext: contextToClone.
	cloned = 0 ifTrue: [
		self error: 'Failed to snapshot callback process suspended context' ].

	sender := self instVar: SenderIndex ofContext: contextToClone.
	((sender = 0) or: [ sender = objectMemory nilObject ]) ifFalse: [
		clonedSender := self snapshotContextChain: sender.
		objectMemory
			storePointerUnchecked: SenderIndex
			ofObject: cloned
			withValue: clonedSender ].

	^ cloned
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> contextForFramePointerSender: senderOop [
	| frame page |
	<inline: false>
	<returnTypeC: #sqInt>
	<var: #frame type: #'char *'>
	<var: #page type: #'StackPage *'>

	frame := self withoutSmallIntegerTags: senderOop.
	frame = 0 ifTrue: [ ^ objectMemory nilObject ].
	(stackPages couldBeFramePointer: frame) ifFalse: [ ^ objectMemory nilObject ].
	page := stackPages stackPageFor: frame.
	((stackPages isFree: page) or: [ (self isFrame: frame onPage: page) not ])
		ifTrue: [ ^ objectMemory nilObject ].
	^ self ensureFrameIsMarried: frame SP: (self findSPOf: frame on: page)
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> cloneProcess: aProcess withSuspendedContext: aSuspendedContext [
	| cloned |

	cloned := self
		cCode: [ objectMemory cloneInOldSpace: aProcess forPinning: false ]
		inSmalltalk: [ objectMemory cloneInOldSpace: aProcess forPinning: false ].
	cloned = 0 ifTrue: [
		self error: 'Failed to clone direct callback process' ].

	objectMemory
		storePointer: NextLinkIndex
		ofObject: cloned
		withValue: objectMemory nilObject.
	objectMemory
		storePointer: SuspendedContextIndex
		ofObject: cloned
		withValue: aSuspendedContext.
	objectMemory
		storePointer: MyListIndex
		ofObject: cloned
		withValue: objectMemory nilObject.

	^ cloned
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> snapshotSuspendedContextOfProcess: aProcess [
	| suspendedContext snapshot |

	suspendedContext := self stableSuspendedContextOfProcess: aProcess.
	snapshot := self snapshotContextChain: suspendedContext.
	(objectMemory isContext: snapshot) ifFalse: [
		self error: 'Direct callback process template did not produce a context snapshot' ].
	^ snapshot
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> stableSuspendedContextOfProcess: aProcess [
	| callbackPage suspendedContext |
	<var: #callbackPage type: #'StackPage *'>

	suspendedContext := objectMemory
		fetchPointer: SuspendedContextIndex
		ofObject: aProcess.
	((objectMemory isContext: suspendedContext)
		and: [ self isMarriedOrWidowedContext: suspendedContext ]) ifTrue: [
			self writeBackHeadFramePointers.
			(self isWidowedContext: suspendedContext) ifTrue: [
				self error: 'Direct callback process suspended context became widowed' ].
			callbackPage := stackPages stackPageFor:
				(self frameOfMarriedContext: suspendedContext).
			self divorceFramesIn: callbackPage ].
	^ suspendedContext
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> readAddress: anOop [ 

	<api>
	<returnTypeC: #'void *'>

	(objectMemory is: anOop KindOfClass: objectMemory classExternalAddress)
		ifFalse: [ self primitiveFail. ^ nil ].

	"C must return a void*; the simulator must return the plain integer
	 address (in simulation cCoerce: wraps an Integer into a CArray
	 accessor, and the FFI marshalling machinery keys lookups by the
	 integer address), so the two sides genuinely differ and a single
	 cCoerce: cannot express this."
	^ self
		cCode: [ self cCoerce: (objectMemory fetchPointer: 0 ofObject: anOop) to: #'void *' ]
		inSmalltalk: [ objectMemory fetchPointer: 0 ofObject: anOop ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> worker_dispatch_callout: worker _: task [ 
	
	<doNotGenerate>
	worker dispatchCallout: task.

]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> dispatchGILWorkerCallout: worker _: task [
	<var: #worker type: #'GILWorker *'>
	<var: #task type: #'WorkerTask *'>

	self
		cCode: 'gil_worker_dispatch_callout(worker, task)'
		inSmalltalk: [
			worker dispatchCallout: task.
			(task gilContext notNil and: [(self gilContextSessionState: task gilContext) = self gilContextStateDetached ])
				ifTrue: [
					self gilContextOwnerState: task gilContext put: 1 ]
				ifFalse: [
			(task gilContext notNil and: [(self gilContextOwnerState: task gilContext) = 2])
				ifTrue: [
					self gilContextOwnerState: task gilContext put: 4.
					self gilContextSessionState: task gilContext put: self gilContextStateClosed ]
				ifFalse: [task gilContext ifNotNil: [
					self gilContextOwnerState: task gilContext put: 5.
					self gilContextSessionState: task gilContext put: self gilContextStateBroken ]]] ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> dispatchDetachedGILWorkerCallout: worker _: task [
	<var: #worker type: #'GILWorker *'>
	<var: #task type: #'WorkerTask *'>

	self
		cCode: 'gil_worker_dispatch_callout(worker, task)'
		inSmalltalk: [ worker dispatchCallout: task ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> clearGILSynchronizationStateForTask: task [
	<var: #task type: #'WorkerTask *'>

	self
		cCode: 'task->queueHandle = 0; task->callbackSemaphore = 0; task->gilContext = 0; task->gilWorker = 0'
		inSmalltalk: [
			task
				queueHandle: 0;
				callbackSemaphore: 0;
				gilContext: 0;
				gilWorker: 0 ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> worker_task_new_gil_callout: externalFunction _: cif _: callParameters _: ownedParameterHolders _: returnHolder _: semaphoreIndex [
	<doNotGenerate>

	^ LibFFIWorkerTask new
			type: 1;
			anExternalFunction: externalFunction;
			cif: cif;
			callParametersAddress: callParameters;
			ownedParameterHoldersAddress: ownedParameterHolders;
			returnHolderAddress: returnHolder;
			semaphoreIndex: semaphoreIndex;
			queueHandle: 0;
			callbackSemaphore: 0;
			gilContext: 0;
			gilWorker: 0;
			yourself
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> worker_task_new_detachable_gil_callout: externalFunction _: cif _: callParameters _: ownedParameterHolders _: returnHolder _: semaphoreIndex [
	<doNotGenerate>

	^ LibFFIWorkerTask new
			type: 3;
			anExternalFunction: externalFunction;
			cif: cif;
			callParametersAddress: callParameters;
			ownedParameterHoldersAddress: ownedParameterHolders;
			returnHolderAddress: returnHolder;
			semaphoreIndex: semaphoreIndex;
			queueHandle: 0;
			callbackSemaphore: 0;
			gilContext: 0;
			gilWorker: 0;
			yourself
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> worker_task_new_gil_eval [
	<doNotGenerate>

	^ LibFFIWorkerTask new
			type: GIL_EVAL;
			anExternalFunction: 0;
			cif: 0;
			callParametersAddress: 0;
			ownedParameterHoldersAddress: 0;
			returnHolderAddress: 0;
			semaphoreIndex: 0;
			queueHandle: 0;
			callbackSemaphore: 0;
			gilContext: 0;
			gilWorker: 0;
			yourself
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> newGILContextForTask: task [
	| context |
	<returnTypeC: #'VMGILContext *'>
	<var: #task type: #'WorkerTask *'>
	<var: #context type: #'VMGILContext *'>

	context := self allocateGILContextForTask: task.
	self registerGILContext: context.
	^ context
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> allocateGILContextForTask: task [
	| context |
	<returnTypeC: #'VMGILContext *'>
	<var: #task type: #'WorkerTask *'>
	<var: #context type: #'VMGILContext *'>

	^ self
		cCode: [
			context := self cCoerce: (self calloc: 1 _: (self sizeof: VMGILContext)) to: #'VMGILContext *'.
			context task: task.
			context savedPrimFunctionPointer: primitiveFunctionPointer.
			self saveCStackStateForGILContext: context.
			context savedNewMethod: newMethod.
			context detachPolicy: (self gilWorkerCallbackDetachPolicyForTask: task).
			context ]
		inSmalltalk: [
			VMGILContext new
				task: task;
				savedPrimFunctionPointer: primitiveFunctionPointer;
				savedReenterInterpreter: reenterInterpreter;
				savedNewMethod: newMethod;
				detachPolicy: (self gilWorkerCallbackDetachPolicyForTask: task);
				pendingReason: 0;
				attachCount: 0;
				sessionState: self gilContextStatePrepared;
				handoffState: 0;
				ownerState: 1;
				yourself ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> newInlineGILContextForProcess: aProcess previousContext: previousContext [
	| context |
	<returnTypeC: #'VMGILContext *'>
	<var: #context type: #'VMGILContext *'>
	<var: #previousContext type: #'VMGILContext *'>

	context := self allocateInlineGILContextForProcess: aProcess previousContext: previousContext.
	self registerGILContext: context.
	^ context
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> allocateInlineGILContextForProcess: aProcess previousContext: previousContext [
	| context |
	<returnTypeC: #'VMGILContext *'>
	<var: #context type: #'VMGILContext *'>
	<var: #previousContext type: #'VMGILContext *'>

	^ self
		cCode: [
			context := self cCoerce: (self calloc: 1 _: (self sizeof: VMGILContext)) to: #'VMGILContext *'.
			context savedPrimFunctionPointer: primitiveFunctionPointer.
			self saveCStackStateForGILContext: context.
			context savedNewMethod: newMethod.
			context savedSuspendedProcess: self activeProcess.
			context deferredProcess: aProcess.
			context previousContext: previousContext.
			context detachPolicy: previousContext detachPolicy.
			context attachCount: 1.
			context sessionState: self gilContextStateAttached.
			context ownerState: 3.
			context ]
		inSmalltalk: [
			VMGILContext new
				savedPrimFunctionPointer: primitiveFunctionPointer;
				savedReenterInterpreter: reenterInterpreter;
				savedNewMethod: newMethod;
				savedSuspendedProcess: self activeProcess;
				deferredProcess: aProcess;
				previousContext: previousContext;
				detachPolicy: previousContext detachPolicy;
				pendingReason: 0;
				attachCount: 1;
				sessionState: self gilContextStateAttached;
				handoffState: 0;
				ownerState: 3;
				yourself ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> publishPendingGILCallout: task [
	<var: #task type: #'WorkerTask *'>
	<var: #context type: #'VMGILContext *'>
	| context |

	context := self newGILContextForTask: task.
	self failed ifTrue: [ ^ nil ].

	self publishPendingGILHandoffTask: task context: context
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> publishPendingGILEvalForProcess: aProcess task: task [
	<var: #task type: #'WorkerTask *'>
	<var: #context type: #'VMGILContext *'>
	| context |

	context := self newGILContextForTask: task.
	self failed ifTrue: [ ^ nil ].

	context deferredProcess: aProcess.
	self publishPendingGILHandoffTask: task context: context
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> releaseGILContext: context [
	<var: #context type: #'VMGILContext *'>

	self unregisterGILContext: context.
	self
		cCode: 'free(context)'
		inSmalltalk: [ nil ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilContextOwnerState: context [
	<var: #context type: #'VMGILContext *'>

	^ self
		cCode: 'context->ownerState'
		inSmalltalk: [ context ownerState ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilContextOwnerState: context put: anInteger [
	<var: #context type: #'VMGILContext *'>
	<var: #anInteger type: #'sqInt'>

	^ self
		cCode: 'context->ownerState = anInteger'
		inSmalltalk: [ context ownerState: anInteger ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilContextSessionState: context [
	<var: #context type: #'VMGILContext *'>

	^ self
		cCode: 'context->sessionState'
		inSmalltalk: [ context sessionState ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilContextSessionState: context put: anInteger [
	<var: #context type: #'VMGILContext *'>
	<var: #anInteger type: #'sqInt'>

	^ self
		cCode: 'context->sessionState = anInteger'
		inSmalltalk: [ context sessionState: anInteger ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilContextPendingReason: context [
	<var: #context type: #'VMGILContext *'>

	^ self
		cCode: 'context->pendingReason'
		inSmalltalk: [ context pendingReason ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> gilContextPendingReason: context put: anInteger [
	<var: #context type: #'VMGILContext *'>
	<var: #anInteger type: #'sqInt'>

	^ self
		cCode: 'context->pendingReason = anInteger'
		inSmalltalk: [ context pendingReason: anInteger ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> worker_task_new: externalFunction _: cif _: callParameters _: ownedParameterHolders _: returnHolder _: semaphoreIndex [
	<doNotGenerate>
	
	<returnTypeC: #sqInt>
	
	^ LibFFIWorkerTask new
			anExternalFunction: externalFunction;
			cif: cif;
			callParametersAddress: callParameters;
			ownedParameterHoldersAddress: ownedParameterHolders;
			returnHolderAddress: returnHolder;
			semaphoreIndex: semaphoreIndex;
			queueHandle: 0;
			callbackSemaphore: 0;
			gilContext: 0;
			gilWorker: 0;
			yourself
	
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> doPrimitiveGILWorkerDeferProcess [
	| primitiveReceiver deferredProcess task worker activeContext inlineContext |
	<inline: false>
	<option: #FEATURE_THREADED_FFI>
	<var: #task type: #'WorkerTask *'>
	<var: #worker type: #'GILWorker *'>
	<var: #activeContext type: #'VMGILContext *'>
	<var: #inlineContext type: #'VMGILContext *'>

	primitiveReceiver := self stackValue: 1.
	deferredProcess := self stackValue: 0.

	activeContext := self currentActiveGILContext.
	(((activeContext notNil and: [ activeContext ~= 0 ])
		and: [ (self gilContextSessionState: activeContext) = self gilContextStateAttached ])
		and: [ (self gilContextOwnerState: activeContext) = 3 ]) ifTrue: [
			inlineContext := self
				newInlineGILContextForProcess: deferredProcess
				previousContext: activeContext.
			self failed ifTrue: [ ^ self primitiveFailFor: PrimErrNoMemory ].
			(self
				cCode: 'sigsetjmp(inlineContext->trampoline, 0) == 0'
				inSmalltalk: [ true ]) ifTrue: [
					self setCurrentActiveGILContext: inlineContext.
					self saveCurrentCStackStateForGILContext: inlineContext.
					self transferTo: deferredProcess from: CSCallbackEnter.
					self enterSmalltalkExecutive ].
			self setCurrentActiveGILContext: activeContext.
			self releaseGILContext: inlineContext.
			self pop: 2 thenPush: primitiveReceiver.
			^ self ].

	worker := self getGILWorkerFromAddress: (self getHandler: primitiveReceiver).
	self failed
		ifTrue: [ ^ self primitiveFailFor: PrimErrBadArgument ].

	self hasPendingGILHandoff ifTrue:
		[ ^ self primitiveFailFor: PrimErrInappropriate ].

	task := self worker_task_new_gil_eval.
	task gilWorker: worker.
	self publishPendingGILEvalForProcess: deferredProcess task: task.
	self failed ifTrue: [ ^ self primitiveFailFor: PrimErrNoMemory ].

	self servicePendingGILHandoff.
	self pop: 2 thenPush: primitiveReceiver
]

{ #category : 'ffi' }
StackInterpreterPrimitives >> primitiveLeaveGILWorkerContext [
	"Final leave from a borrowed GIL worker session.
	This must not be used for a temporary detach because it restores saved VM
	state and exits the borrowed session through the trampoline."
	<export: true>
	| context suspendedProcess previousContext |
	<var: #context type: #'VMGILContext *'>
	<var: #previousContext type: #'VMGILContext *'>

	self cppIf: FEATURE_THREADED_FFI ifTrue: [
		context := gilActiveContext.
		(context isNil or: [ context = 0 ]) ifTrue:
			[ ^ self primitiveFailFor: PrimErrBadReceiver ].
		(self gilContextSessionState: context) = self gilContextStateAttached ifFalse:
			[ ^ self primitiveFailFor: PrimErrInappropriate ].
		(self gilContextAttachCount: context) = 1 ifFalse:
			[ ^ self primitiveFailFor: PrimErrInappropriate ].

		previousContext := self gilContextPreviousContext: context.
		(previousContext notNil and: [ previousContext ~= 0 ]) ifTrue: [
			self gilContextAttachCount: context put: 0.
			self gilContextSessionState: context put: self gilContextStateClosed.
			suspendedProcess := context savedSuspendedProcess.
			self transferTo: suspendedProcess from: CSCallbackLeave.
			self restoreCurrentCStackStateForGILContext: context.
			newMethod := context savedNewMethod.
			self restoreCStackStateForGILContext: context.
			primitiveFunctionPointer := context savedPrimFunctionPointer.
			self siglong: context trampoline jmp: 1 ].

		self gilContextAttachCount: context put: 0.
		self gilContextSessionState: context put: self gilContextStateLeaving.
		suspendedProcess := context savedSuspendedProcess.
		self transferTo: suspendedProcess from: CSCallbackLeave.
		self restoreCurrentCStackStateForGILContext: context.
		newMethod := context savedNewMethod.
		self restoreCStackStateForGILContext: context.
		primitiveFunctionPointer := context savedPrimFunctionPointer.
		self
			cCode: 'ioVMThread = context->waitingThreadId'
			inSmalltalk: [ nil ].
		self siglong: context trampoline jmp: 1.
	] ifFalse: [
		self primitiveFailFor: PrimErrUnsupported ]
]

{ #category : 'ffi - helpers' }
StackInterpreterPrimitives >> writeAddress: anOop to: aValue [

	<api>
	<var: #aValue type: #'void *'>

	(objectMemory is: anOop KindOfClass: objectMemory classExternalAddress)
		ifFalse: [ self primitiveFail. ^ nil ].

	^ objectMemory storePointer: 0 ofObject: anOop withValue: (self cCoerce: aValue to: #sqInt).
]
