/*
 * pthread_setname_np is a GNU extension on Linux. It must be requested before
 * any system header is included, so this define has to stay at the very top of
 * the file.
 */
#if defined(__linux__) && !defined(_GNU_SOURCE)
# define _GNU_SOURCE
#endif

#include "pThreadedFFI.h"
#include "worker.h"
#include "gilWorker.h"

#include <stdio.h>
#include <ffi.h>
#include <pthread.h>
#include <errno.h>
#include <stdlib.h>
#include <stdint.h>
#include <setjmp.h>
#include <string.h>
#include <unistd.h>

#include "pharovm/sigjmp_support.h"
#include "pharovm/semaphores/pharoSemaphore.h"
#include "pharovm/semaphores/platformSemaphore.h"
#include "pharovm/threadSafeQueue/threadSafeQueue.h"
#include "memoryFence.h"
#include "vmCallback.h"

#define GIL_CTX_STATE_PREPARED 1
#define GIL_CTX_STATE_ATTACHED 2
#define GIL_CTX_STATE_DETACHED 3
#define GIL_CTX_STATE_REATTACH_REQUESTED 4
#define GIL_CTX_STATE_LEAVING 5
#define GIL_CTX_STATE_CLOSED 6
#define GIL_CTX_STATE_ATTACHED_IDLE 7
#define GIL_CTX_STATE_BROKEN -1
#define GIL_CALLBACK_DETACH_GRACE_USECS 25000ULL

sqInt ptEnterInterpreterFromDirectGILCallback(void *aPointer);
sqInt ptExitInterpreterToDirectGILCallback(void *aPointer);

/*
 * Declare the dllexport attribute before the first use in this translation
 * unit: the exported definition sits below, and Windows toolchains reject
 * adding dllexport to a redeclaration after the symbol has been referenced.
 */
EXPORT(sqInt) worker_run_pending_gil_callout_tasks_on_current_thread(void);

#ifdef __APPLE__
# include <dispatch/dispatch.h>
#endif

#ifdef _WIN32
# include <windows.h>
#endif

#if defined(__linux__)
# include <sys/prctl.h>
#endif

struct __Worker {
	Runner runner;
	uint32_t magic;

	int hasToQuit;
	int nestedRuns;

    pthread_t threadId;
    TSQueue *taskQueue;

    //I need to identify when the callbacks come from another thread different than the runner.
    pthread_t selfThread;
    int hasSelfThread;

	void *(*exitFunction)(void *);
	void *activeGILContext;
	char threadName[64];

	struct __Worker *next;
};

static __thread void *currentThreadActiveGILContext = NULL;

static sqInt worker_detach_direct_gil_callback_if_idle(VMGILContext *gilContext, int allowAttachedIdle);
static void worker_reset_direct_gil_stats(VMGILContext *gilContext);

#define WORKER_MAGIC ((uint32_t)0x574b4552)

WorkerTask *worker_next_call(Worker *worker);

/*
 * Detached direct-callback reattach requests.
 *
 * A direct callback that finds its outer callout detached must not write the
 * interpreter's single pending-handoff slot itself: another VM publication may
 * already own it, and clearing it is not a reservation. Instead the callback
 * deposits a request here and waits while pumping callouts that target its own
 * worker. The VM is the only writer of the pending-handoff pair; it finishes
 * the current publication, then takes the request and grants it through this
 * mailbox.
 *
 * A single slot is enough for the GTK main thread, where direct callbacks are
 * serialized. Callbacks on another OS thread wait for the slot. The mutex is
 * only held for mailbox field access; pumping, native execution and interpreter
 * entry happen outside it.
 */
typedef enum {
	GIL_REATTACH_REQUEST_EMPTY = 0,
	GIL_REATTACH_REQUEST_PENDING,
	GIL_REATTACH_REQUEST_TAKEN,
	GIL_REATTACH_REQUEST_GRANTED
} GILReattachRequestState;

typedef struct {
	pthread_mutex_t mutex;
	pthread_cond_t condition;
	GILReattachRequestState state;
	VMGILContext *context;
	Worker *worker;
	int progress;
} GILReattachRequestMailbox;

static GILReattachRequestMailbox gilReattachRequestMailbox = {
	PTHREAD_MUTEX_INITIALIZER,
	PTHREAD_COND_INITIALIZER,
	GIL_REATTACH_REQUEST_EMPTY,
	NULL,
	NULL,
	0
};

static Worker *worker_for_gil_context(VMGILContext *context) {
	WorkerTask *task;

	if(context == NULL || context->task == NULL) {
		return NULL;
	}
	task = (WorkerTask *)context->task;
	return gil_worker_inner((GILWorker *)task->gilWorker);
}

int worker_register_gil_reattach_request(void *aContext) {
	VMGILContext *context;
	Worker *worker;

	context = (VMGILContext *)aContext;
	worker = worker_for_gil_context(context);
	if(context == NULL || worker == NULL) {
		return 0;
	}

	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	while(gilReattachRequestMailbox.state != GIL_REATTACH_REQUEST_EMPTY) {
		pthread_cond_wait(
			&gilReattachRequestMailbox.condition,
			&gilReattachRequestMailbox.mutex);
	}
	gilReattachRequestMailbox.context = context;
	gilReattachRequestMailbox.worker = worker;
	gilReattachRequestMailbox.progress = 0;
	gilReattachRequestMailbox.state = GIL_REATTACH_REQUEST_PENDING;
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);

	return 1;
}

int worker_has_gil_reattach_request(void) {
	int hasRequest;

	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	hasRequest = gilReattachRequestMailbox.state != GIL_REATTACH_REQUEST_EMPTY;
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);

	return hasRequest;
}

