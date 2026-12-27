/*
 * The wire between the two emulated UARTs of emul.overlay: what
 * uart-emul0 sends, uart-emul1 receives, and the other way round.
 *
 * uart-emul moves bytes at once, whatever the baud rate. Modbus RTU is
 * about time on the line (frames are separated by 3.5 characters of
 * silence), so the wire sends each character in the time a real line
 * takes: start bit, data bits, parity bit and stop bits at the baud rate
 * the sending UART is configured to. A k_timer gives the receiving UART
 * each character when it has arrived. The wire keeps a log of bursts
 * (bytes sent without a pause) with their times, which the test reads
 * through modbus_wire_bursts().
 *
 * It is Zephyr code: the Zephyr build of the application compiles it with
 * the application's sources.
 */

#include <zephyr/device.h>
#include <zephyr/drivers/serial/uart_emul.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/init.h>
#include <zephyr/kernel.h>
#include <zephyr/spinlock.h>
#include <zephyr/sys/ring_buffer.h>
#include <string.h>

/* Keep in sync with main.cpp. */
struct modbus_wire_burst {
	int line;          /* 0: uart-emul0 to uart-emul1, 1: the other way */
	uint32_t start_us; /* the first character starts on the line */
	uint32_t end_us;   /* the last character has arrived */
	uint32_t bytes;
};

#define MAX_BURSTS 256

struct line {
	int index;
	const struct device *from;
	const struct device *to;
	struct ring_buf rb;     /* sent, not yet on the line */
	uint8_t rb_buf[1024];
	struct k_timer timer;
	bool busy;          /* characters are on the line */
	uint32_t char_cyc;  /* cycles one character takes */
	uint32_t next_cyc;  /* when the next character has arrived */
	int burst;          /* index of the open burst in s_bursts */
};

static struct k_spinlock s_lock;
static struct line s_lines[2];
static struct modbus_wire_burst s_bursts[MAX_BURSTS];
static int s_burst_count;
static uint32_t s_lost;

static uint32_t now_us(void)
{
	return k_cyc_to_us_floor32(k_cycle_get_32());
}

/* Cycles one character takes, from the sending UART's configuration. */
static uint32_t char_cycles(const struct device *dev)
{
	struct uart_config cfg;
	uint32_t bits = 1 + 8 + 1; /* start, 8 data, 1 stop */

	if (uart_config_get(dev, &cfg) == 0 && cfg.baudrate > 0) {
		bits = 1 + (5 + cfg.data_bits) + (cfg.parity != UART_CFG_PARITY_NONE ? 1 : 0) +
		       (cfg.stop_bits == UART_CFG_STOP_BITS_2 ? 2 : 1);
		return (uint32_t)((uint64_t)sys_clock_hw_cycles_per_sec() * bits / cfg.baudrate);
	}
	return (uint32_t)((uint64_t)sys_clock_hw_cycles_per_sec() * bits / 115200);
}

/* Timer expiry (interrupt context): deliver the characters that have arrived. */
static void line_tick(struct k_timer *timer)
{
	struct line *l = CONTAINER_OF(timer, struct line, timer);
	uint8_t chunk[64];
	uint32_t n = 0;
	uint32_t now = k_cycle_get_32();
	uint32_t wait = 0;
	bool more;

	K_SPINLOCK(&s_lock) {
		while (n < sizeof(chunk) && (int32_t)(now - l->next_cyc) >= 0 &&
		       ring_buf_get(&l->rb, &chunk[n], 1) == 1) {
			n++;
			l->next_cyc += l->char_cyc;
		}
		more = !ring_buf_is_empty(&l->rb);
		if (l->burst >= 0) {
			s_bursts[l->burst].end_us = k_cyc_to_us_floor32(now);
			s_bursts[l->burst].bytes += n;
		}
		if (!more) {
			l->busy = false;
			l->burst = -1;
		} else if ((int32_t)(l->next_cyc - now) > 0) {
			wait = l->next_cyc - now;
		}
	}
	if (n > 0) {
		const uint32_t put = uart_emul_put_rx_data(l->to, chunk, n);

		if (put < n) {
			K_SPINLOCK(&s_lock) {
				s_lost += n - put;
			}
		}
	}
	if (more) {
		k_timer_start(&l->timer, K_CYC(wait > 0 ? wait : 1), K_NO_WAIT);
	}
}

/* The sending UART has bytes: they go on the line. */
static void take_tx_data(const struct device *dev, size_t size, void *user_data)
{
	struct line *l = user_data;
	uint8_t buf[64];
	uint32_t got;

	ARG_UNUSED(size);
	while ((got = uart_emul_get_tx_data(dev, buf, sizeof(buf))) > 0) {
		bool start = false;
		uint32_t char_cyc = 0;

		K_SPINLOCK(&s_lock) {
			s_lost += got - ring_buf_put(&l->rb, buf, got);
			if (!l->busy) {
				l->busy = true;
				l->char_cyc = char_cycles(dev);
				l->next_cyc = k_cycle_get_32() + l->char_cyc;
				if (s_burst_count < MAX_BURSTS) {
					l->burst = s_burst_count++;
					s_bursts[l->burst] = (struct modbus_wire_burst){
						.line = l->index, .start_us = now_us()};
				} else {
					l->burst = -1;
				}
				start = true;
				char_cyc = l->char_cyc;
			}
		}
		if (start) {
			k_timer_start(&l->timer, K_CYC(char_cyc), K_NO_WAIT);
		}
	}
}

/*
 * Copies the bursts logged since the last call into out (at most max) and
 * clears the log. Returns their number. *lost is the number of bytes lost
 * on the wire so far (a full receive buffer).
 */
int modbus_wire_bursts(struct modbus_wire_burst *out, int max, uint32_t *lost)
{
	int n = 0;

	K_SPINLOCK(&s_lock) {
		/* an open burst stays in the log */
		int keep = -1;

		for (int i = 0; i < 2; i++) {
			if (s_lines[i].burst >= 0) {
				keep = keep < 0 ? s_lines[i].burst : MIN(keep, s_lines[i].burst);
			}
		}
		n = MIN(keep >= 0 ? keep : s_burst_count, max);
		memcpy(out, s_bursts, n * sizeof(*out));
		memmove(s_bursts, &s_bursts[n], (s_burst_count - n) * sizeof(*out));
		s_burst_count -= n;
		for (int i = 0; i < 2; i++) {
			if (s_lines[i].burst >= 0) {
				s_lines[i].burst -= n;
			}
		}
		*lost = s_lost;
	}
	return n;
}

static int modbus_min_wire(void)
{
	const struct device *uart0 = DEVICE_DT_GET(DT_PATH(uart_emul0));
	const struct device *uart1 = DEVICE_DT_GET(DT_PATH(uart_emul1));

	for (int i = 0; i < 2; i++) {
		struct line *l = &s_lines[i];

		l->index = i;
		l->from = i == 0 ? uart0 : uart1;
		l->to = i == 0 ? uart1 : uart0;
		l->burst = -1;
		ring_buf_init(&l->rb, sizeof(l->rb_buf), l->rb_buf);
		k_timer_init(&l->timer, line_tick, NULL);
		uart_emul_callback_tx_data_ready_set(l->from, take_tx_data, l);
	}
	return 0;
}

SYS_INIT(modbus_min_wire, APPLICATION, 0);

