/* Verify that threadsafe_queue_peek inspects the FIFO head without unlinking it
 * and without consuming the queue's blocking semaphore token.
 */
#include "pharovm/threadSafeQueue/threadSafeQueue.h"
#include "pharovm/semaphores/platformSemaphore.h"

#undef NDEBUG
#include <assert.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

void logAssert(const char* fileName, const char* functionName, int line, char* msg) {
    fprintf(stderr, "VM ASSERT %s:%s:%d %s\n", fileName, functionName, line, msg);
    abort();
}

typedef struct {
    TSQueue *queue;
    void *taken;
    volatile int returned;
} TakeProbe;

static void *takeInThread(void *arg) {
    TakeProbe *probe = (TakeProbe *)arg;
    probe->taken = threadsafe_queue_take(probe->queue);
    probe->returned = 1;
    return NULL;
}

int main(void) {
    TSQueue *queue;
    TakeProbe probe = {0};
    pthread_t thread;

    queue = threadsafe_queue_new(platform_semaphore_new(0));
    assert(queue != NULL);

    threadsafe_queue_put(queue, (void *)(intptr_t)1);
    threadsafe_queue_put(queue, (void *)(intptr_t)2);

    assert(threadsafe_queue_size(queue) == 2);
    assert(threadsafe_queue_peek(queue) == (void *)(intptr_t)1);
    assert(threadsafe_queue_size(queue) == 2);
    assert(threadsafe_queue_take(queue) == (void *)(intptr_t)1);
    assert(threadsafe_queue_peek(queue) == (void *)(intptr_t)2);
    assert(threadsafe_queue_take(queue) == (void *)(intptr_t)2);
    assert(threadsafe_queue_peek(queue) == NULL);
    assert(threadsafe_queue_size(queue) == 0);

    /*
     * A peek followed by a conditional take must leave the blocking token
     * accounting intact: a waiter must still sleep until a new put.
     */
    probe.queue = queue;
    assert(pthread_create(&thread, NULL, takeInThread, &probe) == 0);
    usleep(50000);
    assert(probe.returned == 0);
    threadsafe_queue_put(queue, (void *)(intptr_t)42);
    assert(pthread_join(thread, NULL) == 0);
    assert(probe.returned == 1);
    assert(probe.taken == (void *)(intptr_t)42);

    threadsafe_queue_free(queue);
    puts("threadSafeQueue: peek preserves FIFO order and blocking semaphore accounting");
    return 0;
}
