#include "pharovm/pharo.h"
#include <sys/mman.h>
#include <fcntl.h>
#include <signal.h>
#include <errno.h>


#define roundDownToPage(v) ((v)&pageMask)
#define roundUpToPage(v) (((v)+pageSize-1)&pageMask)

sqInt uxMemoryExtraBytesLeft(sqInt includingSwap);

#if !defined(MAP_ANON)
# if defined(MAP_ANONYMOUS)
#   define MAP_ANON MAP_ANONYMOUS
# else
#   define MAP_ANON 0
# endif
#endif

#define MAP_PROT	(PROT_READ | PROT_WRITE)

/* MAP_FIXED_NOREPLACE (Linux >= 4.17) places the mapping exactly at the hint
 * but fails instead of clobbering an existing mapping. Where unavailable we
 * fall back to plain hinting (0), which never clobbers either. */
#if !defined(MAP_FIXED_NOREPLACE)
# define MAP_FIXED_NOREPLACE 0
#endif

/* The 64-bit memory map assumes a 48-bit user virtual address space and asks
 * for oldSpace at 2^40 and permSpace at 2^41. Kernels with a smaller user
 * address space (e.g. aarch64 built with CONFIG_ARM64_VA_BITS_39, user space
 * < 2^39, or RISC-V Sv39, user space < 2^38) cannot map those addresses.
 * VMMemoryMap asks sqUserAddressSpaceLimit() for the limit and, when the
 * configured layout does not fit, moves oldSpace and permSpace into the
 * reachable space itself (see VMMemoryMap>>computeSpaceBases). */

/* Measure the user address-space limit by probing one-page mappings at
 * descending powers of two. With MAP_FIXED_NOREPLACE both an exact placement
 * and EEXIST prove the address is reachable (EEXIST means valid but occupied).
 * Where the flag is unavailable (#defined to 0 above: Linux < 4.17,
 * non-Linux) the probe degrades to plain hinting: only an exact placement
 * proves reachability, so an occupied candidate can under-estimate the limit
 * by one step - safe, the layout just sits lower. */
#if !defined(__APPLE__)
static usqInt
findUserAddressSpaceLimit(void)
{
#if SQ_HOST64
	int bits;
	long probePageSize = getpagesize();

	for (bits = 56; bits >= 32; bits--) {
		void *hint = (void *)(1ULL << (bits - 1));
		void *probe = mmap(hint, probePageSize, PROT_NONE,
			MAP_ANON | MAP_PRIVATE | MAP_FIXED_NOREPLACE, -1, 0);
		if (probe != MAP_FAILED) {
			munmap(probe, probePageSize);
			if (probe == hint)
				return (usqInt)(1ULL << bits);
		}
		else if (MAP_FIXED_NOREPLACE && errno == EEXIST)
			return (usqInt)(1ULL << bits);
	}
#endif
	return 0; /* could not measure */
}
#endif

/* Answer the end of the user virtual address space, or 0 when unknown or not
 * needed. macOS keeps its own memory map (see VMMemoryMapConfigurationFor64Bits)
 * and is not probed. */
usqInt
sqUserAddressSpaceLimit(void)
{
#if defined(__APPLE__)
	return 0;
#else
	static int measured = 0;
	static usqInt limit = 0;

	if (!measured) {
		limit = findUserAddressSpaceLimit();
		measured = 1;
	}
	return limit;
#endif
}

#if __OpenBSD__
#define MAP_FLAGS	(MAP_ANON | MAP_PRIVATE | MAP_STACK)
#else
#define MAP_FLAGS	(MAP_ANON | MAP_PRIVATE)
#endif

#define valign(x)	((x) & pageMask)

/* When the desired address is taken, look for a free place above it in steps
 * of this size, as the Windows allocator does. */
#define ALLOCATION_SEARCH_STEP		((usqInt)1024 * 1024)
#define ALLOCATION_SEARCH_MAX_STEPS	(64 * 1024)

/* Map size bytes at desiredAddress or at the first free address above it.
 * Never replace an existing mapping: the desired address may be taken, e.g. by
 * a thread stack (issue #1112), and MAP_FIXED would silently replace it.
 * VMMemoryMap checks that each zone keeps the order of the spaces.
 * Answer MAP_FAILED if nothing could be mapped. */
static void*
mapAtOrAbove(usqInt desiredAddress, usqInt size, int prot, int flags)
{
	usqInt address = desiredAddress;
	void* result;
	int steps;

	if (!desiredAddress) {
		return mmap(0, size, prot, flags, -1, 0);
	}

	for (steps = 0; steps < ALLOCATION_SEARCH_MAX_STEPS && address >= desiredAddress; steps++) {
		/* Without MAP_FIXED_NOREPLACE (or on kernels older than 4.17, which
		 * ignore it), the address is only a hint: check where it was mapped. */
		result = mmap((void*) address, size, prot, flags | MAP_FIXED_NOREPLACE, -1, 0);

		if (result == MAP_FAILED) {
			/* EEXIST: the address is taken. Anything else (e.g. ENOMEM when the
			 * address is beyond the user address space) will not get better
			 * by going higher. */
			if (errno != EEXIST) {
				return MAP_FAILED;
			}
		} else {
			if ((usqInt) result == address) {
				return result;
			}
			munmap(result, size);
		}

		address += ALLOCATION_SEARCH_STEP;
	}

	errno = ENOMEM;
	return MAP_FAILED;
}

