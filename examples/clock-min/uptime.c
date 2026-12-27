/* Zephyr's uptime for main.cpp, from the kernel's tick count: the clock
 * that k_timer, and so QTimer, runs on. */
#include <zephyr/kernel.h>

int64_t clock_min_uptime_us(void)
{
	return k_ticks_to_us_floor64(k_uptime_ticks());
}
