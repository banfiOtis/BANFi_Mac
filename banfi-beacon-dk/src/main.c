/*
 * BANFi Beacon DK - nRF5340 DK iBeacon broadcaster controlled over USB serial.
 *
 * Serial protocol (115200 8N1, one command per line):
 *   B <uuid32hex> <major> <minor>   start/update iBeacon advertising -> OK
 *   S                               stop advertising                 -> OK
 *   P                               ping                             -> PONG
 *
 * The advertisement is a standard iBeacon manufacturer-data payload:
 *   4C 00 02 15 <uuid 16 bytes> <major BE> <minor BE> C5 (measured power -59)
 * matching what iOS CLBeaconRegion.peripheralData produces.
 */

#include <zephyr/kernel.h>
#include <zephyr/device.h>
#include <zephyr/drivers/uart.h>
#include <zephyr/bluetooth/bluetooth.h>
#include <zephyr/bluetooth/hci.h>
#include <zephyr/drivers/gpio.h>
#include <string.h>
#include <stdlib.h>
#include <ctype.h>

static const struct device *const uart_dev = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));

static uint8_t mfr_data[25] = {
	0x4C, 0x00, /* Apple company ID, little endian */
	0x02, 0x15, /* iBeacon type + length */
	/* 16-byte UUID filled in at runtime */
	0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
	0x00, 0x00, /* major, big endian */
	0x00, 0x00, /* minor, big endian */
	0xC5        /* measured power -59 dBm */
};

static const struct bt_data ad[] = {
	BT_DATA_BYTES(BT_DATA_FLAGS, BT_LE_AD_NO_BREDR),
	BT_DATA(BT_DATA_MANUFACTURER_DATA, mfr_data, sizeof(mfr_data)),
};

/* Test packet: non-iBeacon manufacturer data so Apple central scan can see it.
 * FF FF = test company ID, then ASCII "banfi-test". */
static const uint8_t test_data[] = {
	0xFF, 0xFF, 'b', 'a', 'n', 'f', 'i', '-', 't', 'e', 's', 't'
};

static const struct bt_data ad_test[] = {
	BT_DATA_BYTES(BT_DATA_FLAGS, BT_LE_AD_NO_BREDR),
	BT_DATA(BT_DATA_NAME_COMPLETE, "BANFiDK", 7),
	BT_DATA(BT_DATA_MANUFACTURER_DATA, test_data, sizeof(test_data)),
};

static const struct gpio_dt_spec led = GPIO_DT_SPEC_GET(DT_ALIAS(led0), gpios);

static bool advertising;

static void uart_write_str(const char *s)
{
	while (*s) {
		uart_poll_out(uart_dev, *s++);
	}
}

