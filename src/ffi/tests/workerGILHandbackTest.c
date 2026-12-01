/* Exercise the actual worker completion paths with a VM whose handback
 * bookkeeping is deliberately delayed until the worker waits for its ack. */
#include "../worker/worker.c"

#undef NDEBUG
#include <assert.h>

void logAssert(const char* fileName, const char* functionName, int line, char* msg) {
    fprintf(stderr, "VM ASSERT %s:%s:%d %s\n", fileName, functionName, line, msg);
    abort();
}

static VMGILContext *finishingContext;
static WorkerTask *finishingTask;
static int handoffWaits, handbackSignals, completionSignals, vmFinished;
static int nativeCalls, evalEntries;
static int detachFirstEvalEntry;

sqInt signalSemaphoreWithIndex(sqInt index) {
    assert(index == 8);
    completionSignals++;
    return 1;
}

void logMessage(int level, const char *file, const char *function, int line, ...) {
    (void)level; (void)file; (void)function; (void)line;
    assert(0 && "unexpected worker protocol failure");
}

static int waitForHandoffOrAcknowledgement(Semaphore *semaphore) {
    (void)semaphore;
    handoffWaits++;
    if(handoffWaits == 1) {
        assert(handbackSignals == 0);
        assert(finishingContext->ownerState == 2);
        return 0; /* The VM granted this task. */
    }

    if(finishingContext->sessionState == GIL_CTX_STATE_DETACHED) {
        /* A temporary eval detach needs a new grant, not a completion ack. */
        assert(detachFirstEvalEntry && handoffWaits == 2 && handbackSignals == 1);
        assert(finishingContext->ownerState == 1);
        return 0;
    }
    assert(handoffWaits == 2 + detachFirstEvalEntry);
    assert(handbackSignals == 1 + detachFirstEvalEntry);
    assert(finishingContext->sessionState == GIL_CTX_STATE_CLOSED);
    /* Model the VM clearing its published slots and releasing the context.
     * Neither completion path may dereference the task/context after this. */
    free(finishingContext);
    finishingContext = NULL;
    free(finishingTask);
    finishingTask = NULL;
    vmFinished = 1;
    return 0;
}

static int signalHandback(Semaphore *semaphore) {
    (void)semaphore;
    if(finishingContext->sessionState == GIL_CTX_STATE_DETACHED) {
        assert(detachFirstEvalEntry && handbackSignals == 0);
        assert(finishingContext->ownerState == 1);
    } else {
        assert(finishingContext->sessionState == GIL_CTX_STATE_CLOSED);
        assert(finishingContext->ownerState == 4);
        assert(handbackSignals == detachFirstEvalEntry);
    }
    handbackSignals++;
    /* The VM has not yet processed this notification. Returning to GTK here
     * would let a new callback borrow this already completed handoff. */
    assert(!vmFinished);
    return 0;
}

static void nativeCallout(void) {
    assert(currentThreadActiveGILContext == finishingContext);
    nativeCalls++;
}

sqInt ptEnterInterpreterFromGILWorkerContext(void *pointer) {
    VMGILContext *context = pointer;
    assert(currentThreadActiveGILContext == context);
    evalEntries++;
    context->sessionState = detachFirstEvalEntry && evalEntries == 1
        ? GIL_CTX_STATE_DETACHED : GIL_CTX_STATE_LEAVING;
    siglongjmp(context->trampoline, 1);
    return 0;
}

static void checkCompletion(int type, int detachEval) {
    Worker worker = {0};
    VMGILContext outer = {0};
    Semaphore handoff = { .wait = waitForHandoffOrAcknowledgement };
    Semaphore handback = { .signal = signalHandback };
    ffi_cif cif;

    handoffWaits = handbackSignals = completionSignals = vmFinished = 0;
    nativeCalls = evalEntries = 0;
    detachFirstEvalEntry = detachEval;
    finishingContext = calloc(1, sizeof(*finishingContext));
    finishingTask = calloc(1, sizeof(*finishingTask));
    assert(finishingContext && finishingTask);
    finishingContext->ownerState = 2;
    finishingContext->sessionState = GIL_CTX_STATE_PREPARED;
    finishingTask->type = type;
    finishingTask->queueHandle = &handoff;
    finishingTask->callbackSemaphore = &handback;
    finishingTask->gilContext = finishingContext;
    finishingTask->semaphoreIndex = 8;
    worker.activeGILContext = &outer;
    currentThreadActiveGILContext = &outer;

    if(type == GIL_CALLOUT) {
        assert(ffi_prep_cif(&cif, FFI_DEFAULT_ABI, 0, &ffi_type_void, NULL) == FFI_OK);
        finishingTask->cif = &cif;
        finishingTask->anExternalFunction = nativeCallout;
        executeGILWorkerTask(&worker, finishingTask);
    } else {
        executeGILEvalTask(&worker, finishingTask);
    }

    /* This is the boundary at which GTK may invoke the next direct callback. */
    assert(vmFinished && "worker returned to GTK before the VM acknowledged handback");
    assert(handoffWaits == 2 + detachEval && handbackSignals == 1 + detachEval);
    assert(currentThreadActiveGILContext == &outer);
    assert(worker.activeGILContext == &outer);
    assert(nativeCalls == (type == GIL_CALLOUT));
    assert(evalEntries == (type == GIL_EVAL ? 1 + detachEval : 0));
    assert(completionSignals == (type == GIL_CALLOUT));
    currentThreadActiveGILContext = NULL;
}

int main(void) {
    checkCompletion(GIL_CALLOUT, 0);
    checkCompletion(GIL_EVAL, 0);
    checkCompletion(GIL_EVAL, 1);
    puts("GIL handback: callout/eval acknowledge completion; eval detach/regrant preserved");
    return 0;
}
