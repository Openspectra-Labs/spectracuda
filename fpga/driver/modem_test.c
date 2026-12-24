// SPDX-License-Identifier: GPL-2.0
/*
 * Test program for /dev/spectra_modem0.
 *
 *   modem_test status           counters, error flags, AD9361 lock
 *   modem_test spi              read the AD9361's product ID (tests PCIe + SPI)
 *   modem_test loop [n] [mod]   send n packets, check those that come back.
 *                               Needs the AD9361 set up and in loopback.
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

#include "spectra_modem.h"

struct packet {
	struct modem_hdr h;
	uint8_t data[MODEM_MAX_PAYLOAD];
} __attribute__((packed));

static void die(const char *what)
{
	perror(what);
	exit(1);
}

static double now(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec + t.tv_nsec * 1e-9;
}

static void print_status(int fd)
{
	struct modem_status s;

	if (ioctl(fd, MODEM_STATUS, &s))
		die("status");
	printf("TX: %u sent, %u bad   RX: %u frames, %u dropped   flags 0x%04x   AD9361 %s\n",
	       s.tx_sent, s.tx_bad, s.rx_frames, s.rx_dropped, s.flags,
	       s.rfic_status & 1 ? "locked" : "not locked");
}

/* Length and contents of packet n follow from n, so any packet can be checked. */
static unsigned int fill(uint32_t n, uint8_t *d)
{
	uint32_t x = n * 2654435761u + 1;
	unsigned int i, len = n % 8 == 0 ? MODEM_MAX_PAYLOAD : 1 + (x >> 16) % 1500;

	for (i = 0; i < len; i++) {
		x ^= x << 13; x ^= x >> 17; x ^= x << 5;
		d[i] = x;
	}
	return len;
}

static int loop(int fd, uint32_t count, int mod)
{
	static struct packet p;
	static uint8_t want[MODEM_MAX_PAYLOAD];
	uint32_t sent = 0, good = 0, bad = 0, crc = 0, n;
	double start, last, bytes = 0;

	if (ioctl(fd, MODEM_START))
		die("start");
	start = last = now();
	/* Stop when everything is back, or one second after the last packet. */
	while (good + bad + crc < count && now() - last < 1.0) {
		struct pollfd pf = { fd, POLLIN, 0 };

		if (sent < count && sent - (good + bad + crc) < 16)
			pf.events |= POLLOUT;
		if (poll(&pf, 1, 100) < 0)
			die("poll");
		if (pf.revents & (POLLERR | POLLHUP)) {
			fprintf(stderr, "the modem stopped\n");
			return 1;
		}
		if (pf.revents & POLLOUT) {
			unsigned int len;

			memset(&p.h, 0, sizeof(p.h));
			len = fill(sent, p.data);
			p.h.magic = htole16(MODEM_TX_MAGIC);
			p.h.len = htole16(len);
			p.h.mod = mod;
			memcpy(p.h.user, &sent, 4);
			if (write(fd, &p, sizeof(p.h) + len) < 0)
				die("write");
			sent++;
			last = now();
		}
		if (pf.revents & POLLIN) {
			ssize_t r = read(fd, &p, sizeof(p));

			if (r < 0)
				die("read");
			last = now();
			memcpy(&n, p.h.user, 4);
			if (!(p.h.flags & MODEM_RX_CRC_OK)) {
				crc++;
			} else if (n < count && fill(n, want) == le16toh(p.h.len) &&
				   !memcmp(want, p.data, le16toh(p.h.len))) {
				good++;
				bytes += le16toh(p.h.len);
			} else {
				bad++;
			}
		}
	}
	printf("%s: %u sent, %u good, %u CRC errors, %u wrong, %u missing, %.1f Mbit/s\n",
	       good == count ? "PASS" : "FAIL", sent, good, crc, bad,
	       sent - good - crc - bad, bytes * 8e-6 / (last - start));
	print_status(fd);
	return good != count;
}

int main(int argc, char **argv)
{
	const char *cmd = argc > 1 ? argv[1] : "";
	int fd = open("/dev/spectra_modem0", O_RDWR);

	if (fd < 0)
		die("/dev/spectra_modem0");
	if (!strcmp(cmd, "status")) {
		print_status(fd);
	} else if (!strcmp(cmd, "spi")) {
		struct modem_spi s = { .reg = 0x037 };

		if (ioctl(fd, MODEM_SPI, &s))
			die("spi");
		printf("AD9361 register 0x037 = 0x%02x, %s\n", s.value,
		       (s.value & 0xf8) == 0x08 ? "ok" : "WRONG (expected 0x08..0x0f)");
		return (s.value & 0xf8) != 0x08;
	} else if (!strcmp(cmd, "loop")) {
		int count = argc > 2 ? atoi(argv[2]) : 100;
		int mod = argc > 3 ? atoi(argv[3]) : 1;

		if (count < 1 || mod < 1 || mod > 3) {
			fprintf(stderr, "loop [packets] [1 QPSK, 2 16-QAM, 3 64-QAM]\n");
			return 2;
		}
		return loop(fd, count, mod);
	} else {
		fprintf(stderr, "usage: modem_test status | spi | loop [packets] [mod]\n");
		return 2;
	}
	return 0;
}
