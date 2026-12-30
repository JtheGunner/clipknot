#pragma once

#include <stddef.h>

/// Adds up the sizes that the calling thread asks `malloc` for, until `stopCountingAllocations`.
/// Written in C because the compiler adds its counters to Swift code: the function runs for every
/// allocation of the process, so allocations of other threads would show in the counted work.
void startCountingAllocations(void);

/// Stops and returns the bytes asked for since the start.
size_t stopCountingAllocations(void);
