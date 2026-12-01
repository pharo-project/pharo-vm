/* Exercise the detached-callback reattach mailbox and the callout-only pump
 * against the real worker runtime. The VM transitions are stubbed, but the
 * mailbox, queue-head policy and worker context restoration are the real code.
 */
#include "../worker/worker.c"

#undef NDEBUG
#include <assert.h>

void logAssert(const char* fileName, const char* functionName, int line, char* msg) {
    fprintf(stderr, "VM ASSERT %s:%s:%d %s\n", fileName, functionName, line, msg);
    abort();
}

#define MAX_QUEUED_TASKS 8

static WorkerTask *queuedTasks[MAX_QUEUED_TASKS];
static int queuedTaskCount;
static int takeCalls;
static int nativeCalls;
static int completionSignals;
static int handoffWaits;
static int handbackSignals;
static int logErrors;

sqInt signalSemaphoreWithIndex(sqInt index) {
    (void)index;
    completionSignals++;
    return 1;
}

/* The real resolver lives in gilWorker.c and validates the wrapper magic. The
 * test passes Worker pointers directly, so resolve them identically. */
Worker *gil_worker_inner(GILWorker *gilWorker) {
    return (Worker *)gilWorker;
}

void logMessage(int level, const char *file, const char *function, int line, ...) {
    (void)level; (void)file; (void)function; (void)line;
    logErrors++;
}

/* The pump only needs the head type and a way to consume it. The real queue's
 * FIFO and semaphore-token behavior is covered by threadSafeQueuePeekTest.c. */
void *threadsafe_queue_peek(TSQueue *queue) {
    (void)queue;
    return queuedTaskCount > 0 ? queuedTasks[0] : NULL;
}

void *threadsafe_queue_take(TSQueue *queue) {
    WorkerTask *task;
    int i;

    (void)queue;
    if(queuedTaskCount == 0) {
        return NULL;
    }
    takeCalls++;
    task = queuedTasks[0];
    for(i = 1; i < queuedTaskCount; i++) {
        queuedTasks[i - 1] = queuedTasks[i];
    }
    queuedTaskCount--;
    return task;
}

int threadsafe_queue_size(TSQueue *queue) {
    (void)queue;
    return queuedTaskCount;
}

static int waitHandoff(Semaphore *semaphore) {
    (void)semaphore;
    handoffWaits++;
    return 0;
}

static int signalHandback(Semaphore *semaphore) {
    (void)semaphore;
    handbackSignals++;
    return 0;
}

static void nativeCallout(void) {
    nativeCalls++;
}

static void resetQueue(void) {
    queuedTaskCount = 0;
    takeCalls = 0;
}

static void enqueueTask(WorkerTask *task) {
    assert(queuedTaskCount < MAX_QUEUED_TASKS);
    queuedTasks[queuedTaskCount++] = task;
}

static void checkPumpProcessesCallout(void) {
    Worker worker = {0};
    WorkerTask task = {0};
    VMGILContext context = {0};
    VMGILContext outer = {0};
    Semaphore handoff = { .wait = waitHandoff };
    Semaphore handback = { .signal = signalHandback };
    ffi_cif cif;
    sqInt processed;

    resetQueue();
    nativeCalls = completionSignals = handoffWaits = handbackSignals = 0;

    worker.magic = WORKER_MAGIC;
    worker.hasSelfThread = 1;
    worker.selfThread = pthread_self();

    task.type = GIL_CALLOUT;
    task.queueHandle = &handoff;
    task.callbackSemaphore = &handback;
    task.gilContext = &context;
    task.gilWorker = &worker;
    task.semaphoreIndex = 8;
    assert(ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 0, &ffi_type_void, NULL) == FFI_OK);
    task.cif = &cif;
    task.anExternalFunction = nativeCallout;

    context.task = &task;
    context.ownerState = 2;
    context.sessionState = GIL_CTX_STATE_PREPARED;
    worker.activeGILContext = &outer;
    currentThreadActiveGILContext = &context;

    enqueueTask(&task);
    processed = worker_run_pending_gil_callout_tasks_on_current_thread();

    assert(processed == 1);
    assert(nativeCalls == 1);
    assert(completionSignals == 1);
    /* First wait acquires the handoff grant; second waits for the VM ack. */
    assert(handoffWaits == 2);
    assert(handbackSignals == 1);
    assert(queuedTaskCount == 0);
    assert(currentThreadActiveGILContext == &context);
    assert(worker.activeGILContext == &outer);
    assert(context.ownerState == 4);
    assert(context.sessionState == GIL_CTX_STATE_CLOSED);

    currentThreadActiveGILContext = NULL;
}

