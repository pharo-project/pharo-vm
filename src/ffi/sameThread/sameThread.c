#include "sigjmp_support.h"

#include "pThreadedFFI.h"
#include "vmCallback.h"
#include "pharovm/macros.h"
#include "pharovm/semaphores/pharoSemaphore.h"
#include "pharovm/semaphores/platformSemaphore.h"

#include <pthread.h>

/*
 * The VM thread, as the worker runner keeps its own thread: a pthread_t and
 * pthread_equal.  ioVMThread is not usable here: it is set only in a build
 * with PHARO_VM_IN_WORKER_THREAD, and on Windows its type (DWORD) cannot hold
 * the value of pthread_self().
 * primitiveGetSameThreadRunnerAddress sets the two variables.  A primitive
 * runs in the VM thread, and no callback of this runner exists before the
 * image has the address of the runner.
 */
static pthread_t sameThreadVMThread;
static volatile int sameThreadVMThreadKnown = 0;

void sameThreadCallbackEnter(struct _Runner* runner, struct _CallbackInvocation* callback);
void sameThreadCallbackExit(struct _Runner* runner, struct _CallbackInvocation* callback);
void sameThreadPrepareCallback(struct _Runner* runner, struct _CallbackInvocation* callback);

static Runner sameThreadRunner = {
	sameThreadCallbackEnter,
	sameThreadCallbackExit,
	sameThreadPrepareCallback,
    NULL
};

Primitive(primitiveGetSameThreadRunnerAddress) {

	sqInt externalAddress;

	sameThreadVMThread = pthread_self();
	sameThreadVMThreadKnown = 1;

	externalAddress = instantiateClassindexableSize(classExternalAddress(), sizeof(void*));
    checkFailed();

    writeAddress(externalAddress, &sameThreadRunner);
    checkFailed();

    primitiveEndReturn(externalAddress);
}

/*
 * A callback can come from a thread that is not the VM thread: a library can
 * call a callback from a thread that the library made.  Such a thread must
 * not enter the interpreter.  The interpreter runs in the VM thread only, and
 * an entry from another thread, while the VM thread runs, corrupts the state
 * of the interpreter (a segmentation fault in
 * TFUFFICallbackTest>>testCallbacksInOtherThread).
 *
 * callbackFrontend puts each invocation in the queue of pending callbacks, so
 * the image runs the callback in the VM thread.  For a callback from another
 * thread, the calling thread waits on a platform semaphore until the image
 * returns from the callback (sameThreadCallbackExit).  The worker runner does
 * the same for a callback from a thread that is not its own thread.
 */
typedef struct {
	/* Not NULL: the callback came from a thread that is not the VM thread. */
	Semaphore *returned;
	/* The callback came from the VM thread: the state for the long jump. */
	VMCallbackContext vmcc;
} SameThreadCallbackState;

void sameThreadCallbackEnter(struct _Runner* runner, struct _CallbackInvocation* callback){

	SameThreadCallbackState *state = (SameThreadCallbackState*)callback->payload;
	VMCallbackContext *vmcc;

	if(state->returned != NULL){
		/* The image can return from the callback before this thread comes
		 * here: the semaphore then has the signal, and the wait ends at once. */
		Semaphore *returned = state->returned;
		returned->wait(returned);
		returned->free(returned);
		free(state);
		return;
	}

	vmcc = &state->vmcc;

	if ((!sigsetjmp(vmcc->trampoline, 0))) {
		//Used to mark that is a fake callback!
		vmcc->thunkp = NULL;
		vmcc->stackp = NULL;
		vmcc->intregargsp = NULL;
		vmcc->floatregargsp = NULL;
		ptEnterInterpreterFromCallback(vmcc);
		fprintf(stderr,"Warning; callback failed to invoke\n");
		return;
	}

	free(state);

}

void sameThreadCallbackExit(struct _Runner* runner, struct _CallbackInvocation* callback){

	SameThreadCallbackState *state = (SameThreadCallbackState*)callback->payload;

	if(state->returned != NULL){
		/* The thread that made the callback waits in sameThreadCallbackEnter,
		 * and frees the state after the signal: no use of state after it. */
		Semaphore *returned = state->returned;
		returned->signal(returned);
		return;
	}

	ptExitInterpreterToCallback(&state->vmcc);
}

void sameThreadPrepareCallback(struct _Runner* runner, struct _CallbackInvocation* callback){

	SameThreadCallbackState *state = malloc(sizeof(SameThreadCallbackState));

	if(state == NULL){
		logError("Same thread runner: no memory for the state of a callback");
		abort();
	}

	// threads should be compared using pthread_equal(), since binary comparison == is not portable
	if(!sameThreadVMThreadKnown || pthread_equal(sameThreadVMThread, pthread_self())){
		state->returned = NULL;
	}else{
		state->returned = platform_semaphore_new(0);
	}

	callback->payload = state;
}