void *worker_take_gil_reattach_request(void) {
	VMGILContext *context;

	context = NULL;
	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	if(gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_PENDING) {
		gilReattachRequestMailbox.state = GIL_REATTACH_REQUEST_TAKEN;
		context = gilReattachRequestMailbox.context;
	}
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);

	return context;
}

void worker_grant_gil_reattach_request(void *aContext) {
	VMGILContext *context;

	context = (VMGILContext *)aContext;
	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	if(gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_TAKEN
		&& gilReattachRequestMailbox.context == context) {
		gilReattachRequestMailbox.state = GIL_REATTACH_REQUEST_GRANTED;
		pthread_cond_broadcast(&gilReattachRequestMailbox.condition);
	}
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);
}

void worker_clear_gil_reattach_request(void *aContext) {
	VMGILContext *context;

	context = (VMGILContext *)aContext;
	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	/*
	 * The VM clears after servicing a request, but the next GTK callback can
	 * already have registered a fresh request for the same reused context by
	 * then. Only the request the VM actually took/granted may be cleared; a
	 * PENDING request belongs to the next callback and must survive this late
	 * clear.
	 */
	if(gilReattachRequestMailbox.context == context
		&& (gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_TAKEN
			|| gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_GRANTED)) {
		gilReattachRequestMailbox.state = GIL_REATTACH_REQUEST_EMPTY;
		gilReattachRequestMailbox.context = NULL;
		gilReattachRequestMailbox.worker = NULL;
		gilReattachRequestMailbox.progress = 0;
		pthread_cond_broadcast(&gilReattachRequestMailbox.condition);
	}
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);
}

/*
 * Called by the VM after dispatching a worker task. If the waiting callback's
 * worker just received work, wake it so it can pump that task itself. This also
 * closes the window where the callback checked an empty queue and was about to
 * block while the VM enqueued the very task it must run.
 */
void worker_notify_gil_reattach_progress_for_gil_worker(void *aWorker) {
	Worker *worker;

	worker = gil_worker_inner((GILWorker *)aWorker);
	if(worker == NULL) {
		return;
	}

	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	if((gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_PENDING
		|| gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_TAKEN)
		&& gilReattachRequestMailbox.worker == worker) {
		gilReattachRequestMailbox.progress = 1;
		pthread_cond_broadcast(&gilReattachRequestMailbox.condition);
	}
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);
}

/*
 * Wait until the mailbox needs the callback again.
 * Returns 1 when the request has been granted, 0 when the callback should run
 * the current-thread pump and retry, and -1 when the request disappeared.
 */
int worker_wait_gil_reattach_progress(void *aContext) {
	VMGILContext *context;
	int result;

	context = (VMGILContext *)aContext;
	result = 0;

	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	for(;;) {
		if(gilReattachRequestMailbox.context != context
			|| gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_EMPTY) {
			result = -1;
			break;
		}
		if(gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_GRANTED) {
			result = 1;
			break;
		}
		if(gilReattachRequestMailbox.progress) {
			gilReattachRequestMailbox.progress = 0;
			result = 0;
			break;
		}
		pthread_cond_wait(
			&gilReattachRequestMailbox.condition,
			&gilReattachRequestMailbox.mutex);
	}
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);

	return result;
}

int worker_gil_reattach_request_is_granted(void *aContext) {
	VMGILContext *context;
	int granted;

	context = (VMGILContext *)aContext;
	granted = 0;

	pthread_mutex_lock(&gilReattachRequestMailbox.mutex);
	granted = gilReattachRequestMailbox.context == context
		&& gilReattachRequestMailbox.state == GIL_REATTACH_REQUEST_GRANTED;
	pthread_mutex_unlock(&gilReattachRequestMailbox.mutex);

	return granted;
}

int worker_wait_for_gil_reattach_grant(void *aContext) {
	VMGILContext *context;
	int progress;

	context = (VMGILContext *)aContext;
	for(;;) {
		if(worker_gil_reattach_request_is_granted(context)) {
			return 1;
		}

		/*
		 * A GIL_CALLOUT targeting this callback's worker can only run here: the
		 * callback is blocking the thread that normally drains it. Do not hold
		 * the mailbox lock across this execution.
		 */
		worker_run_pending_gil_callout_tasks_on_current_thread();

		if(worker_gil_reattach_request_is_granted(context)) {
			return 1;
		}

		progress = worker_wait_gil_reattach_progress(context);
		if(progress < 0) {
			return 0;
		}
		if(progress > 0) {
			return 1;
		}
	}
}

Worker *worker_try_resolve_handle(void *handle) {
	Worker *worker;

	if (handle == NULL) {
		return NULL;
	}

	worker = (Worker *)handle;
	if (worker->magic != WORKER_MAGIC) {
		return NULL;
	}

	return worker;
}

void worker_set_exit_function(Worker *worker, void *exitFunction){
	worker->exitFunction = exitFunction;
}

static int worker_has_direct_gil_callback_path(Worker *worker) {
	(void)worker;
	return currentThreadActiveGILContext != NULL;
}

static void worker_wait_for_direct_gil_handoff_clear(VMGILContext *gilContext) {
	if(gilContext == NULL) {
		return;
	}

	/*
	 * A detached direct callback can return into GTK quickly enough that a new
	 * callback arrives before the VM thread clears the previous published
	 * handoff. Keep the GTK thread parked here until the VM thread finishes the
	 * handback bookkeeping; otherwise the next callback trips the "unexpected
	 * pending handoff" guard during reattach.
	 */
	while(gilContext->handoffState == 2) {
		sqLowLevelMFence();
		sqLowLevelYield();
	}
}

