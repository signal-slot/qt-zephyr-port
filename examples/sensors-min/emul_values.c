/*
 * The values of the emulated sensors of native_sim.overlay, set before the
 * application starts. This is Zephyr code: the Zephyr build of the
 * application compiles it with the application's sources. main.cpp
 * expects these values.
 */

#include <zephyr/device.h>
#include <zephyr/drivers/emul.h>
#include <zephyr/drivers/emul_sensor.h>
#include <zephyr/init.h>

/* value = real / 2^shift * 2^31 */
static int set(const struct emul *emul, enum sensor_channel channel, double real, int8_t shift)
{
	const q31_t value = (q31_t)(real / (double)(1 << shift) * 2147483648.0);
	struct sensor_chan_spec spec = { .chan_type = channel, .chan_idx = 0 };

	return emul_sensor_backend_set_channel(emul, spec, &value, shift);
}

static int sensors_min_values(void)
{
	const struct emul *motion = EMUL_DT_GET(DT_NODELABEL(motion));
	const struct emul *weather = EMUL_DT_GET(DT_NODELABEL(weather));
	int rc = 0;

	rc |= set(motion, SENSOR_CHAN_ACCEL_X, 1.5, 4);
	rc |= set(motion, SENSOR_CHAN_ACCEL_Y, -2.25, 4);
	rc |= set(motion, SENSOR_CHAN_ACCEL_Z, 9.75, 4);
	rc |= set(motion, SENSOR_CHAN_GYRO_X, 1.0, 1); /* rad/s */
	rc |= set(motion, SENSOR_CHAN_GYRO_Y, -0.5, 1);
	rc |= set(motion, SENSOR_CHAN_GYRO_Z, 0.25, 1);
	rc |= set(motion, SENSOR_CHAN_MAGN_X, 0.5, 1); /* gauss */
	rc |= set(motion, SENSOR_CHAN_MAGN_Y, -0.25, 1);
	rc |= set(motion, SENSOR_CHAN_MAGN_Z, 0.125, 1);

	rc |= set(weather, SENSOR_CHAN_AMBIENT_TEMP, 23.5, 5);
	rc |= set(weather, SENSOR_CHAN_PRESS, 101.325, 7); /* kPa */
	rc |= set(weather, SENSOR_CHAN_HUMIDITY, 45.5, 6);
	rc |= set(weather, SENSOR_CHAN_LIGHT, 300.0, 9);
	rc |= set(weather, SENSOR_CHAN_PROX, 1.0, 1);

	return rc ? -EIO : 0;
}

/* After the sensors (POST_KERNEL), before main(). */
SYS_INIT(sensors_min_values, APPLICATION, 0);
