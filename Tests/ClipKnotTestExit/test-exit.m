#include "test-exit.h"

#include <SQLCipher/sqlite3.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdlib.h>
#include <unistd.h>

// Swift Testing ends the process on a thread of its own while the main thread goes on. SwiftUI may
// then release a view with its model and database there, after SQLCipher has cleaned up at exit, and
// closing that database crashes the process although all tests passed.

/// Only ends the wait when the main thread never gets to its queue.
static const int64_t longestWaitInSeconds = 60;

/// Keeps the main thread busy until the process is gone. It first finishes what it is doing.
static void stopMainThread(void) {
    if (pthread_main_np()) return;
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_semaphore_signal(stopped);
        for (;;) pause();
    });
    dispatch_semaphore_wait(
        stopped, dispatch_time(DISPATCH_TIME_NOW, longestWaitInSeconds * (int64_t)NSEC_PER_SEC));
}

/// SQLCipher registers its cleanup when it is initialised. Functions registered later run earlier.
__attribute__((constructor)) static void registerExit(void) {
    sqlite3_initialize();
    atexit(stopMainThread);
}
