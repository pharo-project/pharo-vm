#ifndef __WORKER__
#define __WORKER__

#include "pharovm/threadSafeQueue/threadSafeQueue.h"
#include "pThreadedFFI.h"
#include "workerTask.h"

typedef struct __Worker Worker;

/*
 * Worker
 */
Worker *worker_newSpawning(int spawn);
Worker *worker_new();
void *worker_run(void *worker);
void worker_release(Worker *worker);
void worker_dispatch_callout(Worker *worker, WorkerTask *task);
void worker_add_call(Worker *worker, WorkerTask *task);
void worker_set_name(Worker *worker, const char *name);
void worker_execute_active_gil_callout(void *gilContext, ffi_cif *cif, void *externalFunction, void *returnHolder, void *callParameters);
void *worker_current_thread_active_gil_context(void);
void worker_log_rejected_gil_callout(void *threadContext, void *activeContext, void *pendingContext);
Worker *worker_try_resolve_handle(void *handle);
void worker_finalize_direct_gil_callback(CallbackInvocation *invocation);
int worker_can_return_direct_gil_callback(CallbackInvocation *invocation);
sqInt worker_activate_pending_gil_detach(void);
sqInt worker_force_pending_gil_detach(void);
sqInt worker_force_pending_gil_detach_if_handoff_waiting(void);
sqInt worker_run_pending_gil_tasks(void);
sqInt worker_run_pending_gil_callout_tasks_on_current_thread(void);
sqInt worker_activate_pending_gil_detach_callback(void *data);

/*
 * Detached direct-callback reattach mailbox.
 * The VM is the only writer of the pending-handoff pair. A callback deposits a
 * request here and waits; the VM takes it, publishes and grants it, and the
 * callback clears it before entering the interpreter.
 */
int worker_register_gil_reattach_request(void *context);
int worker_has_gil_reattach_request(void);
void *worker_take_gil_reattach_request(void);
void worker_grant_gil_reattach_request(void *context);
void worker_clear_gil_reattach_request(void *context);
void worker_notify_gil_reattach_progress_for_gil_worker(void *worker);
int worker_wait_gil_reattach_progress(void *context);
int worker_gil_reattach_request_is_granted(void *context);
int worker_wait_for_gil_reattach_grant(void *context);
void gil_trace_publish(void *context, void *task, sqInt ownerState, sqInt sessionState, sqInt handoffState, sqInt attachCount);

#endif
