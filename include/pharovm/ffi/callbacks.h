#ifndef __CALLBACKS__
#define __CALLBACKS__

#include <ffi.h>

#include "pThreadedFFI.h"
#include "pharovm/semaphores/pharoSemaphore.h"
#include "pharovm/semaphores/pSemaphore.h"
#include "pharovm/threadSafeQueue/threadSafeQueue.h"

typedef struct _Callback Callback;
typedef struct _Runner Runner;
typedef struct _CallbackInvocation CallbackInvocation;

typedef void (*WORKER_CALLBACK_FUNCTION)(Runner* runner, CallbackInvocation* callback);

enum {
	CALLBACK_TRANSPORT_QUEUED = 0,
	CALLBACK_TRANSPORT_DIRECT_SIGNAL = 1
};

struct _Runner {
	WORKER_CALLBACK_FUNCTION callbackEnterFunction;
	WORKER_CALLBACK_FUNCTION callbackExitFunction;
	WORKER_CALLBACK_FUNCTION callbackPrepareInvocation;
    CallbackInvocation *callbackStack;
};

struct _Callback {
    Runner* runner;
    void* userData; // This pointer is useful to store debug information
    ffi_closure *closure;
    ffi_cif cif;
    void *functionAddress;
    ffi_type **parameterTypes;
};

struct _CallbackInvocation {
    Callback *callback;
    void *returnHolder;
    void **arguments;
    int transportMode;
    void *transportPrevious;
    //Optional payload used by the runners
    // In the same Thread strategy here we store the state of the interpreter to perform the sig long jump
    // In the worker it puts a semaphore to signal if the call is from another thread that is not the worker.
    // If it is the same it is NULL
    void *payload;
    void *previous;
    int returnSemaphoreIndex;
};

Callback *callback_new(Runner * runner, ffi_type** parameters, sqInt count, ffi_type* returnType);
void callback_release(Callback* callbackData);
void callback_push_invocation(CallbackInvocation *invocation);
int callback_try_return(CallbackInvocation *invocation);
int callback_prepare_return_wait(CallbackInvocation *invocation, int semaphoreIndex);
void callback_cancel_return_wait(CallbackInvocation *invocation, int semaphoreIndex);

CallbackInvocation *queue_next_pending_callback();
CallbackInvocation *queue_next_pending_queued_callback();
void signal_pending_callback();

void initilizeCallbacks(int pharo_semaphore_index);

#endif
