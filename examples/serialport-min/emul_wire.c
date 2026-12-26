/*
 * The wire of the emulated UARTs of native_sim.overlay. A UART's transmit
 * FIFO empties as the bytes go out on the wire; uart-emul's does not empty
 * by itself (with the interrupt driven API it also does not in loopback,
 * where it has copied the bytes to the receive FIFO already), and once full
 * the UART takes no more bytes. This takes them out as they come. It is
 * Zephyr code: the Zephyr build of the application compiles it with the
 * application's sources.
 */

#include <zephyr/device.h>
#include <zephyr/drivers/serial/uart_emul.h>
#include <zephyr/init.h>

static void take_tx_data(const struct device *dev, size_t size, void *user_data)
{
	uint8_t scratch[64];

	ARG_UNUSED(size);
	ARG_UNUSED(user_data);
	while (uart_emul_get_tx_data(dev, scratch, sizeof(scratch)) > 0) {
	}
}

static int serialport_min_wire(void)
{
	uart_emul_callback_tx_data_ready_set(DEVICE_DT_GET(DT_PATH(uart_emul0)), take_tx_data, NULL);
	uart_emul_callback_tx_data_ready_set(DEVICE_DT_GET(DT_PATH(uart_emul1)), take_tx_data, NULL);
	return 0;
}

SYS_INIT(serialport_min_wire, APPLICATION, 0);