static void worker_reset_direct_gil_stats(VMGILContext *gilContext) {
	if(gilContext == NULL) {
		return;
	}

	gilContext->directCallbackCount = 0;
	gilContext->directCallbackTopLevelCount = 0;
	gilContext->directCallbackReattachCount = 0;
	gilContext->directCallbackCloneCount = 0;
	gilContext->directCallbackStickyCount = 0;
	gilContext->retainedDirectCallbackProcess = 0;
	gilContext->retainedNestedDirectCallbackProcess = 0;
	gilContext->directCallbackMaxAttachCount = 0;
	gilContext->directCallbackSchedulerEscapeCount = 0;
	gilContext->directCallbackLastSchedulerEscapeSource = 0;
	gilContext->lastDirectCallbackLeaveUsecs = 0;
}

static sqInt worker_detach_direct_gil_callback_if_idle(VMGILContext *gilContext, int allowAttachedIdle) {
	WorkerTask *task;
	int detachableState;
	usqLong lastCallbackLeaveUsecs;
	usqLong nowUsecs;

	if(gilContext == NULL || gilContext->attachCount != 0) {
		return 0;
	}

	detachableState = gilContext->sessionState;
	if(detachableState == GIL_CTX_STATE_ATTACHED_IDLE) {
		if(!allowAttachedIdle) {
			return 0;
		}
	} else if(detachableState != GIL_CTX_STATE_LEAVING) {
		return 0;
	}

	if(detachableState == GIL_CTX_STATE_ATTACHED_IDLE
		&& gilContext->detachPolicy == GIL_CALLBACK_DETACH_HYBRID) {
		lastCallbackLeaveUsecs = gilContext->lastDirectCallbackLeaveUsecs;
		nowUsecs = ioUTCMicroseconds();
		if(lastCallbackLeaveUsecs != 0
			&& nowUsecs >= lastCallbackLeaveUsecs
			&& nowUsecs - lastCallbackLeaveUsecs < GIL_CALLBACK_DETACH_GRACE_USECS) {
			return 0;
		}
	}

	task = (WorkerTask *)gilContext->task;
	gilContext->sessionState = GIL_CTX_STATE_DETACHED;
	gilContext->ownerState = 1;
	if(task != NULL && task->callbackSemaphore != NULL && gilContext->handoffState == 2) {
		Semaphore *callbackSemaphore = (Semaphore *)task->callbackSemaphore;
		callbackSemaphore->signal(callbackSemaphore);
		worker_wait_for_direct_gil_handoff_clear(gilContext);
	}

	return 1;
}

static void worker_enter_direct_gil_callback(CallbackInvocation *invocation) {
	VMCallbackContext *vmcc;

	vmcc = (VMCallbackContext *)invocation->payload;
	if ((!sigsetjmp(vmcc->trampoline, 0))) {
		vmcc->activeGILContext = currentThreadActiveGILContext;
		vmcc->previousGILContext = NULL;
		vmcc->thunkp = NULL;
		vmcc->stackp = NULL;
		vmcc->intregargsp = NULL;
		vmcc->floatregargsp = NULL;
		ptEnterInterpreterFromDirectGILCallback(vmcc);
		fprintf(stderr, "Warning; GIL callback failed to invoke\n");
		return;
	}
}

void worker_finalize_direct_gil_callback(CallbackInvocation *invocation) {
	if(currentThreadActiveGILContext != NULL) {
		VMGILContext *gilContext = (VMGILContext *)currentThreadActiveGILContext;
		if(gilContext->detachPolicy == GIL_CALLBACK_DETACH_HYBRID
			&& gilContext->attachCount == 0) {
			gilContext->lastDirectCallbackLeaveUsecs = ioUTCMicroseconds();
		}
		worker_detach_direct_gil_callback_if_idle(
			gilContext,
			gilContext->detachPolicy != GIL_CALLBACK_DETACH_HYBRID);
	}
	(void)invocation;
}

sqInt worker_activate_pending_gil_detach(void) {
	VMGILContext *gilContext;

	gilContext = (VMGILContext *)currentThreadActiveGILContext;
	if(gilContext == NULL || gilContext->detachPolicy != GIL_CALLBACK_DETACH_HYBRID) {
		return 0;
	}

	return worker_detach_direct_gil_callback_if_idle(
		gilContext,
		1);
}

EXPORT(sqInt) worker_force_pending_gil_detach(void) {
	VMGILContext *gilContext;

	gilContext = (VMGILContext *)currentThreadActiveGILContext;
	if(gilContext == NULL || gilContext->detachPolicy != GIL_CALLBACK_DETACH_HYBRID) {
		return 0;
	}

	gilContext->lastDirectCallbackLeaveUsecs = 0;
	return worker_detach_direct_gil_callback_if_idle(
		gilContext,
		1);
}

EXPORT(sqInt) worker_force_pending_gil_detach_if_handoff_waiting(void) {
	VMGILContext *gilContext;

	gilContext = (VMGILContext *)currentThreadActiveGILContext;
	if(gilContext == NULL
		|| gilContext->detachPolicy != GIL_CALLBACK_DETACH_HYBRID
		|| gilContext->handoffState != 2) {
		return 0;
	}

	gilContext->lastDirectCallbackLeaveUsecs = 0;
	return worker_detach_direct_gil_callback_if_idle(
		gilContext,
		1);
}

