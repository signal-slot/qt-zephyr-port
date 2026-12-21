// SPDX-License-Identifier: BSD-3-Clause
// CONFIG_QT_FBDUMP: see qzephyr_fbdump.h. The format is the one the AM62P
// glue prints with CONFIG_QT_DEBUG_LOG (qzephyr_display_dss.cpp), so that
// tools/fbdump2png.py reads both: each pixel is hex rrggbb, a run of equal
// pixels "rrggbb*N." (the console is slow and a UI is mostly flat areas).
#include "qzephyr_fbdump.h"

#include <zephyr/kernel.h>
#include <zephyr/cache.h>
#include <stdio.h>
#include <string.h>

namespace {
constexpr int THUMB_W = 128;
// one row: up to THUMB_W pixels of "rrggbb*NNN." and the terminator
char s_row[THUMB_W * 11 + 1];
K_MUTEX_DEFINE(s_row_lock);
}

extern "C" void qzephyr_fbdump(const uint8_t *buf, int width, int height, int stride,
                               int red_first, int tag)
{
    if (!buf || width <= 0 || height <= 0)
        return;
    const int step = (width + THUMB_W - 1) / THUMB_W;
    const int tw = width / step;
    const int th = height / step;
    const int r = red_first ? 0 : 2, b = red_first ? 2 : 0;

    k_mutex_lock(&s_row_lock, K_FOREVER);
    for (int ty = 0; ty < th; ++ty) {
        const uint8_t *line = buf + size_t(ty) * size_t(step) * size_t(stride);
        sys_cache_data_invd_range(const_cast<uint8_t *>(line), size_t(width) * 4);
        int o = 0;
        for (int x = 0; x < tw;) {
            const uint8_t *p = line + size_t(x) * size_t(step) * 4;
            int run = 1;
            while (x + run < tw && memcmp(line + size_t(x + run) * size_t(step) * 4, p, 3) == 0)
                ++run;
            o += snprintf(s_row + o, sizeof(s_row) - size_t(o), "%02x%02x%02x", p[r], p[1], p[b]);
            if (run > 1)
                o += snprintf(s_row + o, sizeof(s_row) - size_t(o), "*%d.", run);
            x += run;
        }
        printk("fbdump %d %d:%s\n", tag, ty, s_row);
    }
    k_mutex_unlock(&s_row_lock);
}
