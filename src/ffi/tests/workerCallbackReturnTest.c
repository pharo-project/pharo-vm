/* Include the implementation to exercise its thread-local GIL state without
 * adding a test-only setter to the VM API. Unused sections are discarded. */
#include "../worker/worker.c"
#include "../callbacks/callbacks.c"

/* VM headers redefine assert as a log-only check; test assertions must fail. */
#undef NDEBUG
#include <assert.h>

void logAssert(const char* fileName, const char* functionName, int line, char* msg) {
    fprintf(stderr, "VM ASSERT %s:%s:%d %s\n", fileName, functionName, line, msg);
    abort();
}

static int directReturns;
static int queuedReturns;
static void *returnedPayload;
static TSQueue *expectedQueue;
static int returnSignals[16];
static int logErrorCalls;
static sqInt fakeReaderOop;
static int fakeReaderIsDirect;

sqInt currentCallbackReaderProcessOop(void) {
    return fakeReaderOop;
}

sqInt gilCallbackReaderIsDirectProcess(sqInt readerOop) {
    (void)readerOop;
    return fakeReaderIsDirect;
}

sqInt signalSemaphoreWithIndex(sqInt index) {
    assert(index > 0 && index < 16);
    returnSignals[index]++;
    return 1;
}

sqInt ptExitInterpreterToDirectGILCallback(void *context) {
    directReturns++;
    returnedPayload = context;
    return 1;
}

void threadsafe_queue_put(TSQueue *queue, void *element) {
    WorkerTask *task = element;
    assert(queue == expectedQueue);
    assert(task->type == CALLBACK_RETURN);
    queuedReturns++;
    returnedPayload = task->callbackSemaphore;
    free(task);
}

void *threadsafe_queue_take(TSQueue *queue) {
    (void)queue;
    assert(0 && "unexpected queue take in standalone callback tests");
    return NULL;
}

void *threadsafe_queue_try_take(TSQueue *queue) {
    (void)queue;
    assert(0 && "unexpected queue poll in standalone callback tests");
    return NULL;
}

Semaphore *platform_semaphore_new(int initialValue) {
    (void)initialValue;
    assert(0 && "unexpected queued callback preparation");
    return NULL;
}

void error(char *message) {
    fprintf(stderr, "%s\n", message);
    abort();
}

void logMessage(int level, const char *file, const char *function, int line, ...) {
    (void)level;
    (void)file;
    (void)function;
    (void)line;
    logErrorCalls++;
}

static void checkReturn(int transportMode, int hasGILContext, int hasQueuedPayload) {
    Worker worker = {0};
    VMGILContext gilContext = {0};
    VMCallbackContext callbackContext = {0};
    Semaphore queuedPayload = {0};
    CallbackInvocation invocation = {0};

    expectedQueue = (TSQueue *)&worker;
    worker.taskQueue = expectedQueue;
    invocation.transportMode = transportMode;
    invocation.payload = transportMode == CALLBACK_TRANSPORT_DIRECT_SIGNAL
        ? (void *)&callbackContext
        : (hasQueuedPayload ? (void *)&queuedPayload : NULL);
    currentThreadActiveGILContext = hasGILContext ? &gilContext : NULL;
    directReturns = queuedReturns = 0;
    returnedPayload = NULL;

    worker_callback_return(&worker.runner, &invocation);

    assert(directReturns == (transportMode == CALLBACK_TRANSPORT_DIRECT_SIGNAL));
    assert(queuedReturns == (transportMode == CALLBACK_TRANSPORT_QUEUED));
    assert(returnedPayload == invocation.payload);
    currentThreadActiveGILContext = NULL;
}

static void checkReturnGate(void) {
    Runner runner = {0};
    Callback callback = { .runner = &runner };
    CallbackInvocation outer = { .callback = &callback };
    CallbackInvocation inner = { .callback = &callback };
    CallbackInvocation newest = { .callback = &callback };
    VMGILContext context = {0};
    VMCallbackContext outerContext = {0}, innerContext = {0};

    callback_push_invocation(&outer);
    callback_push_invocation(&inner);
    assert(!callback_try_return(&outer));
    assert(callback_prepare_return_wait(&outer, 1));
    assert(callback_try_return(&inner));
    assert(returnSignals[1] == 1); /* Signal can precede the image's wait. */
    assert(outer.returnSemaphoreIndex == 0);
    assert(callback_try_return(&outer));
    assert(runner.callbackStack == NULL);

    callback_push_invocation(&outer);
    callback_push_invocation(&inner);
    assert(!callback_try_return(&outer));
    assert(callback_try_return(&inner));
    assert(!callback_prepare_return_wait(&outer, 2)); /* Return won the race. */
    assert(returnSignals[2] == 0);
    assert(callback_try_return(&outer));

    callback_push_invocation(&outer);
    callback_push_invocation(&inner);
    callback_push_invocation(&newest);
    assert(callback_prepare_return_wait(&outer, 3));
    assert(callback_prepare_return_wait(&inner, 4));
    callback_cancel_return_wait(&inner, 4);
    assert(callback_try_return(&newest));
    assert(returnSignals[3] == 1 && returnSignals[4] == 0);
    assert(callback_try_return(&inner));
    assert(returnSignals[3] == 1); /* No duplicate pending notification. */
    assert(callback_try_return(&outer));

    outer.transportMode = CALLBACK_TRANSPORT_DIRECT_SIGNAL;
    outer.payload = &outerContext;
    callback_push_invocation(&outer);
    currentThreadActiveGILContext = NULL;
    assert(!callback_try_return(&outer));
    currentThreadActiveGILContext = &context;
    context.activeCallbackContext = &innerContext;
    assert(!callback_try_return(&outer)); /* Native top alone is insufficient. */
    context.activeCallbackContext = &outerContext;
    assert(callback_try_return(&outer));

    /* Queued completion is legal even while a different direct context owns
     * the interpreter; its payload must never be treated as a VM context. */
    context.activeCallbackContext = &innerContext;
    callback_push_invocation(&inner);
    assert(callback_try_return(&inner));
    currentThreadActiveGILContext = NULL;
    puts("callback return gate: ordering, wakeup races, cancellation, and transports passed");
}