sqInt worker_activate_pending_gil_detach_callback(void *data) {
	VMGILContext *gilContext;

	(void)data;
	gilContext = (VMGILContext *)currentThreadActiveGILContext;
	if(gilContext == NULL || gilContext->detachPolicy != GIL_CALLBACK_DETACH_HYBRID) {
		return 0;
	}
	if(worker_activate_pending_gil_detach()) {
		return 0;
	}
	if(gilContext->sessionState == GIL_CTX_STATE_ATTACHED_IDLE
		&& gilContext->attachCount == 0
		&& gilContext->activeCalloutDepth > 0) {
		return 1;
	}
	return 0;
}

void worker_enter_callback(Runner* runner, CallbackInvocation* invocation){

	Worker *worker = (Worker*)runner;
	/*
	 * As I have to detect if the callback is in the same thread or not, I will use the payload.
	 * If the callback is in the same thread that the runner I have to call the worker_run loop
	 * so I can have reentrant calls.
	 * If the callback is in another thread, the payload will have a platform semaphore.
	 * With this semaphore I can wait until the callback come back.
	 */

	if(worker_has_direct_gil_callback_path(worker)) {
		worker_enter_direct_gil_callback(invocation);
		return;
	}

	if(invocation->payload == NULL){
		worker_run(worker);
		return;
	}

	Semaphore* s = (Semaphore*)invocation->payload;
	s->wait(s);
	s->free(s);

	return;
}

void worker_callback_return(Runner* worker, CallbackInvocation *invocation){
    /* A queued callback can return while a direct GIL callback lends the
     * interpreter to other image processes. Its payload remains queued. */
    if(invocation->transportMode == CALLBACK_TRANSPORT_DIRECT_SIGNAL) {
		VMCallbackContext *vmcc = (VMCallbackContext *)invocation->payload;
		ptExitInterpreterToDirectGILCallback(vmcc);
		return;
	}

    WorkerTask *task = worker_task_new_callback(invocation);
    worker_add_call((Worker*)worker, task);
}

int worker_can_return_direct_gil_callback(CallbackInvocation *invocation) {
	VMGILContext *context = (VMGILContext *)currentThreadActiveGILContext;
	return context != NULL && context->activeCallbackContext == invocation->payload;
}

void worker_callback_prepare(Runner* worker, CallbackInvocation *invocation){
	// If we are in the same thread that the runner, I will just put NULL, this is a mark to the process to handle callbacks from other threads.
	// If the thread is other, I will put a platform semaphore, so the callback invocator can wait on it, and the runner loop signals it.

  // threads should be compared using pthread_equal(), since binary comparison == is not portable
	if(worker_has_direct_gil_callback_path((Worker *)worker)){
		invocation->transportMode = CALLBACK_TRANSPORT_DIRECT_SIGNAL;
		invocation->payload = calloc(1, sizeof(VMCallbackContext));
		if(invocation->payload == NULL) {
			error("Could not allocate direct GIL callback context");
			abort();
		}
	}else if(pthread_equal(((Worker*)worker)->selfThread, pthread_self())){
		invocation->payload = NULL;
	}else{
		invocation->payload = platform_semaphore_new(0);
	}
}


static void executeWorkerTask(Worker *worker, WorkerTask *task);
static void executeGILWorkerTask(Worker *worker, WorkerTask *task);
static void executeGILEvalTask(Worker *worker, WorkerTask *task);
static void executeDetachedGILWorkerTask(Worker *worker, WorkerTask *task);
static void failGILWorkerTask(WorkerTask *task, VMGILContext *gilContext, Semaphore *handbackSemaphore, const char *reason);
static void worker_apply_thread_name(Worker *worker, pthread_t threadId);

/*
 * Publish tracing: the interpreter records each GIL handoff publish before
 * signalling the worker. If a worker task then fails its state checks, the
 * recorded sequence shows which transition raced.
 */
#define GIL_PUBLISH_TRACE_SIZE 16

typedef struct {
	void *context;
	void *task;
	sqInt ownerState;
	sqInt sessionState;
	sqInt handoffState;
	sqInt attachCount;
	void *thread;
} GILPublishTraceEntry;

static GILPublishTraceEntry gilPublishTrace[GIL_PUBLISH_TRACE_SIZE];
static volatile sqInt gilPublishTraceIndex = 0;

EXPORT(void) gil_trace_publish(void *context, void *task, sqInt ownerState, sqInt sessionState, sqInt handoffState, sqInt attachCount) {
	sqInt index = gilPublishTraceIndex++ % GIL_PUBLISH_TRACE_SIZE;
	GILPublishTraceEntry *entry = &gilPublishTrace[index];
	entry->context = context;
	entry->task = task;
	entry->ownerState = ownerState;
	entry->sessionState = sessionState;
	entry->handoffState = handoffState;
	entry->attachCount = attachCount;
	entry->thread = (void *)pthread_self();
}

static void gil_dump_publish_trace(void) {
	sqInt count = gilPublishTraceIndex;
	sqInt oldest = count > GIL_PUBLISH_TRACE_SIZE ? count - GIL_PUBLISH_TRACE_SIZE : 0;
	sqInt i;
	logError("GIL publish trace (%ld published):", (long)count);
	for(i = oldest; i < count; i++) {
		GILPublishTraceEntry *entry = &gilPublishTrace[i % GIL_PUBLISH_TRACE_SIZE];
		logError("  publish[%ld] context=%p task=%p owner=%ld session=%ld handoff=%ld attach=%ld thread=%p",
			(long)i, entry->context, entry->task,
			(long)entry->ownerState, (long)entry->sessionState,
			(long)entry->handoffState, (long)entry->attachCount,
			entry->thread);
	}
}


