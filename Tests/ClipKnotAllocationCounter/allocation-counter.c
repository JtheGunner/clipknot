#include "allocation-counter.h"

#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

typedef void (*MallocLogger)(
    uint32_t type, uintptr_t zone, uintptr_t second, uintptr_t third, uintptr_t result,
    uint32_t skippedFrames);

/// The allocator calls this function, which leak checkers use as well, for every allocation.
extern MallocLogger malloc_logger;

enum { isAllocation = 2, isRelease = 4 };

// Only the measured thread writes the sum.
static size_t allocatedBytes = 0;
static pthread_t measuredThread = NULL;

static void countAllocation(
    uint32_t type, uintptr_t zone, uintptr_t second, uintptr_t third, uintptr_t result,
    uint32_t skippedFrames) {
    if (!(type & isAllocation) || !pthread_equal(measuredThread, pthread_self())) return;
    // Both together mean `realloc`, which has the size in the next argument.
    bool isReallocation = type & isRelease;
    allocatedBytes += isReallocation ? third : second;
}

void startCountingAllocations(void) {
    allocatedBytes = 0;
    measuredThread = pthread_self();
    malloc_logger = countAllocation;
}

size_t stopCountingAllocations(void) {
    malloc_logger = NULL;
    return allocatedBytes;
}