typedef struct {
    CallbackInvocation *outer;
    CallbackInvocation *inner;
    pthread_barrier_t barrier;
    int shouldWait;
} ReturnRace;

static void *registerReturnWait(void *argument) {
    ReturnRace *race = argument;
    pthread_barrier_wait(&race->barrier);
    race->shouldWait = callback_prepare_return_wait(race->outer, 5);
    return NULL;
}

static void *finishNewerCallback(void *argument) {
    ReturnRace *race = argument;
    pthread_barrier_wait(&race->barrier);
    assert(callback_try_return(race->inner));
    return NULL;
}

static void checkConcurrentReturnWait(void) {
    for(int iteration = 0; iteration < 500; iteration++) {
        Runner runner = {0};
        Callback callback = { .runner = &runner };
        CallbackInvocation outer = { .callback = &callback };
        CallbackInvocation inner = { .callback = &callback };
        ReturnRace race = { .outer = &outer, .inner = &inner };
        pthread_t registering, returning;
        returnSignals[5] = 0;
        callback_push_invocation(&outer);
        callback_push_invocation(&inner);
        assert(pthread_barrier_init(&race.barrier, NULL, 2) == 0);
        assert(pthread_create(&registering, NULL, registerReturnWait, &race) == 0);
        assert(pthread_create(&returning, NULL, finishNewerCallback, &race) == 0);
        assert(pthread_join(registering, NULL) == 0);
        assert(pthread_join(returning, NULL) == 0);
        assert(returnSignals[5] == race.shouldWait);
        assert(callback_try_return(&outer));
        assert(pthread_barrier_destroy(&race.barrier) == 0);
    }
    puts("callback return gate: 500 concurrent registration/return races passed");
}

static void checkReaderDiagnostics(void) {
    Callback callback = {0};
    CallbackInvocation direct = { .callback = &callback, .transportMode = CALLBACK_TRANSPORT_DIRECT_SIGNAL };

    /* A non-direct reader must leave the direct stack for its owning reader. */
    logErrorCalls = 0;
    fakeReaderOop = 0x100;
    fakeReaderIsDirect = 0;
    directCallbackStack = &direct;
    assert(queue_next_pending_callback() == NULL);
    assert(directCallbackStack == &direct);
    assert(logErrorCalls == 0);

    /* The active direct callback process itself must not be reported. */
    logErrorCalls = 0;
    fakeReaderIsDirect = 1;
    directCallbackStack = &direct;
    assert(queue_next_pending_callback() == &direct);
    assert(directCallbackStack == NULL);
    assert(logErrorCalls == 0);

    /* With no interpreter state (readerOop 0) the check is skipped. */
    logErrorCalls = 0;
    fakeReaderOop = 0;
    fakeReaderIsDirect = 0;
    directCallbackStack = &direct;
    assert(queue_next_pending_callback() == &direct);
    assert(directCallbackStack == NULL);
    assert(logErrorCalls == 0);

    puts("callback reader gate: non-owner rejected, matching readers pass");
}

static void checkCallbackContextInitialization(void) {
    Worker worker = {0};
    VMGILContext context = {0};
    CallbackInvocation invocation = {0};
    unsigned char zero[sizeof(VMCallbackContext)] = {0};

    currentThreadActiveGILContext = &context;
    worker_callback_prepare(&worker.runner, &invocation);
    assert(invocation.transportMode == CALLBACK_TRANSPORT_DIRECT_SIGNAL);
    assert(invocation.payload != NULL);
    assert(memcmp(invocation.payload, zero, sizeof(zero)) == 0);
    free(invocation.payload);
    currentThreadActiveGILContext = NULL;
    puts("direct callback context: all fields initialized");
}

int main(void) {
    /* The first case reproduces queued work returning on a borrowed GTK thread. */
    checkReturn(CALLBACK_TRANSPORT_QUEUED, 1, 1);
    checkReturn(CALLBACK_TRANSPORT_QUEUED, 1, 0);
    checkReturn(CALLBACK_TRANSPORT_QUEUED, 0, 1);
    checkReturn(CALLBACK_TRANSPORT_QUEUED, 0, 0);
    checkReturn(CALLBACK_TRANSPORT_DIRECT_SIGNAL, 1, 0);
    checkReturn(CALLBACK_TRANSPORT_DIRECT_SIGNAL, 0, 0);
    puts("worker callback return routing: 6 cases passed");
    checkReaderDiagnostics();
    checkReturnGate();
    checkConcurrentReturnWait();
    checkCallbackContextInitialization();
    return 0;
}