void worker_set_name(Worker *worker, const char *name) {
	pthread_t targetThread;

	if (worker == NULL) {
		return;
	}

	if (name == NULL || name[0] == '\0') {
		worker->threadName[0] = '\0';
		return;
	}

	strncpy(worker->threadName, name, sizeof(worker->threadName) - 1);
	worker->threadName[sizeof(worker->threadName) - 1] = '\0';

	/*
	 * Publish the name before reading hasSelfThread: the worker thread reads
	 * threadName right after setting hasSelfThread, and either side must be
	 * able to see the other's store.
	 */
	sqLowLevelMFence();

	/*
	 * Spawned workers expose the pthread created for them. Workers created
	 * without a thread of their own (the VM main thread worker) capture the
	 * creating thread, which is the one that runs them.
	 */
	targetThread = worker->hasSelfThread ? worker->selfThread : worker->threadId;
	worker_apply_thread_name(worker, targetThread);
}

void worker_execute_active_gil_callout(void *gilContext, ffi_cif *cif, void *externalFunction, void *returnHolder, void *callParameters) {
	void *previousGILContext;
	VMGILContext *activeContext;

	previousGILContext = currentThreadActiveGILContext;
	currentThreadActiveGILContext = gilContext;
	activeContext = (VMGILContext *)gilContext;
	if(activeContext != NULL) {
		activeContext->activeCalloutDepth += 1;
	}

	ffi_call(
		cif,
		externalFunction,
		returnHolder,
		callParameters);

	if(activeContext != NULL) {
		activeContext->activeCalloutDepth -= 1;
	}
	currentThreadActiveGILContext = previousGILContext;
}

/*
 * Answer the GIL context that owns the interpreter on the calling OS thread.
 * Unlike the interpreter-wide gilActiveContext, this value is thread-local and
 * therefore safe to consult while the VM thread and the GIL worker thread are
 * both active.
 */
void *worker_current_thread_active_gil_context(void) {
	return currentThreadActiveGILContext;
}

/*
 * Report why a GIL callout was rejected. This happens only when the calling
 * thread is not the GIL worker (the direct path would have handled it), so the
 * dump records which context the VM thread and the worker were using.
 */
void worker_log_rejected_gil_callout(void *threadContext, void *activeContext, void *pendingContext) {
	VMGILContext *thread = (VMGILContext *)threadContext;
	VMGILContext *active = (VMGILContext *)activeContext;
	VMGILContext *pending = (VMGILContext *)pendingContext;

	logError("GIL_CALLOUT rejected: threadContext=%p threadState=%d attach=%d active=%p activeState=%d pending=%p pendingState=%d",
		threadContext,
		thread != NULL ? thread->sessionState : -1,
		thread != NULL ? thread->attachCount : -1,
		activeContext,
		active != NULL ? active->sessionState : -1,
		pendingContext,
		pending != NULL ? pending->sessionState : -1);
}

static void worker_apply_thread_name(Worker *worker, pthread_t threadId) {
	char truncatedName[16];

	if (worker->threadName[0] == '\0') {
		return;
	}

	strncpy(truncatedName, worker->threadName, sizeof(truncatedName) - 1);
	truncatedName[sizeof(truncatedName) - 1] = '\0';

#if defined(__APPLE__)
	/*
	 * Darwin only names the calling thread, so a name is applied by the
	 * worker itself when it starts (see worker_run).
	 */
	if (pthread_equal(threadId, pthread_self())) {
		pthread_setname_np(truncatedName);
	}
#elif defined(__linux__) && defined(__GLIBC__)
	/*
	 * glibc can name any thread of the process, so the VM thread can name a
	 * worker (and rename it later) without waiting for the worker to run.
	 */
	pthread_setname_np(threadId, truncatedName);
#elif defined(__linux__)
	/*
	 * Non-glibc C libraries (musl) only expose per-thread naming.
	 */
	if (pthread_equal(threadId, pthread_self())) {
		prctl(PR_SET_NAME, truncatedName, 0, 0, 0);
	}
#endif
}


Worker *worker_newSpawning(int spawn) {
    Worker *worker = (Worker *)malloc(sizeof(Worker));
    
	worker->magic = WORKER_MAGIC;
	worker->hasToQuit = false;
    worker->nestedRuns = 0;
    worker->next = NULL;

	worker->exitFunction = NULL;
	worker->activeGILContext = NULL;
	worker->threadName[0] = '\0';
	worker->hasSelfThread = false;

	/*
	 * A worker created without spawning a thread runs on the thread that
	 * creates it (the VM main thread), so that thread is its naming target.
	 * Spawned workers get their thread id from pthread_create below.
	 */
	worker->threadId = pthread_self();

	worker->taskQueue = threadsafe_queue_new(platform_semaphore_new(0));
    worker->runner.callbackEnterFunction = worker_enter_callback;
    worker->runner.callbackExitFunction = worker_callback_return;
    worker->runner.callbackPrepareInvocation = worker_callback_prepare;
    worker->runner.callbackStack = NULL;

    if(spawn){
    	if (pthread_create(&(worker->threadId), NULL, worker_run, (void *)worker) != 0) {
    		perror("pthread_create() error");
    		return NULL;
    	}

    	pthread_detach(worker->threadId);
    }

    return worker;
}

Worker *worker_new(){
	return worker_newSpawning(true);
}

void worker_release(Worker *worker) {
    WorkerTask *task = worker_task_new_release();
    worker_add_call((Worker*)worker, task);
}

void worker_dispatch_callout(Worker *worker, WorkerTask *task) {
    worker_add_call(worker, task);
}

