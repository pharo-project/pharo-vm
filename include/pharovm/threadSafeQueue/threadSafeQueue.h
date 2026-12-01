#ifndef __TSQUEUE__
#define __TSQUEUE__

#include "pharovm/semaphores/pSemaphore.h"

typedef struct __TSQueue TSQueue;

TSQueue *threadsafe_queue_new(Semaphore *semaphore);
int threadsafe_queue_size(TSQueue *queue);
void threadsafe_queue_put(TSQueue *queue, void *element);
void *threadsafe_queue_take(TSQueue *queue);
void *threadsafe_queue_try_take(TSQueue *queue);
/**
 *  Return the element at the head of the queue without removing it.
 *
 *  This is an inspection helper intended for a queue with a single consumer
 *  running on its own thread (the GIL worker self-thread). The looked-at
 *  element must stay owned by the queue until the immediate conditional take.
 *  Returns NULL when the queue is empty.
 **/
void *threadsafe_queue_peek(TSQueue *queue);
void threadsafe_queue_free(TSQueue *queue);

#endif