static void checkPumpLeavesNonCalloutHead(void) {
    Worker worker = {0};
    WorkerTask evalTask = {0};
    VMGILContext context = {0};
    VMGILContext outer = {0};
    sqInt processed;

    resetQueue();
    logErrors = 0;

    worker.magic = WORKER_MAGIC;
    worker.hasSelfThread = 1;
    worker.selfThread = pthread_self();

    evalTask.type = GIL_EVAL;
    context.task = &evalTask;
    evalTask.gilWorker = &worker;
    worker.activeGILContext = &outer;
    currentThreadActiveGILContext = &context;

    enqueueTask(&evalTask);
    processed = worker_run_pending_gil_callout_tasks_on_current_thread();

    assert(processed == 0);
    assert(takeCalls == 0);
    assert(queuedTaskCount == 1);
    assert(queuedTasks[0] == &evalTask);
    assert(logErrors == 1);

    currentThreadActiveGILContext = NULL;
}

static void checkPumpReturnsZeroWithoutSelfThread(void) {
    Worker worker = {0};
    WorkerTask task = {0};
    VMGILContext context = {0};
    sqInt processed;

    resetQueue();
    worker.magic = WORKER_MAGIC;
    worker.hasSelfThread = 0;
    task.type = GIL_CALLOUT;
    task.gilWorker = &worker;
    context.task = &task;
    currentThreadActiveGILContext = &context;
    enqueueTask(&task);

    processed = worker_run_pending_gil_callout_tasks_on_current_thread();
    assert(processed == 0);
    assert(takeCalls == 0);
    assert(queuedTaskCount == 1);

    currentThreadActiveGILContext = NULL;
}

static void checkLateVMClearDoesNotDiscardNextRequest(void) {
    Worker worker = {0};
    WorkerTask task = {0};
    VMGILContext context = {0};

    worker.magic = WORKER_MAGIC;
    worker.hasSelfThread = 1;
    worker.selfThread = pthread_self();
    task.gilWorker = &worker;
    context.task = &task;

    /* First callback: register, VM takes and grants, callback clears. */
    assert(worker_register_gil_reattach_request(&context));
    assert(worker_take_gil_reattach_request() == &context);
    worker_grant_gil_reattach_request(&context);
    worker_clear_gil_reattach_request(&context);
    assert(!worker_has_gil_reattach_request());

    /*
     * The next callback registers before the VM's late clear for the previous
     * request returns. The late clear must not discard this PENDING request.
     */
    assert(worker_register_gil_reattach_request(&context));
    worker_clear_gil_reattach_request(&context);
    assert(worker_has_gil_reattach_request());
    assert(worker_take_gil_reattach_request() == &context);
    worker_grant_gil_reattach_request(&context);
    assert(worker_wait_for_gil_reattach_grant(&context) == 1);
    worker_clear_gil_reattach_request(&context);
    assert(!worker_has_gil_reattach_request());
}

static void checkMailboxRegistrationGrantAndWait(void) {
    Worker worker = {0};
    WorkerTask task = {0};
    VMGILContext context = {0};

    worker.magic = WORKER_MAGIC;
    worker.hasSelfThread = 1;
    worker.selfThread = pthread_self();
    task.gilWorker = &worker;
    context.task = &task;
    context.ownerState = 1;

    assert(!worker_has_gil_reattach_request());
    assert(worker_register_gil_reattach_request(&context));
    assert(worker_has_gil_reattach_request());
    assert(worker_take_gil_reattach_request() == &context);
    assert(!worker_gil_reattach_request_is_granted(&context));

    worker_grant_gil_reattach_request(&context);
    assert(worker_gil_reattach_request_is_granted(&context));
    assert(worker_wait_for_gil_reattach_grant(&context) == 1);

    worker_clear_gil_reattach_request(&context);
    assert(!worker_has_gil_reattach_request());
    assert(!worker_gil_reattach_request_is_granted(&context));
}

int main(void) {
    checkPumpProcessesCallout();
    checkPumpLeavesNonCalloutHead();
    checkPumpReturnsZeroWithoutSelfThread();
    checkLateVMClearDoesNotDiscardNextRequest();
    checkMailboxRegistrationGrantAndWait();
    puts("GIL reattach: pump runs same-thread callouts; non-callout head preserved; mailbox grants isolated");
    return 0;
}