void worker_add_call(Worker *worker, WorkerTask *task) {
    threadsafe_queue_put(worker->taskQueue, task);

	if(worker->exitFunction != NULL) {
		worker->exitFunction(NULL);
	}
}

WorkerTask *worker_next_call(Worker *worker) {
	if(worker->hasToQuit){
		if(threadsafe_queue_size(worker->taskQueue) == 0)
			return NULL;
	}

	return (WorkerTask *)threadsafe_queue_take(worker->taskQueue);
}

EXPORT(sqInt) worker_run_pending_gil_tasks(void) {
	VMGILContext *activeContext;
	WorkerTask *activeTask;
	Worker *worker;
	sqInt processed;
	int budget;

	activeContext = (VMGILContext *)currentThreadActiveGILContext;
	if(activeContext == NULL || activeContext->task == NULL) {
		return 0;
	}

	activeTask = (WorkerTask *)activeContext->task;
	worker = gil_worker_inner((GILWorker *)activeTask->gilWorker);
	if(worker == NULL
		|| !worker->hasSelfThread
		|| !pthread_equal(worker->selfThread, pthread_self())) {
		return 0;
	}

	if(threadsafe_queue_size(worker->taskQueue) == 0) {
		return 0;
	}

	activeContext->lastDirectCallbackLeaveUsecs = 0;
	worker_detach_direct_gil_callback_if_idle(
		activeContext,
		1);

	processed = 0;
	budget = 64;
	while(budget-- > 0 && threadsafe_queue_size(worker->taskQueue) > 0) {
		WorkerTask *task = worker_next_call(worker);
		if(task == NULL) {
			break;
		}

		processed++;
		switch(task->type) {
			case WORKER_RELEASE:
				worker->hasToQuit = true;
				break;

			case CALLOUT:
				executeWorkerTask(worker, task);
				break;

			case GIL_CALLOUT:
				executeGILWorkerTask(worker, task);
				break;

			case GIL_EVAL:
				executeGILEvalTask(worker, task);
				break;

			case GIL_DETACHABLE_CALLOUT:
				executeDetachedGILWorkerTask(worker, task);
				break;

			case CALLBACK_RETURN:
				if(task->callbackSemaphore) {
					Semaphore *callbackSemaphore = (Semaphore *)task->callbackSemaphore;
					callbackSemaphore->signal(callbackSemaphore);
				} else {
					return processed;
				}
				break;

			default:
				logError("Unsupported task type during GIL poll drain: %d", task->type);
				break;
		}

		if(worker->hasToQuit && threadsafe_queue_size(worker->taskQueue) == 0) {
			break;
		}
	}

	return processed;
}

/*
 * Process only tasks that a waiting direct callback may safely run itself.
 *
 * The caller is a detached direct callback waiting for its reattach grant. Its
 * worker queue is not otherwise drained while the callback blocks the GTK
 * thread, so a GIL_CALLOUT dispatched to that same worker must be executed by
 * this pump. Queue insertion is not a grant: executeGILWorkerTask waits on the
 * task's handoff semaphore, and the VM publishes the grant before enqueueing.
 *
 * CALLBACK_RETURN tasks with a semaphore are safe: they only wake a callback
 * from another thread and never enter the interpreter. Everything else is left
 * untouched at the head of the queue. GIL_EVAL and GIL_DETACHABLE_CALLOUT would
 * re-enter the interpreter or the GTK loop, and an ordinary CALLOUT can invoke
 * callbacks; those cases must be proven unreachable rather than consumed here.
 */
EXPORT(sqInt) worker_run_pending_gil_callout_tasks_on_current_thread(void) {
	VMGILContext *activeContext;
	WorkerTask *activeTask;
	Worker *worker;
	sqInt processed;
	int budget;

	activeContext = (VMGILContext *)currentThreadActiveGILContext;
	if(activeContext == NULL || activeContext->task == NULL) {
		return 0;
	}

	activeTask = (WorkerTask *)activeContext->task;
	worker = gil_worker_inner((GILWorker *)activeTask->gilWorker);
	if(worker == NULL
		|| !worker->hasSelfThread
		|| !pthread_equal(worker->selfThread, pthread_self())) {
		return 0;
	}

	processed = 0;
	budget = 8;
	while(budget-- > 0) {
		WorkerTask *head;
		WorkerTask *task;

		head = (WorkerTask *)threadsafe_queue_peek(worker->taskQueue);
		if(head == NULL) {
			break;
		}

		if(head->type == CALLBACK_RETURN) {
			if(head->callbackSemaphore == NULL) {
				/* The same-thread worker loop owns this one. Leave it queued. */
				break;
			}
			task = worker_next_call(worker);
			if(task == NULL) {
				break;
			}
			processed++;
			((Semaphore *)task->callbackSemaphore)->signal(
				(Semaphore *)task->callbackSemaphore);
			continue;
		}

		if(head->type != GIL_CALLOUT) {
			logError(
				"GIL callback pump stopped at unsupported queue head type=%d task=%p",
				head->type,
				head);
			break;
		}

		/*
		 * The worker queue has a single consumer on its self-thread. The peeked
		 * head remains owned by the queue until this immediate take.
		 */
		task = worker_next_call(worker);
		if(task == NULL) {
			break;
		}

		processed++;
		executeGILWorkerTask(worker, task);
	}

	return processed;
}

