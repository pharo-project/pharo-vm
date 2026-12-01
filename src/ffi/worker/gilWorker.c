#include "gilWorker.h"
#include "worker.h"
#include "pharovm/pharo.h"

#include <stdlib.h>
#include <stdint.h>

#define GIL_WORKER_MAGIC ((uint32_t)0x47494c57)

struct __GILWorker {
	uint32_t magic;
	Worker *worker;
	int callbackDetachPolicy;
};

static GILWorker *sharedGILWorker = NULL;
EXPORT(GILWorker *) mainThreadGILWorker = NULL;

static int gil_worker_is_wrapper(GILWorker *gilWorker) {
	return gilWorker != NULL && gilWorker->magic == GIL_WORKER_MAGIC;
}

static Worker *gil_worker_resolve_worker(GILWorker *gilWorker) {
	if (gil_worker_is_wrapper(gilWorker)) {
		return gilWorker->worker;
	}

	return worker_try_resolve_handle((void *)gilWorker);
}

GILWorker *gil_worker_new_spawning(int spawn) {
	GILWorker *gilWorker;

	gilWorker = (GILWorker *)malloc(sizeof(GILWorker));
	if (gilWorker == NULL) {
		return NULL;
	}

	gilWorker->magic = GIL_WORKER_MAGIC;
	gilWorker->callbackDetachPolicy = getVMGILCallbackDetachPolicy();
	gilWorker->worker = worker_newSpawning(spawn);
	if (gilWorker->worker == NULL) {
		free(gilWorker);
		return NULL;
	}

	return gilWorker;
}

GILWorker *gil_worker_new(void) {
	return gil_worker_new_spawning(true);
}

GILWorker *current_gil_worker(void) {
	if (sharedGILWorker == NULL) {
		sharedGILWorker = gil_worker_new();
	}

	return sharedGILWorker;
}

int initializeMainThreadGILWorker(void) {
	if (sharedGILWorker == NULL) {
		sharedGILWorker = gil_worker_new_spawning(false);
	}

	mainThreadGILWorker = sharedGILWorker;
	return sharedGILWorker != NULL;
}

int runMainThreadGILWorker(void) {
	if (!initializeMainThreadGILWorker()) {
		return 0;
	}

	worker_run(sharedGILWorker->worker);
	return 1;
}

void gil_worker_release(GILWorker *gilWorker) {
	Worker *worker;

	if (gilWorker == NULL) {
		return;
	}

	worker = gil_worker_resolve_worker(gilWorker);
	if (worker != NULL) {
		worker_release(worker);
	}

	if (gil_worker_is_wrapper(gilWorker) && gilWorker == sharedGILWorker) {
		sharedGILWorker = NULL;
	}
	if (gil_worker_is_wrapper(gilWorker) && gilWorker == mainThreadGILWorker) {
		mainThreadGILWorker = NULL;
	}
	if (gil_worker_is_wrapper(gilWorker)) {
		gilWorker->worker = NULL;
		gilWorker->magic = 0;
		free(gilWorker);
	}
}

void gil_worker_dispatch_callout(GILWorker *gilWorker, WorkerTask *task) {
	Worker *worker;

	worker = gil_worker_resolve_worker(gilWorker);
	if (worker == NULL) {
		return;
	}

	worker_dispatch_callout(worker, task);
}

void gil_worker_set_name(GILWorker *gilWorker, const char *name) {
	Worker *worker;

	if (gilWorker == NULL) {
		return;
	}

	worker = gil_worker_resolve_worker(gilWorker);
	if (worker == NULL) {
		return;
	}

	worker_set_name(worker, name);
}

Worker *gil_worker_inner(GILWorker *gilWorker) {
	return gil_worker_resolve_worker(gilWorker);
}

int gil_worker_is_gil_handle(void *worker) {
	return gil_worker_is_wrapper((GILWorker *)worker);
}

int gil_worker_callback_detach_policy(GILWorker *gilWorker) {
	if (!gil_worker_is_wrapper(gilWorker)) {
		return getVMGILCallbackDetachPolicy();
	}

	return gilWorker->callbackDetachPolicy;
}

int gil_worker_set_callback_detach_policy(GILWorker *gilWorker, int policy) {
	if (!gil_worker_is_wrapper(gilWorker)) {
		return 0;
	}

	if (policy != GIL_CALLBACK_DETACH_IMMEDIATE && policy != GIL_CALLBACK_DETACH_HYBRID) {
		return 0;
	}

	gilWorker->callbackDetachPolicy = policy;
	return 1;
}
