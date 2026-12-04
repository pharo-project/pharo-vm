#ifndef PHAROVM_TEST_COMMON_H
#define PHAROVM_TEST_COMMON_H

#include <stdio.h>
#include <stdlib.h>

/* Always-active assertion macro (never compiled out under -DNDEBUG). */
#define TEST_ASSERT(cond)                                                      \
    do {                                                                       \
        if (!(cond)) {                                                         \
            fprintf(stderr, "TEST_ASSERT failed at %s:%d: %s\n",               \
                    __FILE__, __LINE__, #cond);                                \
            exit(1);                                                           \
        }                                                                      \
    } while (0)

#endif /* PHAROVM_TEST_COMMON_H */
