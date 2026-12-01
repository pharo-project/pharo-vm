#include "callbacks.h"
#include "worker.h"

/* Exported by the generated interpreter. */
extern sqInt currentCallbackReaderProcessOop(void);
extern sqInt gilCallbackReaderIsDirectProcess(sqInt readerOop);

TSQueue* callbackQueue = NULL;
Semaphore *callbackSignalSemaphore = NULL;
static __thread CallbackInvocation *directCallbackStack = NULL;
/* Never hold this lock across interpreter entry, native return, or a wait. */
static pthread_mutex_t callbackStackLock = PTHREAD_MUTEX_INITIALIZER;

static int callback_can_return_locked(CallbackInvocation *invocation) {
	return invocation->callback->runner->callbackStack == invocation
		&& (invocation->transportMode != CALLBACK_TRANSPORT_DIRECT_SIGNAL
			|| worker_can_return_direct_gil_callback(invocation));
}

void callback_push_invocation(CallbackInvocation *invocation) {
	Runner *runner = invocation->callback->runner;
	pthread_mutex_lock(&callbackStackLock);
	invocation->previous = runner->callbackStack;
	runner->callbackStack = invocation;
	pthread_mutex_unlock(&callbackStackLock);
}

int callback_prepare_return_wait(CallbackInvocation *invocation, int semaphoreIndex) {
	int shouldWait;
	pthread_mutex_lock(&callbackStackLock);
	shouldWait = !callback_can_return_locked(invocation);
	invocation->returnSemaphoreIndex = shouldWait ? semaphoreIndex : 0;
	pthread_mutex_unlock(&callbackStackLock);
	return shouldWait;
}

void callback_cancel_return_wait(CallbackInvocation *invocation, int semaphoreIndex) {
	pthread_mutex_lock(&callbackStackLock);
	if(invocation->returnSemaphoreIndex == semaphoreIndex) {
		invocation->returnSemaphoreIndex = 0;
	}
	pthread_mutex_unlock(&callbackStackLock);
}

int callback_try_return(CallbackInvocation *invocation) {
	Runner *runner = invocation->callback->runner;
	CallbackInvocation *waiter;
	pthread_mutex_lock(&callbackStackLock);
	if(!callback_can_return_locked(invocation)) {
		pthread_mutex_unlock(&callbackStackLock);
		return 0;
	}
	runner->callbackStack = invocation->previous;
	for(waiter = runner->callbackStack; waiter != NULL; waiter = waiter->previous) {
		if(waiter->returnSemaphoreIndex > 0) {
			/* External signals are delivered at an interpreter safe point, not
			 * here: direct callback exit must finish its native unwind first. */
			signalSemaphoreWithIndex(waiter->returnSemaphoreIndex);
			waiter->returnSemaphoreIndex = 0;
		}
	}
	pthread_mutex_unlock(&callbackStackLock);
	return 1;
}

void queue_add_pending_callback(CallbackInvocation *callback) {
	threadsafe_queue_put(callbackQueue, callback);
}

void signal_pending_callback(void) {
	if(callbackSignalSemaphore != NULL) {
		callbackSignalSemaphore->signal(callbackSignalSemaphore);
	}
}

void initilizeCallbacks(int pharo_semaphore_index){
    callbackSignalSemaphore = pharo_semaphore_new(pharo_semaphore_index);
    callbackQueue = threadsafe_queue_new(callbackSignalSemaphore);
}

static void callbackFrontend(ffi_cif *cif, void *ret, void* args[], void* cbPtr) {
	CallbackInvocation *invocation;
	Callback *callback = cbPtr;

	invocation = malloc(sizeof(CallbackInvocation));
	if (invocation == NULL) {
		logError("CALLBACK allocation failed callback=%p runner=%p function=%p thread=%p\n",
			callback,
			callback ? callback->runner : NULL,
			callback ? callback->functionAddress : NULL,
			(void *)pthread_self());
		return;
	}

	invocation->callback = callback;
	invocation->arguments = args;
	invocation->returnHolder = ret;
	invocation->transportMode = CALLBACK_TRANSPORT_QUEUED;
	invocation->transportPrevious = NULL;
	invocation->payload = NULL;
    invocation->returnSemaphoreIndex = 0;
    
    // Push callback invocation into a callback stack
    // This callback stack is used to validate that callbacks return in order
    callback_push_invocation(invocation);
    
	callback->runner->callbackPrepareInvocation(callback->runner, invocation);
	if(invocation->transportMode == CALLBACK_TRANSPORT_DIRECT_SIGNAL) {
		invocation->transportPrevious = directCallbackStack;
		directCallbackStack = invocation;
	} else {
		queue_add_pending_callback(invocation);
	}
	
	// Manage callouts while waiting this callback to return
	callback->runner->callbackEnterFunction(callback->runner, invocation);
	if(invocation->transportMode == CALLBACK_TRANSPORT_DIRECT_SIGNAL) {
		worker_finalize_direct_gil_callback(invocation);
	}
	free(invocation);
}

Callback *callback_new(Runner* runner, ffi_type** parameters, sqInt count, ffi_type* returnType) {
    Callback *callback = malloc(sizeof(Callback));
    int returnCode;
    
    callback->runner = runner;
    callback->parameterTypes = parameters;
    
    // Allocate closure and bound_puts
    callback->closure = ffi_closure_alloc(sizeof(ffi_closure), &(callback->functionAddress));
    
    if(callback->closure == NULL){
        primitiveFailFor(1);
        free(callback);
        free(parameters);
        return NULL;
    }
    
    if((returnCode = ffi_prep_cif(&callback->cif, FFI_DEFAULT_ABI, count, returnType, parameters)) != FFI_OK){
        primitiveFailFor(1);
        ffi_closure_free(callback->closure);
        free(callback);
        free(parameters);
        return NULL;
    }
    
    if((returnCode = ffi_prep_closure_loc(callback->closure, &callback->cif, callbackFrontend, callback, callback->functionAddress)) != FFI_OK){
        primitiveFailFor(1);
        ffi_closure_free(callback->closure);
        free(callback);
        free(parameters);
        return NULL;
    }
    
    return callback;
}

void callback_release(Callback *callback){
	ffi_closure_free(callback->closure);
	free(callback->parameterTypes);

	if(callback->userData){
		free(callback->userData);
	}

	free(callback);
}


CallbackInvocation *queue_next_pending_queued_callback() {
	if(callbackQueue == NULL)
		return NULL;

    /*
     * The image callback process may poll after a timeout when a native
     * signal was lost during a GIL callback. Do not wait or report an
     * inconsistency when the queue is empty; answer NULL instead.
     */
    return (CallbackInvocation *) threadsafe_queue_try_take(callbackQueue);
}

CallbackInvocation *queue_next_pending_callback() {
	if(directCallbackStack != NULL) {
		CallbackInvocation *invocation = directCallbackStack;
		sqInt readerOop = currentCallbackReaderProcessOop();
		/*
		 * Only the registered direct callback reader may consume this stack.
		 * Another green process on the same OS thread does not own the native
		 * continuation; consuming the invocation (or trying to log its fields)
		 * can corrupt the callback and crash inside the logger. Leave the
		 * invocation in place for the direct reader.
		 */
		if(readerOop != 0 && !gilCallbackReaderIsDirectProcess(readerOop)) {
			return NULL;
		}
		directCallbackStack = (CallbackInvocation *)invocation->transportPrevious;
		return invocation;
	}

	return queue_next_pending_queued_callback();
}