/*xxx THESE SHOULD BE COMMAND-LINE/ENVIRONMENT OPTIONS */
/* Note:
 *
 *   The code allows memory to be overallocated; i.e., the initial
 *   block is reserved via mmap() and then the unused portion
 *   munmap()ped from the top end.  This is INHERENTLY DANGEROUS since
 *   malloc() may randomly map new memory in the block we "reserved"
 *   and subsequently unmap()ped.  Enabling this causes crashes in
 *   Croquet, which makes heavy use of the FFI and thus calls malloc()
 *   all over the place.
 *
 *   For this reason, overallocateMemory is DISABLED by default.
 *
 *   The upshot of all this is that Squeak will claim (and hold on to)
 *   ALL of the available virtual memory (or at least 75% of it) when
 *   it starts up.  If you can't live with that, use the -memory
 *   option to allocate a fixed size heap.
 */

int overallocateMemory	= 0;

#ifndef max
# define max(a, b)  (((a) > (b)) ? (a) : (b))
#endif
#ifndef min
# define min(a, b)  (((a) < (b)) ? (a) : (b))
#endif

static sqInt pageSize = 0;
static usqInt pageMask = 0;
int mmapErrno = 0;


void
sqMakeMemoryExecutableFromTo(unsigned long startAddr, unsigned long endAddr)
{
	sqInt firstPage = roundDownToPage(startAddr);
	if (mprotect((void *)firstPage,
				 endAddr - firstPage,
				 PROT_READ | PROT_EXEC) < 0){
		logError("mprotect(x,y,PROT_READ | PROT_EXEC)");
		logError("ERRNO: %d\n", errno);
		exit(1);
	}
}

void
sqMakeMemoryNotExecutableFromTo(unsigned long startAddr, unsigned long endAddr)
{
	sqInt firstPage = roundDownToPage(startAddr);
	if (mprotect((void *)firstPage,
				 endAddr - firstPage,
				 PROT_READ | PROT_WRITE) < 0) {
		logErrorFromErrno("mprotect(x,y,PROT_READ | PROT_WRITE)");
		logError("ERRNO: %d\n", errno);
		exit(1);
	}
}


void* allocateJITMemory(usqInt desiredSize, usqInt desiredPosition){
	
	pageMask = ~(getpagesize() - 1);

	usqInt alignedSize = valign(max(desiredSize, 1));
	usqInt desiredBaseAddressAligned = valign(desiredPosition);

#if __APPLE__
	int additionalFlags = MAP_JIT;
	int prot = PROT_READ | PROT_WRITE | PROT_EXEC;
#else
	int additionalFlags = 0;
#	if READ_ONLY_CODE_ZONE
		int prot = PROT_READ | PROT_EXEC;
#	else
		int prot = PROT_READ | PROT_WRITE | PROT_EXEC;
#	endif
#endif

	logDebug("Trying to allocate JIT memory in %p\n", (void* )desiredBaseAddressAligned);

	void* result = mapAtOrAbove(desiredBaseAddressAligned, alignedSize, prot, MAP_FLAGS | additionalFlags);
	if (MAP_FAILED == result) {
		logErrorFromErrno("Could not allocate JIT memory");
		exit(1);
	}

	return result;
}


/* answer the address of (minHeapSize <= N <= desiredHeapSize) bytes of memory. */
usqInt
sqAllocateMemory(usqInt minHeapSize, usqInt desiredHeapSize, usqInt desiredBaseAddress) {
    char *heap    =  0;
    sqInt   heapLimit    =  0;

	pageSize = getpagesize();
	pageMask = ~(pageSize - 1);

	usqInt desiredBaseAddressAligned = valign(desiredBaseAddress);
	heapLimit = valign(max(desiredHeapSize, 1));
	if(heapLimit < desiredHeapSize){
		heapLimit += pageSize;
	}

	/* Never let the kernel pick the address: it may give a location too high in the memory map
	 * (e.g. above the next space). Take the desired address or the first free one above it. */
	while ((!heap) && (heapLimit >= minHeapSize)) {
		if (MAP_FAILED == (heap = mapAtOrAbove(desiredBaseAddressAligned, heapLimit, MAP_PROT, MAP_FLAGS))) {
			heap = 0;
			heapLimit = valign(heapLimit / 4 * 3);
		}
	}

	logDebug("Requested memory size: %zu at: %p, aligned size: %zu at: %p, obtained at: %p" , desiredHeapSize, desiredBaseAddress, heapLimit, desiredBaseAddressAligned, heap);
	return (usqInt) heap;
}

/* Deallocate a region of memory previously allocated by
 * sqAllocateMemorySegmentOfSizeAboveAllocatedSizeInto.  Cannot fail.
 */
void
sqDeallocateMemorySegmentAtOfSize(void *addr, sqInt sz)
{
	if (munmap(addr, sz) != 0)
		logErrorFromErrno("sqDeallocateMemorySegment... munmap");
}

