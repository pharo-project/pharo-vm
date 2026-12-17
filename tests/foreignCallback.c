/* Link this test with sameThread.c and platformSemaphore.c, without an image.
   Model the legal case where the VM finishes a queued callback before
   the foreign caller starts waiting. Never enter a real interpreter. */
#include "pThreadedFFI.h"
#include <pthread.h>
#include <unistd.h>

void primitiveGetSameThreadRunnerAddress(void);
static Runner *runner;
static CallbackInvocation invocation;
static Semaphore *prepared, *resumeCaller;
static int entered, exited;

/* Capture the runner returned by the primitive, stubbing the image stack. */
sqInt classExternalAddress(void) { return 1; }
sqInt instantiateClassindexableSize(sqInt cls, sqInt size) { return 2; }
sqInt failed(void) { return 0; }
void writeAddress(sqInt address, void *value) { runner = value; }
sqInt methodArgumentCount(void) { return 0; }
sqInt pop(sqInt count) { return 0; }
void push(sqInt object) {}
void logMessage(int level, const char *file, const char *function, int line, ...) {}
sqInt ptEnterInterpreterFromCallback(void *ctx) { ++entered; return 0; }
sqInt ptExitInterpreterToCallback(void *ctx) { ++exited; return 0; }

static void *invoke(void *ignored) {
    runner->callbackPrepareInvocation(runner, &invocation);
    prepared->signal(prepared);
    resumeCaller->wait(resumeCaller);
    runner->callbackEnterFunction(runner, &invocation);
    return NULL;
}

int main(void) {
    pthread_t caller;
    alarm(10); /* Fail a lost wakeup rather than hanging the test process. */
    primitiveGetSameThreadRunnerAddress();
    prepared = platform_semaphore_new(0);
    resumeCaller = platform_semaphore_new(0);
    if (!runner || !prepared || !resumeCaller || pthread_create(&caller, NULL, invoke, NULL))
        return 2;
    prepared->wait(prepared);
    runner->callbackExitFunction(runner, &invocation);
    resumeCaller->signal(resumeCaller);
    if (pthread_join(caller, NULL)) return 2;
    alarm(0);
    prepared->free(prepared);
    resumeCaller->free(resumeCaller);
    if (entered || exited) {
        fprintf(stderr, "FAIL: foreign callback used interpreter hooks (enter %d, exit %d)\n", entered, exited);
        return 1;
    }
    puts("PASS: early callback return delivered without interpreter entry");
    return 0;
}
