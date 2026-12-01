#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

# Standalone GNU/ELF test; requires the configured build's generated headers.
root=$(cd "$(dirname "$0")/.." && pwd)
build=${1:-"$root/build"}
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT

"${CC:-cc}" -g -O0 -ffunction-sections -fdata-sections \
    -DPharoVM=1 -DLSB_FIRST=1 -DCOGMTVM=0 -DFEATURE_THREADED_FFI=1 \
    -DUSE_INLINE_MEMORY_ACCESSORS=1 \
    -I"$root/include" -I"$root/include/pharovm" \
    -I"$root/include/pharovm" \
    -I"$root/include/pharovm/unix" \
    -I"$root/include/pharovm/common" \
    -I"$root/include/pharovm/ffi" \
    -I"$build/build/include/pharovm" \
    -I"$build/generated/64/vm/include" \
    "$root/src/ffi/tests/workerCallbackReturnTest.c" \
    "$root/src/ffi/worker/workerTask.c" \
    -Wl,--gc-sections -pthread -o "$test_dir/workerCallbackReturnTest"
"$test_dir/workerCallbackReturnTest"
