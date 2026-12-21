// SPDX-License-Identifier: BSD-3-Clause
// CONFIG_QT_FBDUMP: a presented frame as a thumbnail on the console, for a
// board whose screen nobody can see. tools/fbdump2png.py decodes it.
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Prints "fbdump <tag> <row>:<pixels>" for every row of a thumbnail of the
// width x height frame at buf (rows stride bytes apart, 4 bytes a pixel),
// one pixel of every `step` in both directions, step = ceil(width / 128).
// red_first: the bytes of a pixel are R, G, B (else B, G, R, as XRGB8888 in
// little-endian memory). The rows are invalidated in the data cache first,
// because the GPU wrote them.
void qzephyr_fbdump(const uint8_t *buf, int width, int height, int stride,
                    int red_first, int tag);

#ifdef __cplusplus
}
#endif
