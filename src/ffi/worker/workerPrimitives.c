#include "worker.h"
#include "gilWorker.h"
#include "pharovm/pharo.h"
#include "pharovm/macros.h"

/* primitiveCreateWorker
 *   creates a new worker and set the address in the external address that exists in the worker instance.
 *
 *   receiver: worker instance <TFWorker>
 *
 */
PrimitiveWithDepth(primitiveCreateWorker, 2) {
    Worker *worker;
    sqInt receiver;

    receiver = getReceiver();
    checkFailed();

    worker = worker_new();

    if(worker == NULL){
    	failed();
    	return;
    }

    setHandler(receiver, worker);
    checkFailed();

    primitiveEnd();
}

PrimitiveWithDepth(primitiveCreateGILWorker, 2) {
    GILWorker *worker;
    sqInt receiver;

    receiver = getReceiver();
    checkFailed();

    worker = gil_worker_new();

    if(worker == NULL){
    	failed();
    	return;
    }

    setHandler(receiver, worker);
    checkFailed();

    primitiveEnd();
}

PrimitiveWithDepth(primitiveSetWorkerName, 2) {
    sqInt receiver;
    sqInt nameOop;
    sqInt nameSize;
    char *nameBytes;
    char *nameBuffer;
    Worker *worker;

    nameOop = stackObjectValue(0);
    checkFailed();

    if(!isKindOfClass(nameOop, classString())){
        primitiveFail();
        return;
    }

    nameSize = slotSizeOf(nameOop);
    nameBytes = (char *)firstIndexableField(nameOop);
    nameBuffer = (char *)calloc(nameSize + 1, sizeof(char));
    if(nameBuffer == NULL) {
        primitiveFail();
        return;
    }

    memcpy(nameBuffer, nameBytes, nameSize);
    nameBuffer[nameSize] = '\0';

    receiver = getReceiver();
    checkFailed();

    worker = worker_try_resolve_handle((void *)getHandler(receiver));
    checkFailed();

    /*
     * Not every runner handle is a Worker: the same-thread runner exposes a
     * plain Runner struct. Naming it used to write past that object, so fail
     * the primitive instead of casting blindly.
     */
    if(worker == NULL) {
        free(nameBuffer);
        primitiveFail();
        return;
    }

    worker_set_name(worker, nameBuffer);
    free(nameBuffer);

    primitiveEnd();
}

PrimitiveWithDepth(primitiveSetGILWorkerName, 2) {
    sqInt receiver;
    sqInt nameOop;
    sqInt nameSize;
    char *nameBytes;
    char *nameBuffer;
    GILWorker *worker;

    nameOop = stackObjectValue(0);
    checkFailed();

    if(!isKindOfClass(nameOop, classString())){
        primitiveFail();
        return;
    }

    nameSize = slotSizeOf(nameOop);
    nameBytes = (char *)firstIndexableField(nameOop);
    nameBuffer = (char *)calloc(nameSize + 1, sizeof(char));
    if(nameBuffer == NULL) {
        primitiveFail();
        return;
    }

    memcpy(nameBuffer, nameBytes, nameSize);
    nameBuffer[nameSize] = '\0';

    receiver = getReceiver();
    checkFailed();

    worker = (GILWorker *)getHandler(receiver);
    checkFailed();

    gil_worker_set_name(worker, nameBuffer);
    free(nameBuffer);

    primitiveEnd();
}

PrimitiveWithDepth(primitiveGetGILWorkerInnerAddress, 1) {
    sqInt receiver;
    GILWorker *worker;
    Worker *innerWorker;
    sqInt externalAddress;

    receiver = getReceiver();
    checkFailed();

    worker = (GILWorker *)getHandler(receiver);
    checkFailed();

    innerWorker = gil_worker_inner(worker);
    if(innerWorker == NULL) {
        primitiveFail();
        return;
    }

    externalAddress = instantiateClassindexableSize(classExternalAddress(), sizeof(void*));
    checkFailed();

    writeAddress(externalAddress, innerWorker);
    checkFailed();

    primitiveEndReturn(externalAddress);
}

PrimitiveWithDepth(primitiveIsGILWorker, 1) {
    sqInt receiver;
    void *worker;

    receiver = getReceiver();
    checkFailed();

    worker = getHandler(receiver);
    checkFailed();

    primitiveEndReturn(gil_worker_is_gil_handle(worker) ? trueObject() : falseObject());
}

