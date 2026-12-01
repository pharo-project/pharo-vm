#include "workerTask.h"
#include "callbacks.h"

#include <stdio.h>
#include <ffi.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

/* newWorkerTask
 *  creates a new WorkerTask.
 *  IMPORTANT: is responsibility of the caller to free the created task
 */
WorkerTask *worker_task_new(void *externalFunction, ffi_cif *cif, void *callParameters, void *ownedParameterHolders, void *returnHolder, int semaphoreIndex) {
    WorkerTask *task = malloc(sizeof(WorkerTask));
    
    task->type = CALLOUT;
    task->anExternalFunction = externalFunction;
    task->cif = (ffi_cif*) cif;
    task->callParametersAddress = callParameters;
    task->ownedParameterHoldersAddress = ownedParameterHolders;
    task->returnHolderAddress = returnHolder;
    task->semaphoreIndex = semaphoreIndex;
    task->queueHandle = NULL;
    task->callbackSemaphore = NULL;
    task->gilContext = NULL;
    task->gilWorker = NULL;
    
    return task;
}

WorkerTask *worker_task_new_gil_callout(void *externalFunction, ffi_cif *cif, void *callParameters, void *ownedParameterHolders, void *returnHolder, int semaphoreIndex) {
    WorkerTask *task = worker_task_new(externalFunction, cif, callParameters, ownedParameterHolders, returnHolder, semaphoreIndex);

    task->type = GIL_CALLOUT;

    return task;
}

WorkerTask *worker_task_new_gil_eval(void) {
    WorkerTask *task = worker_task_new(NULL, NULL, NULL, NULL, NULL, 0);

    task->type = GIL_EVAL;

    return task;
}

WorkerTask *worker_task_new_detachable_gil_callout(void *externalFunction, ffi_cif *cif, void *callParameters, void *ownedParameterHolders, void *returnHolder, int semaphoreIndex) {
    WorkerTask *task = worker_task_new(externalFunction, cif, callParameters, ownedParameterHolders, returnHolder, semaphoreIndex);

    task->type = GIL_DETACHABLE_CALLOUT;

    return task;
}

WorkerTask *worker_task_new_callback(CallbackInvocation* invocation) {
    WorkerTask *task = malloc(sizeof(WorkerTask));
    memset(task, 0, sizeof(WorkerTask));
    task->callbackSemaphore = invocation->payload;
    
    task->type = CALLBACK_RETURN;
    return task;
}

WorkerTask *worker_task_new_release() {
    WorkerTask *task = malloc(sizeof(WorkerTask));
    memset(task, 0, sizeof(WorkerTask));
    task->callbackSemaphore = NULL;

    task->type = WORKER_RELEASE;
    return task;
}

void worker_task_release(WorkerTask *task) {
    free(task);
}
