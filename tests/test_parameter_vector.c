#include <stdio.h>
#include <string.h>

#include "pharovm/parameters/parameterVector.h"
#include "test_common.h"

int main(void)
{
    /* NULL vector guards */
    TEST_ASSERT(vm_parameter_vector_destroy(NULL) == VM_ERROR_NULL_POINTER);
    TEST_ASSERT(vm_parameter_vector_insert_from(NULL, 0, NULL) == VM_ERROR_NULL_POINTER);
    TEST_ASSERT(!vm_parameter_vector_has_element(NULL, "--headless"));

    VMParameterVector vec = { 0, NULL };
    TEST_ASSERT(!vm_parameter_vector_has_element(&vec, "--headless"));

    /* Insert initial elements */
    const char *first[] = { "--headless", "--memory", "256m" };
    TEST_ASSERT(vm_parameter_vector_insert_from(&vec, 3, first) == VM_SUCCESS);
    TEST_ASSERT(vec.count == 3);
    TEST_ASSERT(vec.parameters != NULL);
    TEST_ASSERT(strcmp(vec.parameters[0], "--headless") == 0);
    TEST_ASSERT(strcmp(vec.parameters[1], "--memory") == 0);
    TEST_ASSERT(strcmp(vec.parameters[2], "256m") == 0);
    TEST_ASSERT(vec.parameters[3] == NULL); /* NULL-terminated for execv */

    TEST_ASSERT(vm_parameter_vector_has_element(&vec, "--headless"));
    TEST_ASSERT(vm_parameter_vector_has_element(&vec, "256m"));
    TEST_ASSERT(!vm_parameter_vector_has_element(&vec, "--version"));

    /* Append additional elements while preserving existing ones */
    const char *second[] = { "Pharo.image", "eval", "1+2" };
    TEST_ASSERT(vm_parameter_vector_insert_from(&vec, 3, second) == VM_SUCCESS);
    TEST_ASSERT(vec.count == 6);
    TEST_ASSERT(strcmp(vec.parameters[0], "--headless") == 0);
    TEST_ASSERT(strcmp(vec.parameters[3], "Pharo.image") == 0);
    TEST_ASSERT(strcmp(vec.parameters[5], "1+2") == 0);
    TEST_ASSERT(vec.parameters[6] == NULL);
    TEST_ASSERT(vm_parameter_vector_has_element(&vec, "Pharo.image"));

    /* Zero-count insert preserves contents and NULL terminator */
    TEST_ASSERT(vm_parameter_vector_insert_from(&vec, 0, NULL) == VM_SUCCESS);
    TEST_ASSERT(vec.count == 6);
    TEST_ASSERT(vec.parameters[6] == NULL);

    /* Destroy resets fields and is idempotent */
    TEST_ASSERT(vm_parameter_vector_destroy(&vec) == VM_SUCCESS);
    TEST_ASSERT(vec.count == 0);
    TEST_ASSERT(vec.parameters == NULL);
    TEST_ASSERT(!vm_parameter_vector_has_element(&vec, "--headless"));
    TEST_ASSERT(vm_parameter_vector_destroy(&vec) == VM_SUCCESS);

    printf("test_parameter_vector: OK\n");
    return 0;
}