static int hex_val(char c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

static int start_beacon(const char *uuid_hex, long major, long minor)
{
	if (strlen(uuid_hex) != 32) {
		return -EINVAL;
	}
	for (int i = 0; i < 16; i++) {
		int hi = hex_val(uuid_hex[2 * i]);
		int lo = hex_val(uuid_hex[2 * i + 1]);
		if (hi < 0 || lo < 0) {
			return -EINVAL;
		}
		mfr_data[4 + i] = (uint8_t)((hi << 4) | lo);
	}
	mfr_data[20] = (uint8_t)((major >> 8) & 0xFF);
	mfr_data[21] = (uint8_t)(major & 0xFF);
	mfr_data[22] = (uint8_t)((minor >> 8) & 0xFF);
	mfr_data[23] = (uint8_t)(minor & 0xFF);

	if (advertising) {
		return bt_le_adv_update_data(ad, ARRAY_SIZE(ad), NULL, 0);
	}

	struct bt_le_adv_param param = BT_LE_ADV_PARAM_INIT(
		BT_LE_ADV_OPT_NONE,
		BT_GAP_ADV_FAST_INT_MIN_2, BT_GAP_ADV_FAST_INT_MAX_2,
		NULL);

	int err = bt_le_adv_start(&param, ad, ARRAY_SIZE(ad), NULL, 0);
	if (err == 0) {
		advertising = true;
		gpio_pin_set_dt(&led, 1);
	}
	return err;
}

static int start_test(void)
{
	if (advertising) {
		return bt_le_adv_update_data(ad_test, ARRAY_SIZE(ad_test), NULL, 0);
	}
	struct bt_le_adv_param param = BT_LE_ADV_PARAM_INIT(
		BT_LE_ADV_OPT_NONE,
		BT_GAP_ADV_FAST_INT_MIN_2, BT_GAP_ADV_FAST_INT_MAX_2,
		NULL);
	int err = bt_le_adv_start(&param, ad_test, ARRAY_SIZE(ad_test), NULL, 0);
	if (err == 0) {
		advertising = true;
		gpio_pin_set_dt(&led, 1);
	}
	return err;
}

static int stop_beacon(void)
{
	if (!advertising) {
		return 0;
	}
	int err = bt_le_adv_stop();
	if (err == 0) {
		advertising = false;
		gpio_pin_set_dt(&led, 0);
	}
	return err;
}

static void handle_line(char *line)
{
	/* Trim trailing CR/LF/spaces */
	size_t len = strlen(line);
	while (len > 0 && isspace((unsigned char)line[len - 1])) {
		line[--len] = '\0';
	}
	if (len == 0) {
		return;
	}

	if (line[0] == 'P' && len == 1) {
		uart_write_str("PONG\r\n");
		return;
	}
	if (line[0] == 'T' && len == 1) {
		uart_write_str(start_test() == 0 ? "OK\r\n" : "ERR\r\n");
		return;
	}
	if (line[0] == 'S' && len == 1) {
		uart_write_str(stop_beacon() == 0 ? "OK\r\n" : "ERR\r\n");
		return;
	}
	if (line[0] == 'B' && line[1] == ' ') {
		char uuid_hex[33];
		long major = 0, minor = 0;
		char *save = NULL;
		char *tok = strtok_r(line + 2, " ", &save);
		if (tok == NULL || strlen(tok) != 32) {
			uart_write_str("ERR\r\n");
			return;
		}
		strncpy(uuid_hex, tok, sizeof(uuid_hex) - 1);
		uuid_hex[sizeof(uuid_hex) - 1] = '\0';
		tok = strtok_r(NULL, " ", &save);
		if (tok) major = strtol(tok, NULL, 0);
		tok = strtok_r(NULL, " ", &save);
		if (tok) minor = strtol(tok, NULL, 0);
		uart_write_str(start_beacon(uuid_hex, major, minor) == 0 ? "OK\r\n" : "ERR\r\n");
		return;
	}
	uart_write_str("ERR\r\n");
}

#define LINE_BUF_SIZE 96
static char line_buf[LINE_BUF_SIZE];
static size_t line_pos;
static struct k_work line_work;
static char pending_line[LINE_BUF_SIZE];

static void line_work_handler(struct k_work *work)
{
	ARG_UNUSED(work);
	handle_line(pending_line);
}

static void uart_isr(const struct device *dev, void *user_data)
{
	ARG_UNUSED(user_data);
	uint8_t c;

	if (!uart_irq_update(dev)) {
		return;
	}
	while (uart_irq_rx_ready(dev)) {
		if (uart_fifo_read(dev, &c, 1) != 1) {
			break;
		}
		if (c == '\n' || c == '\r') {
			if (line_pos > 0) {
				line_buf[line_pos] = '\0';
				strncpy(pending_line, line_buf, sizeof(pending_line) - 1);
				pending_line[sizeof(pending_line) - 1] = '\0';
				line_pos = 0;
				k_work_submit(&line_work);
			}
		} else if (line_pos < LINE_BUF_SIZE - 1) {
			line_buf[line_pos++] = (char)c;
		}
	}
}

int main(void)
{
	int err = bt_enable(NULL);
	if (err) {
		printk("Bluetooth init failed (err %d)\n", err);
		return 0;
	}

	gpio_pin_configure_dt(&led, GPIO_OUTPUT_INACTIVE);
	k_work_init(&line_work, line_work_handler);
	uart_irq_callback_user_data_set(uart_dev, uart_isr, NULL);
	uart_irq_rx_enable(uart_dev);

	printk("BANFi Beacon DK ready\n");
	uart_write_str("READY\r\n");
	return 0;
}
