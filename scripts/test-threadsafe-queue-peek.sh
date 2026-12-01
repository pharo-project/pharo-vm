#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

# Standalone GNU/ELF test for threadsafe_queue_peek and queue token accounting.
root=$(cd "$(dirname "$0")/.." && pwd)
build=${1:-"$root/build"}
test_dir=$(mktemp -d "${TMPDIR:-/tmp/opencode}/queue-peek.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT
read -r -a compiler_flags <<< "${CFLAGS:-}"

"${CC:-cc}" "${compiler_flags[@]}" -g -O0 \
    -DPharoVM=1 -DLSB_FIRST=1 -DCOGMTVM=0 \
    -DUSE_INLINE_MEMORY_ACCESSORS=1 \
    -I"$root/include" -I"$root/include/pharovm" \
    -I"$root/include/pharovm" \
    -I"$root/include/pharovm/unix" \
    -I"$root/include/pharovm/common" \
    -I"$root/include/pharovm/ffi" \
    -I"$build/build/include/pharovm" \
    -I"$build/generated/64/vm/include" \
    "$root/src/ffi/tests/threadSafeQueuePeekTest.c" \
    "$root/src/threadSafeQueue/threadSafeQueue.c" \
    "$root/src/semaphores/platformSemaphore.c" \
    -pthread -o "$test_dir/threadSafeQueuePeekTest"
"$test_dir/threadSafeQueuePeekTest"
