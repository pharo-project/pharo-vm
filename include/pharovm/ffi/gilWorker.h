#ifndef __GIL_WORKER__
#define __GIL_WORKER__

typedef struct __GILWorker GILWorker;
typedef struct __Worker Worker;
typedef struct __WorkerTask WorkerTask;

#define GIL_CALLBACK_DETACH_IMMEDIATE 0
#define GIL_CALLBACK_DETACH_HYBRID 1

extern GILWorker *mainThreadGILWorker;

GILWorker *gil_worker_new(void);
GILWorker *current_gil_worker(void);
GILWorker *gil_worker_new_spawning(int spawn);
int initializeMainThreadGILWorker(void);
void gil_worker_release(GILWorker *worker);
void gil_worker_dispatch_callout(GILWorker *worker, WorkerTask *task);
void gil_worker_set_name(GILWorker *worker, const char *name);
Worker *gil_worker_inner(GILWorker *worker);
int gil_worker_is_gil_handle(void *worker);
int gil_worker_callback_detach_policy(GILWorker *worker);
int gil_worker_set_callback_detach_policy(GILWorker *worker, int policy);
int runMainThreadGILWorker(void);

#endif