void *worker_run(void *aWorker) {
    WorkerTask *task = NULL;
    Worker* worker = (Worker*)aWorker;
    int myRun = worker->nestedRuns;

    worker->selfThread = pthread_self();
    worker->hasSelfThread = true;
    /*
     * Publish the thread identity before reading threadName, so a name stored
     * by worker_set_name just before this point is visible here.
     */
    sqLowLevelMFence();
    worker_apply_thread_name(worker, worker->selfThread);
    worker->nestedRuns ++;

    while(true) {
        task = worker_next_call(worker);

        if (task) {
        	switch(task->type){
        		case WORKER_RELEASE:
        			worker->hasToQuit = true;
        			//We wait in case we need to receive a callback_return message
        			#ifdef _WIN32
        			 Sleep(1);
        			#else
        			 sleep(1);
        			#endif
        			break;

        		case CALLOUT:
					executeWorkerTask((Worker *)worker, task);
        			break;

			case GIL_CALLOUT:
					executeGILWorkerTask((Worker *)worker, task);
					break;

			case GIL_EVAL:
					executeGILEvalTask((Worker *)worker, task);
					break;

			case GIL_DETACHABLE_CALLOUT:
					executeDetachedGILWorkerTask((Worker *)worker, task);
					break;

        		case CALLBACK_RETURN:
                    // stop consuming tasks and return
                	/*
                	 * If we have a semaphore we signal it, if not we return
                	 * This is to handle callbacks from different threads.
                	 * I have to return if the callback is in the same thread that the worker (when it is a result of a call in a callout)
                	 * If the callback is from another thread, just we need to signal the semaphore.
                	 */
					if(task->callbackSemaphore) {
                		Semaphore* callbackSemaphore = (Semaphore*)task->callbackSemaphore;
                		callbackSemaphore->signal(callbackSemaphore);
					} else {
						goto exit_run;
                	}

        			break;

        		default:
                    logError("Unsupported task type: %d", task->type);
                    perror("");
        	}
        } else {
        	if(worker->hasToQuit)
        		break;
        	else
        		perror("No callbacks in the queue");
        }
    }

exit_run:
    logInfo("Finishing Nested run: %d from %d\n", worker->nestedRuns, myRun);

    worker->nestedRuns --;

	if(worker->nestedRuns == 0) {
    	worker->magic = 0;
    	threadsafe_queue_free(worker->taskQueue);
    	free(worker);
	}
    
	return NULL;
}

static void executeWorkerTask(Worker *worker, WorkerTask *task) {
	(void)worker;

	if (task->anExternalFunction == NULL) {
		logError("CALLOUT failure task=%p reason=null external function", task);
		signalSemaphoreWithIndex(task->semaphoreIndex);
		return;
	}

    ffi_call(
             task->cif,
             task->anExternalFunction,
             task->returnHolderAddress,
             task->callParametersAddress);
    
    signalSemaphoreWithIndex(task->semaphoreIndex);
}

static void executeGILWorkerTask(Worker *worker, WorkerTask *task) {
	Semaphore *handoffSemaphore;
	Semaphore *handbackSemaphore;
	VMGILContext *gilContext;
	void *previousGILContext;
	void *previousThreadGILContext;

	handoffSemaphore = (Semaphore *)task->queueHandle;
	handbackSemaphore = (Semaphore *)task->callbackSemaphore;
	gilContext = (VMGILContext *)task->gilContext;

	if(handoffSemaphore == NULL || handbackSemaphore == NULL || gilContext == NULL) {
		failGILWorkerTask(task, gilContext, handbackSemaphore, "missing synchronization primitives");
		return;
	}

	if(task->anExternalFunction == NULL) {
		failGILWorkerTask(task, gilContext, handbackSemaphore, "null external function");
		return;
	}

	if(gilContext->ownerState != 2) {
		failGILWorkerTask(task, gilContext, handbackSemaphore, "unexpected owner state before handoff wait");
		return;
	}

	handoffSemaphore->wait(handoffSemaphore);
	gilContext->ownerState = 3;
	gilContext->sessionState = GIL_CTX_STATE_ATTACHED;
	gilContext->attachCount = 1;
	/*
	 * A pumping callback can execute this task while its own context is the
	 * thread-local value but the worker still records an outer context (or the
	 * other way around). Preserve and restore the two independently.
	 */
	previousGILContext = worker->activeGILContext;
	previousThreadGILContext = currentThreadActiveGILContext;
	worker->activeGILContext = gilContext;
	currentThreadActiveGILContext = gilContext;

	ffi_call(
			 task->cif,
			 task->anExternalFunction,
			 task->returnHolderAddress,
			 task->callParametersAddress);

	currentThreadActiveGILContext = previousThreadGILContext;
	worker->activeGILContext = previousGILContext;
	signalSemaphoreWithIndex(task->semaphoreIndex);
	gilContext->ownerState = 4;
	gilContext->sessionState = GIL_CTX_STATE_CLOSED;
	handbackSemaphore->signal(handbackSemaphore);
	/*
	 * Completion is not permission to return to GTK yet. The VM must clear
	 * the published handoff and release its context before another callback
	 * can borrow the interpreter. Otherwise that callback can see the old
	 * pending handoff while the VM is already resuming Smalltalk.
	 *
	 * The VM acknowledges on the handoff semaphore after releasing the
	 * context. Use only the saved semaphore here, never gilContext or task.
	 */
	handoffSemaphore->wait(handoffSemaphore);
}