PrimitiveWithDepth(primitiveGetGILWorkerCallbackDetachPolicy, 1) {
    sqInt receiver;
    GILWorker *worker;

    receiver = getReceiver();
    checkFailed();

    worker = (GILWorker *)getHandler(receiver);
    checkFailed();

    primitiveEndReturn(integerObjectOf(gil_worker_callback_detach_policy(worker)));
}

PrimitiveWithDepth(primitiveSetGILWorkerCallbackDetachPolicy, 2) {
    sqInt receiver;
    sqInt policy;
    GILWorker *worker;

    policy = stackIntegerValue(0);
    checkFailed();

    receiver = getReceiver();
    checkFailed();

    worker = (GILWorker *)getHandler(receiver);
    checkFailed();

    if(!gil_worker_set_callback_detach_policy(worker, policy)) {
        primitiveFail();
        return;
    }

    primitiveEnd();
}

PrimitiveWithDepth(primitiveGetActivatePendingGILWorkerDetachInnerAddress, 1) {
    sqInt externalAddress;

    getReceiver();
    checkFailed();

    externalAddress = instantiateClassindexableSize(classExternalAddress(), sizeof(void*));
    checkFailed();

    writeAddress(externalAddress, worker_activate_pending_gil_detach_callback);
    checkFailed();

    primitiveEndReturn(externalAddress);
}

/* primitiveCreateWorker
 *   release the worker and store NULL in the external address that exists in the worker instance.
 *
 *   receiver: worker instance <TFWorker>
 *
 */
PrimitiveWithDepth(primitiveReleaseWorker, 2) {
    Worker *worker;
    sqInt receiver;

    receiver = getReceiver();
    checkFailed();

    worker = getHandler(receiver);
    checkFailed();

    worker_release(worker);

    setHandler(receiver, NULL);
    checkFailed();

    primitiveEnd();
}

PrimitiveWithDepth(primitiveReleaseGILWorker, 2) {
    GILWorker *worker;
    sqInt receiver;

    receiver = getReceiver();
    checkFailed();

    worker = (GILWorker *)getHandler(receiver);
    checkFailed();

    gil_worker_release(worker);

    setHandler(receiver, NULL);
    checkFailed();

    primitiveEnd();
}




/* primitivePerformWorkerCall
 *
 *  receiver: A worker <TFWorker>
 *
 *  arguments:
 *  3 - externalFunction        <ExternalAddress>
 *  2 - arguments               <ExternalAddress>
 *  1 - returnHolder            <ExternalAddress>
 *  0 - semaphoreIndex          <Integer>
 */
// This is just because arguments are placed in order in stack, then they are inverse. And is confusing ;)
#define PARAM_EXTERNAL_FUNCTION     3
#define PARAM_ARGUMENTS             2
#define PARAM_RETURN_HOLDER         1
#define PARAM_SEMAPHORE_INDEX       0
PrimitiveWithDepth(primitivePerformWorkerCall, 2) {
    void *cif;
    void *externalFunction;
    void *callParameters;
    void *returnHolder;
    sqInt semaphoreIndex;
    WorkerTask *task;
    void *workerHandle;
    sqInt receiver;

    semaphoreIndex = stackIntegerValue(PARAM_SEMAPHORE_INDEX);
    checkFailed();

    returnHolder = readAddress(stackValue(PARAM_RETURN_HOLDER));
    checkFailed();

    callParameters = readAddress(stackValue(PARAM_ARGUMENTS));
    checkFailed();

    externalFunction = getHandler(stackValue(PARAM_EXTERNAL_FUNCTION));
    checkFailed();

    //Getting the function CIF of LibFFI
    cif = getHandler(fetchPointerofObject(1, stackValue(PARAM_EXTERNAL_FUNCTION)));
    checkFailed();

    receiver = getReceiver();
    checkFailed();

    workerHandle = getHandler(receiver);
    checkFailed();

    task = worker_task_new(externalFunction, cif, callParameters, callParameters, returnHolder, semaphoreIndex);
    checkFailed();

    if(gil_worker_is_gil_handle(workerHandle)) {
        gil_worker_dispatch_callout((GILWorker *)workerHandle, task);
    } else {
        worker_dispatch_callout((Worker *)workerHandle, task);
    }
    checkFailed();

    primitiveEnd();
}

PrimitiveWithDepth(primitiveHasMainThreadGILWorker, 1) {
    sqInt result;

    result = hasVMMainThreadGILWorker() ? trueObject() : falseObject();
    primitiveEndReturn(result);
}
