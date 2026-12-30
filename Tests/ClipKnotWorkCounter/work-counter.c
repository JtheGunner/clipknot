#include "work-counter.h"

#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>

uint64_t sumOfCounters(const uint64_t *counters, size_t count) {
    uint64_t sum = 0;
    for (size_t index = 0; index < count; index++) sum += counters[index];
    return sum;
}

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

static atomic_bool isStopped;
static pthread_t otherThread;
static dispatch_semaphore_t hasAllocated;

static void *allocateUntilStopped(void *context) {
    bool isFirst = true;
    while (!atomic_load(&isStopped)) {
        void *volatile memory = malloc(64);
        free(memory);
        if (isFirst) dispatch_semaphore_signal(hasAllocated);
        isFirst = false;
    }
    return NULL;
}

void startAllocatingOnOtherThread(void) {
    atomic_store(&isStopped, false);
    hasAllocated = dispatch_semaphore_create(0);
    if (pthread_create(&otherThread, NULL, allocateUntilStopped, NULL) != 0) abort();
    dispatch_semaphore_wait(hasAllocated, DISPATCH_TIME_FOREVER);
}

void stopOtherThread(void) {
    atomic_store(&isStopped, true);
    pthread_join(otherThread, NULL);
}
