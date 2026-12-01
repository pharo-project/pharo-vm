#include "pThreadedFFI.h"
#include "worker.h"

#include <stdio.h>
#include <ffi.h>
#include <pthread.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

#include "pharovm/semaphores/pharoSemaphore.h"
#include "pharovm/semaphores/platformSemaphore.h"
#include "pharovm/threadSafeQueue/threadSafeQueue.h"

#ifdef __APPLE__
# include <dispatch/dispatch.h>
#endif

#ifdef _WIN32
# include <windows.h>
#endif

struct __Worker {
	Runner runner;

	int hasToQuit;
	int nestedRuns;

    pthread_t threadId;
    TSQueue *taskQueue;

    //I need to identify when the callbacks come from another thread different than the runner.
    pthread_t selfThread;

    struct __Worker *next;
};

WorkerTask *worker_next_call(Worker *worker);

void worker_enter_callback(Runner* runner, CallbackInvocation* invocation){

	Worker *worker = (Worker*)runner;

	/*
	 * As I have to detect if the callback is in the same thread or not, I will use the payload.
	 * If the callback is in the same thread that the runner I have to call the worker_run loop
	 * so I can have reentrant calls.
	 * If the callback is in another thread, the payload will have a platform semaphore.
	 * With this semaphore I can wait until the callback come back.
	 */

	if(invocation->payload == NULL){
		if(pthread_equal(((Worker*)worker)->selfThread, pthread_self())){
			worker_run(worker);
		}else{
			logError("Missing callback semaphore on foreign thread");
		}
		return;
	}

	Semaphore* s = (Semaphore*)invocation->payload;
	s->wait(s);
	s->free(s);

	return;
}

void worker_callback_return(Runner* worker, CallbackInvocation *invocation){
    WorkerTask *task = worker_task_new_callback(invocation);
    if (task == NULL) {
        logError("Failed to allocate callback return task");
        return;
    }
    worker_add_call((Worker*)worker, task);
}

void worker_callback_prepare(Runner* worker, CallbackInvocation *invocation){
	// If we are in the same thread that the runner, I will just put NULL, this is a mark to the process to handle callbacks from other threads.
	// If the thread is other, I will put a platform semaphore, so the callback invocator can wait on it, and the runner loop signals it.

  // threads should be compared using pthread_equal(), since binary comparison == is not portable
	if(pthread_equal(((Worker*)worker)->selfThread, pthread_self())){
		invocation->payload = NULL;
	}else{
		invocation->payload = platform_semaphore_new(0);
		if(invocation->payload == NULL){
			logError("Failed to allocate callback semaphore");
		}
	}
}


static void executeWorkerTask(Worker *worker, WorkerTask *task);


Worker *worker_newSpawning(int spawn) {
    Worker *worker = (Worker *)malloc(sizeof(Worker));
    if (worker == NULL) {
        return NULL;
    }

    Semaphore *queueSem = platform_semaphore_new(0);
    if (queueSem == NULL) {
        free(worker);
        return NULL;
    }

    worker->taskQueue = threadsafe_queue_new(queueSem);
    if (worker->taskQueue == NULL) {
        platform_semaphore_free(queueSem);
        free(worker);
        return NULL;
    }

    worker->hasToQuit = false;
    worker->nestedRuns = 0;
    worker->next = NULL;
    /* Notice, that we do not initilize threadId and selfThread, since `int` and `void*` are not of type pthread_t,
     * which leads to an error when compiling with clang
     * worker->threadId = 0;
     * worker->selfThread = NULL;
     */
    worker->runner.callbackEnterFunction = worker_enter_callback;
    worker->runner.callbackExitFunction = worker_callback_return;
    worker->runner.callbackPrepareInvocation = worker_callback_prepare;
    worker->runner.callbackStack = NULL;

    if(spawn){
    	if (pthread_create(&(worker->threadId), NULL, worker_run, (void *)worker) != 0) {
    		perror("pthread_create() error");
    		threadsafe_queue_free(worker->taskQueue);
    		platform_semaphore_free(queueSem);
    		free(worker);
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
    if (task == NULL) {
        logError("Failed to allocate worker release task");
        return;
    }
    worker_add_call((Worker*)worker, task);
}

void worker_dispatch_callout(Worker *worker, WorkerTask *task) {
    worker_add_call(worker, task);
}

void worker_add_call(Worker *worker, WorkerTask *task) {
    threadsafe_queue_put(worker->taskQueue, task);
}

WorkerTask *worker_next_call(Worker *worker) {
	if(worker->hasToQuit){
		if(threadsafe_queue_size(worker->taskQueue) == 0)
			return NULL;
	}

	return (WorkerTask *)threadsafe_queue_take(worker->taskQueue);
}

void *worker_run(void *aWorker) {
    WorkerTask *task = NULL;
    Worker* worker = (Worker*)aWorker;
    int myRun = worker->nestedRuns;

    worker->selfThread = pthread_self();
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

        		case CALLBACK_RETURN:
                    // stop consuming tasks and return
                	/*
                	 * If we have a semaphore we signal it, if not we return
                	 * This is to handle callbacks from different threads.
                	 * I have to return if the callback is in the same thread that the worker (when it is a result of a call in a callout)
                	 * If the callback is from another thread, just we need to signal the semaphore.
                	 */

                	if(task->callbackSemaphore){
                		Semaphore* callbackSemaphore = (Semaphore*)task->callbackSemaphore;
                		callbackSemaphore->signal(callbackSemaphore);
                	}else{
                       	return NULL;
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


    logInfo("Finishing Nested run: %d from %d\n", worker->nestedRuns, myRun);

    worker->nestedRuns --;

    if(worker->nestedRuns == 0){
    	threadsafe_queue_free(worker->taskQueue);
    	free(worker);
    }
    
	return NULL;
}

void executeWorkerTask(Worker *worker, WorkerTask *task) {
    
    ffi_call(
             task->cif,
             task->anExternalFunction,
             task->returnHolderAddress,
             task->parametersAddress);
    
    signalSemaphoreWithIndex(task->semaphoreIndex);
}
