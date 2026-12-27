#define _POSIX_C_SOURCE 200809L
#include "yian_time.h"
#include <errno.h>
#include <limits.h>
#include <stddef.h>
#include <time.h>

#define YIAN_NANOS_PER_SECOND 1000000000

int64_t yian_time_monotonic_nanos(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) < 0) return -errno;
    if (now.tv_sec < 0 || now.tv_nsec < 0 ||
        now.tv_nsec >= YIAN_NANOS_PER_SECOND) return -EOVERFLOW;
    uint64_t seconds = (uint64_t)now.tv_sec;
    uint64_t nanoseconds = (uint64_t)now.tv_nsec;
    if (seconds > ((uint64_t)INT64_MAX - nanoseconds) / YIAN_NANOS_PER_SECOND) return -EOVERFLOW;
    return (int64_t)(seconds * YIAN_NANOS_PER_SECOND + nanoseconds);
}

int32_t yian_realtime_parts(int64_t *seconds, uint32_t *nanoseconds) {
    if (seconds == NULL || nanoseconds == NULL) return -EINVAL;
    struct timespec now;
    if (clock_gettime(CLOCK_REALTIME, &now) < 0) return -errno;
    if (now.tv_nsec < 0 || now.tv_nsec >= YIAN_NANOS_PER_SECOND) return -EOVERFLOW;
    *seconds = (int64_t)now.tv_sec;
    *nanoseconds = (uint32_t)now.tv_nsec;
    return 0;
}

int32_t yian_sleep_until(int64_t deadline_nanoseconds) {
    if (deadline_nanoseconds < 0) return -EINVAL;
    struct timespec target;
    target.tv_sec = (time_t)(deadline_nanoseconds / YIAN_NANOS_PER_SECOND);
    target.tv_nsec = (long)(deadline_nanoseconds % YIAN_NANOS_PER_SECOND);
    int status;
    do {
        status = clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &target, NULL);
    } while (status == EINTR);
    if (status != 0) return -status;
    return 0;
}
