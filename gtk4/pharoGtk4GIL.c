#include "pharovm/pharo.h"
#include "worker.h"
#include "memoryFence.h"

typedef int (*PharoGtk4GPollFunction)(void *ufds, unsigned int nfds, int timeout);

#define PHARO_GTK4_GIL_POLL_SLICE_MS 10

static void *pharo_gtk4_real_g_poll = NULL;

EXPORT(void) pharo_gtk4_set_g_poll_function(void *gPollFunction) {
	pharo_gtk4_real_g_poll = gPollFunction;
	sqLowLevelMFence();
}

EXPORT(void *) pharo_gtk4_get_g_poll_function(void) {
	sqLowLevelMFence();
	return pharo_gtk4_real_g_poll;
}

EXPORT(int) pharo_gtk4_detaching_g_main_context_poll(void *ufds, unsigned int nfds, int timeout) {
	PharoGtk4GPollFunction gPoll;
	int pollTimeout;
	int result;

	worker_run_pending_gil_tasks();
	if(timeout != 0) {
		worker_force_pending_gil_detach();
	} else {
		worker_force_pending_gil_detach_if_handoff_waiting();
	}

	sqLowLevelMFence();
	gPoll = (PharoGtk4GPollFunction)pharo_gtk4_real_g_poll;
	if(gPoll != NULL) {
		pollTimeout = timeout;
		if(pollTimeout < 0 || pollTimeout > PHARO_GTK4_GIL_POLL_SLICE_MS) {
			pollTimeout = PHARO_GTK4_GIL_POLL_SLICE_MS;
		}
		result = gPoll(ufds, nfds, pollTimeout);
		worker_run_pending_gil_tasks();
		return result;
	}

	(void)ufds;
	(void)nfds;
	(void)timeout;
	return -1;
}

EXPORT(int) worker_detaching_g_main_context_poll(void *ufds, unsigned int nfds, int timeout) {
	return pharo_gtk4_detaching_g_main_context_poll(ufds, nfds, timeout);
}
