#!/bin/sh
# Run from the VM source checkout on macOS.
set -eu
cd "$(dirname "$0")/.."
B=${1:?Pass the absolute path to a completed 64-bit CMake build directory}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cc -DLSB_FIRST=1 -O1 -ffunction-sections -fdata-sections -Wl,-dead_strip \
    -Iinclude -Iinclude/pharovm -Iinclude/pharovm/common \
    -Iinclude/pharovm/unix -Iinclude/pharovm/osx \
    -I"$B/build/include/pharovm" -I"$B/generated/64/vm/include" \
    -Iinclude/pharovm/ffi -I"$(xcrun --show-sdk-path)/usr/include/ffi" \
    -DFEATURE_THREADED_FFI=1 src/ffi/sameThread/sameThread.c \
    src/semaphores/platformSemaphore.c \
    tests/foreignCallback.c -o "$work/test"
cd "$work"
./test
