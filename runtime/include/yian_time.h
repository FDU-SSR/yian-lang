#ifndef YIAN_TIME_H
#define YIAN_TIME_H
#include <stdint.h>

/* Return the current CLOCK_MONOTONIC reading in nanoseconds, or -errno. */
int64_t yian_time_monotonic_nanos(void);

/* Write a wall-clock reading as Unix seconds and subsecond nanoseconds.
   Outputs are written only after a successful read; returns 0 or -errno. */
int32_t yian_realtime_parts(int64_t *seconds, uint32_t *nanoseconds);

/* Block until a non-negative absolute CLOCK_MONOTONIC deadline in nanoseconds.
   Signal interruptions retry the same deadline; returns 0 or -errno. */
int32_t yian_sleep_until(int64_t deadline_nanoseconds);

#endif
