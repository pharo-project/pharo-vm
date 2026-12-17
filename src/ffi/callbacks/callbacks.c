#include "callbacks.h"
#include "worker.h"

TSQueue* callbackQueue = NULL;

/*
 * A callback can come from any thread (a worker runner, or a library that
 * calls back from a thread of its own), and the VM thread pops the callback
 * stack of a runner in primitiveCallbackReturn.  The lock makes the push and
 * the put in the queue of pending callbacks one step, so the order of the
 * stack is the order in which the image gets the invocations, and it makes
 * the test and the pop of primitiveCallbackReturn one step.
 * No thread waits for a callback while it has the lock.
 */
static Semaphore *callbackStackLock = NULL;

void callbackStackLockAcquire(void){
	callbackStackLock->wait(callbackStackLock);
}

void callbackStackLockRelease(void){
	callbackStackLock->signal(callbackStackLock);
}

void queue_add_pending_callback(CallbackInvocation *callback) {
	threadsafe_queue_put(callbackQueue, callback);
}

void initilizeCallbacks(int pharo_semaphore_index){
    if(callbackStackLock == NULL)
        callbackStackLock = platform_semaphore_new(1);
    callbackQueue = threadsafe_queue_new(pharo_semaphore_new(pharo_semaphore_index));
}

static void callbackFrontend(ffi_cif *cif, void *ret, void* args[], void* cbPtr) {
	CallbackInvocation invocation;
	Callback *callback = cbPtr;

	invocation.callback = callback;
	invocation.arguments = args;
	invocation.returnHolder = ret;
    
    // Push callback invocation into a callback stack
    // This callback stack is used to validate that callbacks return in order
    callbackStackLockAcquire();
    invocation.previous = callback->runner->callbackStack;
    callback->runner->callbackStack = &invocation;
    
    callback->runner->callbackPrepareInvocation(callback->runner, &invocation);

    queue_add_pending_callback(&invocation);
    callbackStackLockRelease();
	
	// Manage callouts while waiting this callback to return
	callback->runner->callbackEnterFunction(callback->runner, &invocation);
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


CallbackInvocation *queue_next_pending_callback() {
	if(callbackQueue == NULL)
		return NULL;

    CallbackInvocation *invocation = (CallbackInvocation *) threadsafe_queue_take(callbackQueue);
    return invocation;
}