static void executeGILEvalTask(Worker *worker, WorkerTask *task) {
	Semaphore *handoffSemaphore;
	Semaphore *handbackSemaphore;
	VMGILContext *gilContext;
	void *previousGILContext;
	void *previousThreadGILContext;
	int acknowledgeHandback;

	handoffSemaphore = (Semaphore *)task->queueHandle;
	handbackSemaphore = (Semaphore *)task->callbackSemaphore;
	gilContext = (VMGILContext *)task->gilContext;

	if(handoffSemaphore == NULL || handbackSemaphore == NULL || gilContext == NULL) {
		failGILWorkerTask(task, gilContext, handbackSemaphore, "missing synchronization primitives");
		return;
	}

	if(gilContext->ownerState != 2) {
		failGILWorkerTask(task, gilContext, handbackSemaphore, "unexpected owner state before eval handoff wait");
		return;
	}

	previousGILContext = worker->activeGILContext;
	previousThreadGILContext = currentThreadActiveGILContext;

	for(;;) {
		handoffSemaphore->wait(handoffSemaphore);
		gilContext->ownerState = 3;
		gilContext->sessionState = GIL_CTX_STATE_ATTACHED;
		gilContext->attachCount = 1;
		worker->activeGILContext = gilContext;
		currentThreadActiveGILContext = gilContext;

		if (!sigsetjmp(gilContext->trampoline, 0)) {
			ptEnterInterpreterFromGILWorkerContext(gilContext);
		}

		if(gilContext->sessionState == GIL_CTX_STATE_DETACHED) {
			currentThreadActiveGILContext = gilContext;
			worker->activeGILContext = gilContext;
			gilContext->ownerState = 1;
			handbackSemaphore->signal(handbackSemaphore);
			continue;
		}

		currentThreadActiveGILContext = previousThreadGILContext;
		worker->activeGILContext = previousGILContext;
		gilContext->ownerState = 4;
		acknowledgeHandback = gilContext->sessionState != GIL_CTX_STATE_BROKEN;
		if(acknowledgeHandback) {
			gilContext->sessionState = GIL_CTX_STATE_CLOSED;
		}
		handbackSemaphore->signal(handbackSemaphore);
		if(acknowledgeHandback) {
			handoffSemaphore->wait(handoffSemaphore);
		}
		return;
	}
}

static void executeDetachedGILWorkerTask(Worker *worker, WorkerTask *task) {
	VMGILContext *gilContext;
	void *previousGILContext;
	void *previousWorkerContext;

	gilContext = (VMGILContext *)task->gilContext;
	if(gilContext == NULL) {
		logError("GIL_DETACHABLE_CALLOUT failure task=%p reason=missing gil context", task);
		signalSemaphoreWithIndex(task->semaphoreIndex);
		return;
	}

	if(task->anExternalFunction == NULL) {
		logError("GIL_DETACHABLE_CALLOUT failure task=%p reason=null external function", task);
		signalSemaphoreWithIndex(task->semaphoreIndex);
		return;
	}

	previousGILContext = currentThreadActiveGILContext;
	previousWorkerContext = worker->activeGILContext;
	worker->activeGILContext = gilContext;
	currentThreadActiveGILContext = gilContext;
	gilContext->sessionState = GIL_CTX_STATE_DETACHED;
	gilContext->ownerState = 1;
	gilContext->attachCount = 0;
	worker_reset_direct_gil_stats(gilContext);

	/*
	 * Detachable callouts still need activeCalloutDepth tracking while the
	 * foreign function is executing. Direct callbacks use this to distinguish
	 * "callback returned while outer detached callout is still running" from
	 * "callback returned after the outer detached callout has already finished".
	 */
	worker_execute_active_gil_callout(
		gilContext,
		task->cif,
		task->anExternalFunction,
		task->returnHolderAddress,
		task->callParametersAddress);

	if(gilContext->attachCount == 0
		&& (gilContext->sessionState == GIL_CTX_STATE_ATTACHED
			|| gilContext->sessionState == GIL_CTX_STATE_ATTACHED_IDLE
			|| gilContext->sessionState == GIL_CTX_STATE_LEAVING)) {
		gilContext->lastDirectCallbackLeaveUsecs = 0;
		worker_detach_direct_gil_callback_if_idle(
			gilContext,
			1);
	}

	if(gilContext->attachCount != 0 || gilContext->sessionState != GIL_CTX_STATE_DETACHED) {
		logError("GIL_DETACHABLE_CALLOUT failure task=%p reason=outer callout finished while attached context=%p attachCount=%d sessionState=%d",
			task, gilContext, gilContext->attachCount, gilContext->sessionState);
		gilContext->ownerState = 5;
		gilContext->sessionState = GIL_CTX_STATE_BROKEN;
	} else {
		gilContext->ownerState = 4;
		gilContext->sessionState = GIL_CTX_STATE_CLOSED;
	}

	currentThreadActiveGILContext = previousGILContext;
	worker->activeGILContext = previousWorkerContext;
	signalSemaphoreWithIndex(task->semaphoreIndex);
}

static void failGILWorkerTask(WorkerTask *task, VMGILContext *gilContext, Semaphore *handbackSemaphore, const char *reason) {
	logError("GIL_CALLOUT failure task=%p reason=%s handoff=%p handback=%p context=%p type=%d",
		task, reason, task->queueHandle, task->callbackSemaphore, task->gilContext, task->type);

	if(gilContext != NULL) {
		logError("GIL_CALLOUT failure context state owner=%d session=%d handoff=%d attach=%d taskContext=%p",
			gilContext->ownerState, gilContext->sessionState, gilContext->handoffState,
			gilContext->attachCount, gilContext->task);
		gil_dump_publish_trace();
		gilContext->ownerState = 5;
		gilContext->sessionState = GIL_CTX_STATE_BROKEN;
	}

	if(handbackSemaphore != NULL) {
		handbackSemaphore->signal(handbackSemaphore);
	}
}
