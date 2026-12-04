function(add_vm_c_unit_test test_name)
    add_executable(${test_name} ${ARGN})
    set_target_properties(${test_name} PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
    )
    target_include_directories(${test_name} PRIVATE
        ${CMAKE_SOURCE_DIR}/include
        ${CMAKE_SOURCE_DIR}/include/pharovm
        ${CMAKE_SOURCE_DIR}/include/pharovm/common
        ${CMAKE_BINARY_DIR}/build/include
        ${CMAKE_BINARY_DIR}/build/include/pharovm
        ${PHARO_CURRENT_GENERATED}/vm/include
    )
    if (WIN OR WIN32)
        target_include_directories(${test_name} PRIVATE ${CMAKE_SOURCE_DIR}/include/pharovm/win)
    elseif (OSX OR APPLE)
        target_include_directories(${test_name} PRIVATE
            ${CMAKE_SOURCE_DIR}/include/pharovm/osx
            ${CMAKE_SOURCE_DIR}/include/pharovm/unix
        )
    else()
        target_include_directories(${test_name} PRIVATE ${CMAKE_SOURCE_DIR}/include/pharovm/unix)
    endif()
    if (GENERATE_SOURCES)
        add_dependencies(${test_name} generate-sources)
    endif()
    if (CMAKE_C_COMPILER_ID MATCHES "GNU|Clang")
        target_compile_options(${test_name} PRIVATE -Wall -Wextra)
    endif()
    add_test(NAME ${test_name} COMMAND ${test_name})
endfunction()

add_vm_c_unit_test(test_error_code
    test_error_code.c
    ${CMAKE_SOURCE_DIR}/src/errorCode.c
)

add_vm_c_unit_test(test_parameter_vector
    test_parameter_vector.c
    ${CMAKE_SOURCE_DIR}/src/parameters/parameterVector.c
)

add_vm_c_unit_test(test_sq_heap_map
    test_sq_heap_map.c
    ${CMAKE_SOURCE_DIR}/src/common/sqHeapMap.c
)

add_vm_c_unit_test(test_sq_ticker
    test_sq_ticker.c
    ${CMAKE_SOURCE_DIR}/src/common/sqTicker.c
)
