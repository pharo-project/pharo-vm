# spx_subprocess: the C library of Subprocess, which spawns child processes for the image.
# See https://github.com/pharo-project/SubProcess
#
# It is a plain library called through FFI, not a VM plugin. It is always built from sources, as part of this build.
set(SPX_SUBPROCESS_VERSION "v1.0.1")

function(build_spx_subprocess)
  message(STATUS "Building spx_subprocess ${SPX_SUBPROCESS_VERSION}")

  include(DownloadProject)
  download_project(PROJ spx_subprocess
    GIT_REPOSITORY      https://github.com/pharo-project/SubProcess.git
    GIT_TAG             "${SPX_SUBPROCESS_VERSION}"
    ${UPDATE_DISCONNECTED_IF_AVAILABLE}
  )

  # CMake does not define WIN32 on Cygwin, where the VM is cross-compiled to Windows.
  # The library chooses its sources by it.
  if(WIN)
    set(WIN32 1)
  endif()
  add_subdirectory(${spx_subprocess_SOURCE_DIR}/c ${spx_subprocess_BINARY_DIR} EXCLUDE_FROM_ALL)

  # A DLL is a runtime file for CMake, other shared libraries are library files
  set_target_properties(spx_subprocess PROPERTIES
    LIBRARY_OUTPUT_DIRECTORY "${LIBRARY_OUTPUT_DIRECTORY}"
    RUNTIME_OUTPUT_DIRECTORY "${LIBRARY_OUTPUT_DIRECTORY}")

  add_dependencies(${VM_EXECUTABLE_NAME} spx_subprocess)
endfunction()

if(BUILD_BUNDLE)
  build_spx_subprocess()
endif()
