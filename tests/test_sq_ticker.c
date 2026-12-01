#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>

#include "sq.h"
#include "test_common.h"

extern void addSynchronousTickee(void (*tickee)(void), unsigned periodms, unsigned roundms);
extern void ioSynchronousCheckForEvents(void);
extern void addHighPriorityTickee(void (*tickee)(void), unsigned periodms);
extern void checkHighPriorityTickees(usqLong utcMicrosecondClock);

static unsigned long long fakeNowUsecs = 1000000ULL;
static jmp_buf errorJmp;
static int errorTriggered = 0;

unsigned volatile long long ioUTCMicroseconds(void)
{
    return fakeNowUsecs;
}

void error(char *msg)
{
    (void)msg;
    errorTriggered = 1;
    longjmp(errorJmp, 1);
}

EXPORT(void) logAssert(const char *fileName, const char *functionName, int line, char *msg)
{
    fprintf(stderr, "logAssert failed at %s:%d (%s): %s\n", fileName, line, functionName, msg);
    exit(1);
}

static int syncCountA = 0;
static int syncCountB = 0;
static int asyncCountA = 0;
static int asyncCountB = 0;
static int reentrantCount = 0;

static void syncTickeeA(void) { syncCountA++; }
static void syncTickeeB(void) { syncCountB++; }
static void syncTickeeC(void) {}
static void syncTickeeD(void) {}
static void syncTickeeE(void) {}

static void asyncTickeeA(void) { asyncCountA++; }
static void asyncTickeeB(void) { asyncCountB++; }
static void asyncTickeeC(void) {}
static void asyncTickeeD(void) {}
static void asyncTickeeE(void) {}

static void reentrantAsyncTickee(void)
{
    reentrantCount++;
    /* Calling checkHighPriorityTickees reentrantly must not re-invoke this tickee. */
    if (reentrantCount == 1) {
        checkHighPriorityTickees((usqLong)(fakeNowUsecs + 100000ULL));
    }
}

int main(void)
{
    /* Synchronous tickee: registration, deadline, repeat, removal */
    fakeNowUsecs = 1000000ULL; /* 1000 ms */
    addSynchronousTickee(syncTickeeA, 10, 0); /* deadline = 1010 ms */

    fakeNowUsecs = 1009999ULL;
    ioSynchronousCheckForEvents();
    TEST_ASSERT(syncCountA == 0);

    fakeNowUsecs = 1010000ULL;
    ioSynchronousCheckForEvents();
    TEST_ASSERT(syncCountA == 1);

    fakeNowUsecs = 1020000ULL;
    ioSynchronousCheckForEvents();
    TEST_ASSERT(syncCountA == 2);

    /* Alignment with roundms */
    fakeNowUsecs = 2003000ULL; /* 2003 ms */
    addSynchronousTickee(syncTickeeB, 10, 10); /* 2013 -> rounded down to 2010 ms */
    fakeNowUsecs = 2009999ULL;
    ioSynchronousCheckForEvents();
    TEST_ASSERT(syncCountB == 0);
    fakeNowUsecs = 2010000ULL;
    ioSynchronousCheckForEvents();
    TEST_ASSERT(syncCountB == 1);

    /* Removal (periodms == 0) stops firing */
    addSynchronousTickee(syncTickeeA, 0, 0);
    addSynchronousTickee(syncTickeeB, 0, 0);
    int prevA = syncCountA;
    fakeNowUsecs = 3000000ULL;
    ioSynchronousCheckForEvents();
    TEST_ASSERT(syncCountA == prevA);

    /* Synchronous slot exhaustion (limit is 4) */
    addSynchronousTickee(syncTickeeA, 10, 0);
    addSynchronousTickee(syncTickeeB, 10, 0);
    addSynchronousTickee(syncTickeeC, 10, 0);
    addSynchronousTickee(syncTickeeD, 10, 0);
    errorTriggered = 0;
    if (setjmp(errorJmp) == 0) {
        addSynchronousTickee(syncTickeeE, 10, 0);
        TEST_ASSERT(!"Expected error() when exceeding synchronous tickee slots");
    }
    TEST_ASSERT(errorTriggered == 1);
    addSynchronousTickee(syncTickeeA, 0, 0);
    addSynchronousTickee(syncTickeeB, 0, 0);
    addSynchronousTickee(syncTickeeC, 0, 0);
    addSynchronousTickee(syncTickeeD, 0, 0);

    /* High-priority (asynchronous) tickee: firing, reentrancy guard, slot reuse */
    fakeNowUsecs = 5000000ULL;
    addHighPriorityTickee(asyncTickeeA, 5); /* deadline = 5005 ms */
    checkHighPriorityTickees(5004999ULL);
    TEST_ASSERT(asyncCountA == 0);
    checkHighPriorityTickees(5005000ULL);
    TEST_ASSERT(asyncCountA == 1);

    /* Reentrancy protection */
    fakeNowUsecs = 6000000ULL;
    addHighPriorityTickee(reentrantAsyncTickee, 5);
    fakeNowUsecs = 6005000ULL;
    checkHighPriorityTickees((usqLong)fakeNowUsecs);
    TEST_ASSERT(reentrantCount == 1);

    /* Removal and slot reuse */
    addHighPriorityTickee(asyncTickeeA, 0);
    addHighPriorityTickee(reentrantAsyncTickee, 0);
    addHighPriorityTickee(asyncTickeeB, 5);
    addHighPriorityTickee(asyncTickeeC, 5);
    addHighPriorityTickee(asyncTickeeD, 5);
    addHighPriorityTickee(asyncTickeeA, 5);

    errorTriggered = 0;
    if (setjmp(errorJmp) == 0) {
        addHighPriorityTickee(asyncTickeeE, 5);
        TEST_ASSERT(!"Expected error() when exceeding asynchronous tickee slots");
    }
    TEST_ASSERT(errorTriggered == 1);

    printf("test_sq_ticker: OK\n");
    return 0;
}
