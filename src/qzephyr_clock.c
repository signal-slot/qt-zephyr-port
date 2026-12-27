/*
 * Qt's monotonic clock on Zephyr: the strong definition of the weak hook
 * qzephyr_monotonic_nsecs() of qtbase (src/corelib/kernel/
 * qmonotonicclock_p.h), which QElapsedTimer, QDeadlineTimer and the time
 * in log messages read.
 *
 * Without it Qt reads std::chrono::steady_clock. With newlib or picolibc
 * that is clock_gettime(), which Zephyr implements on its own clock, so
 * QElapsedTimer and QTimer (k_timer) agree. On native_sim the C library
 * is the host's: steady_clock is the host's clock, while k_timer runs on
 * simulated time. native_sim keeps the two in step only every 10 ms and
 * not while the process is busy or descheduled, so Qt code that times
 * something with QElapsedTimer against QTimer saw times that never
 * happened: a 300 ms QTimer measured as 3 ms, a Modbus RTU server that
 * dropped frames for gaps that were not on the line.
 *
 * The hardware cycle counter is the clock the kernel's timers count, at
 * its full resolution (1 us on native_sim); the tick (10 ms by default on
 * native_sim) would be too coarse for QElapsedTimer. k_cycle_get_64() is
 * there only with a 64-bit cycle counter (TIMER_HAS_64BIT_CYCLE_COUNTER;
 * the 32-bit one of k_cycle_get_32() wraps in seconds at a CPU clock):
 * without one, the tick count.
 */

#include <zephyr/kernel.h>

long long qzephyr_monotonic_nsecs(void)
{
#ifdef CONFIG_TIMER_HAS_64BIT_CYCLE_COUNTER
	return (long long)k_cyc_to_ns_floor64(k_cycle_get_64());
#else
	return (long long)k_ticks_to_ns_floor64(k_uptime_ticks());
#endif
}
