// SPDX-License-Identifier: BSD-3-Clause
// CONFIG_QT_RPI4_BOUNDED_RUN: YakoGL's rpi_wdog.c arms and feeds the PM
// watchdog by itself (its own SYS_INIT). On the Pi 4 it does not say when the
// reset comes; its samples call rpi_wdog_announce() from main(). A Qt
// application's main() is the application's, so the line is printed here,
// once the console is up. YakoGL's tools/board.sh pi4 looks for it in the
// image before it boots one.
#include <zephyr/init.h>
#include "rpi_wdog.h"   // YakoGL driver/zephyr/lib/board/rpi4

static int qz_rpi4_bounded_run_announce(void)
{
    rpi_wdog_announce();
    return 0;
}

SYS_INIT(qz_rpi4_bounded_run_announce, APPLICATION, 0);
