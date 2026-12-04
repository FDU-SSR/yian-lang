#include <stddef.h>
#include <stdint.h>

static int32_t range_contains(uint32_t code, const uint32_t ranges[][2], size_t count) {
    size_t begin = 0, end = count;
    while (begin < end) {
        size_t middle = begin + (end - begin) / 2;
        if (code < ranges[middle][0]) end = middle;
        else if (code > ranges[middle][1]) begin = middle + 1;
        else return 1;
    }
    return 0;
}

/* Locale-independent Unicode classification keeps CLI library-name validation stable. */
int32_t yian_compiler_is_alphanumeric(uint32_t code) {
    if (code < 128) {
        return (code >= 'a' && code <= 'z') || (code >= 'A' && code <= 'Z') ||
               (code >= '0' && code <= '9');
    }
    static const uint32_t ranges[][2] = {
#include "unicode_alnum.inc"
    };
    return range_contains(code, ranges, sizeof(ranges) / sizeof(ranges[0]));
}

int32_t yian_compiler_is_printable(uint32_t code) {
    if (code < 128) return code >= 32 && code < 127;
    static const uint32_t ranges[][2] = {
#include "unicode_printable.inc"
    };
    return range_contains(code, ranges, sizeof(ranges) / sizeof(ranges[0]));
}
