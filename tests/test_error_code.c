#include <stdio.h>
#include <string.h>

#include "pharovm/errorCode.h"
#include "test_common.h"

int main(void)
{
    const VMErrorCode knownCodes[] = {
        VM_SUCCESS,
        VM_ERROR,
        VM_ERROR_OUT_OF_MEMORY,
        VM_ERROR_NULL_POINTER,
        VM_ERROR_EXIT_WITH_SUCCESS,
        VM_ERROR_INVALID_PARAMETER,
        VM_ERROR_INVALID_PARAMETER_VALUE
    };

    for (size_t i = 0; i < sizeof(knownCodes) / sizeof(knownCodes[0]); ++i) {
        const char *msg = vm_error_code_to_string(knownCodes[i]);
        TEST_ASSERT(msg != NULL);
        TEST_ASSERT(strlen(msg) > 0);
    }

    TEST_ASSERT(strcmp(vm_error_code_to_string(VM_ERROR_OUT_OF_MEMORY),
                       vm_error_code_to_string(VM_ERROR_NULL_POINTER)) != 0);
    TEST_ASSERT(strcmp(vm_error_code_to_string(VM_ERROR_INVALID_PARAMETER),
                       vm_error_code_to_string(VM_ERROR_INVALID_PARAMETER_VALUE)) != 0);

    /* Unknown codes should fall back to the generic error string. */
    TEST_ASSERT(strcmp(vm_error_code_to_string((VMErrorCode)-999),
                       vm_error_code_to_string(VM_ERROR)) == 0);

    printf("test_error_code: OK\n");
    return 0;
}
