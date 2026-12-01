project(PharoVMGTK4GIL)

include(../cmake/macros.cmake)

addLibraryWithRPATH(PharoVMGTK4GIL
	${CMAKE_CURRENT_SOURCE_DIR}/pharoGtk4GIL.c)

target_include_directories(PharoVMGTK4GIL
PRIVATE
	${CMAKE_CURRENT_SOURCE_DIR}/../include
	${CMAKE_CURRENT_SOURCE_DIR}/../include/pharovm
	${CMAKE_CURRENT_SOURCE_DIR}/../include/pharovm/common
	${CMAKE_CURRENT_SOURCE_DIR}/../include/pharovm/ffi)

if(${FEATURE_THREADED_FFI})
	target_compile_definitions(PharoVMGTK4GIL PRIVATE FEATURE_THREADED_FFI=1)
endif()
