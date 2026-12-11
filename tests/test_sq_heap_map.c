#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "pharovm/exportDefinition.h"
#include "test_common.h"

extern int heapMapAtWord(void *wordPointer);
extern void heapMapAtWordPut(void *wordPointer, int bit);
extern void clearHeapMap(void);

static jmp_buf errorJmp;
static int errorTriggered = 0;
static const char *lastErrorMsg = NULL;

void error(char *msg)
{
    errorTriggered = 1;
    lastErrorMsg = msg;
    longjmp(errorJmp, 1);
}

EXPORT(void) logMessageFromErrno(int level, const char *msg, const char *fileName, const char *functionName, int line)
{
    (void)level;
    (void)msg;
    (void)fileName;
    (void)functionName;
    (void)line;
}

int main(void)
{
    const uintptr_t wordStep = sizeof(void *);

    void *addrA = (void *)(uintptr_t)0x100000;
    void *addrB = (void *)((uintptr_t)0x100000 + wordStep);
    void *addrC = (void *)(uintptr_t)0x05000000; /* different page */

    /* Initially unset */
    TEST_ASSERT(heapMapAtWord(addrA) == 0);
    TEST_ASSERT(heapMapAtWord(addrB) == 0);
    TEST_ASSERT(heapMapAtWord(addrC) == 0);

    /* Set and verify independence across adjacent words and pages */
    heapMapAtWordPut(addrA, 1);
    TEST_ASSERT(heapMapAtWord(addrA) != 0);
    TEST_ASSERT(heapMapAtWord(addrB) == 0);
    TEST_ASSERT(heapMapAtWord(addrC) == 0);

    heapMapAtWordPut(addrB, 1);
    heapMapAtWordPut(addrC, 1);
    TEST_ASSERT(heapMapAtWord(addrA) != 0);
    TEST_ASSERT(heapMapAtWord(addrB) != 0);
    TEST_ASSERT(heapMapAtWord(addrC) != 0);

    /* Clear single bit */
    heapMapAtWordPut(addrA, 0);
    TEST_ASSERT(heapMapAtWord(addrA) == 0);
    TEST_ASSERT(heapMapAtWord(addrB) != 0);
    TEST_ASSERT(heapMapAtWord(addrC) != 0);

    /* Clear entire map */
    clearHeapMap();
    TEST_ASSERT(heapMapAtWord(addrA) == 0);
    TEST_ASSERT(heapMapAtWord(addrB) == 0);
    TEST_ASSERT(heapMapAtWord(addrC) == 0);

    /* Misaligned pointer must invoke error() */
    errorTriggered = 0;
    lastErrorMsg = NULL;
    if (setjmp(errorJmp) == 0) {
        (void)heapMapAtWord((void *)((uintptr_t)0x100000 + 1));
        TEST_ASSERT(!"Expected error() on misaligned wordPointer");
    }
    TEST_ASSERT(errorTriggered == 1);
    TEST_ASSERT(lastErrorMsg != NULL);
    TEST_ASSERT(strstr(lastErrorMsg, "misaligned") != NULL);

    printf("test_sq_heap_map: OK\n");
    return 0;
}
