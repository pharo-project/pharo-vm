#include <pthread.h>

/* Called synchronously by a borrowed-interpreter Smalltalk process. */
int gil_test_invoke_callback(int (*callback)(void *)) {
    return 123 + callback(0);
}

static pthread_t foreignCallbackThread;
static int (*foreignCallback)(void *);
static int foreignResult;

static void *invokeForeignCallback(void *unused) {
    (void)unused;
    foreignResult = foreignCallback(0);
    return NULL;
}

/* Test calls are serialized by gil_test_join_foreign_callback. The new native
 * thread has no GIL TLS, so this invocation uses queued callback transport. */
int gil_test_start_foreign_callback(int (*callback)(void *)) {
    foreignCallback = callback;
    return pthread_create(&foreignCallbackThread, NULL, invokeForeignCallback, NULL);
}

int gil_test_join_foreign_callback(void) {
    int error = pthread_join(foreignCallbackThread, NULL);
    return error ? -error : 234 + foreignResult;
}
