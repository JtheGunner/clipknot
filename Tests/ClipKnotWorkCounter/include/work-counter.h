#pragma once

#include <stddef.h>
#include <stdint.h>

// The parts of `WorkMeter` that must not count themselves. They are written in C because the compiler
// adds its counters to Swift code only.

/// The sum of the counters of the compiler.
uint64_t sumOfCounters(const uint64_t *counters, size_t count);

/// Adds up the sizes that the calling thread asks `malloc` for, until `stopCountingAllocations`.
void startCountingAllocations(void);

/// Stops and returns the bytes asked for since the start.
size_t stopCountingAllocations(void);

/// Lets another thread allocate memory without a pause until `stopOtherThread`. Returns after its
/// first allocation. For the test of the counter.
void startAllocatingOnOtherThread(void);
void stopOtherThread(void);
