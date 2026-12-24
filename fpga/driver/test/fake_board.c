// SPDX-License-Identifier: GPL-2.0
/*
 * Stands in for /dev/spectra_modem0 when testing modem_radio without a board
 * (linked with --wrap, see radio_sim.sh). The AD9361 is a register file that
 * reports its PLLs locked and calibrations done; packets come back only if
 * the registers describe a working loopback:
 *   FAKE_RX, FAKE_TX  first:last delay position that works
 * The state is printed at the end. Hardware behaviour beyond that is not
 * modelled: this checks the program, not the radio.
 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include "spectra_modem.h"

#define FD 1000
static __u8 a[0x400], pkt[9000];
static int running, reset_n, full, rate_in_run, opened, max_power;
static size_t pkt_len;

static double rate(int tx)
{
	double r = 40e6 * (a[0x44] + (((a[0x41] & 0x1f) << 16) | (a[0x42] << 8) | a[0x43]) / 2088960.0);
	int d = a[0x0a] & 7, f = a[tx ? 2 : 3], h3 = f >> 4 & 3;

	if (!d) return 0;
	r /= 1 << d;
	if (tx && a[0x0a] & 8) r /= 2;
	r /= h3 == 2 ? 3 : h3 == 1 ? 2 : 1;
	if (f & 8) r /= 2;
	if (f & 4) r /= 2;
	if (f & 3) r /= 1 << ((f & 3) - 1);
	return r;
}

static double lo(int t)
{
	int o = t ? 0x271 : 0x231, n = a[o] | (a[o + 1] & 7) << 8;
	int fr = a[o + 2] | a[o + 3] << 8 | (a[o + 4] & 0x7f) << 16;
	int s = t ? a[0x2ac] >> 2 & 3 : (a[0x2ab] & 1) << 1 | (a[0x2ac] >> 7 & 1);
	double ref = 40e6 * (s == 0 ? 1 : s == 1 ? 0.5 : s == 2 ? 0.25 : 2);

	return ref * (n + fr / 8388593.0) / (1 << ((t ? a[5] >> 4 & 15 : a[5] & 15) + 1));
}

static int attenuation(void) { return a[0x73] | (a[0x74] & 1) << 8; }

static int timing_ok(int t)
{
	const char *e = getenv(t ? "FAKE_TX" : "FAKE_RX");
	int lo_ = 0, hi = 0, v = a[t ? 7 : 6], p = (v & 15) - (v >> 4);

	sscanf(e ? e : "-4:6", "%d:%d", &lo_, &hi);
	return p >= lo_ && p <= hi;
}

static int link_ok(void)
{
	return running && reset_n && (a[0x3f5] & 1) && timing_ok(0) && timing_ok(1) &&
	       a[3] >> 6 == 1 && a[2] >> 6 == 1 && !(a[0x10] & 4) &&      /* 1R1T on RX1 / TX1 */
	       a[0x17] == 0x0a && rate(0) > 5e5 && rate(0) < 40.01e6 &&
	       rate(0) / rate(1) > 0.999 && rate(0) / rate(1) < 1.001;
}

static void reset_chip(void) { memset(a, 0, sizeof(a)); a[0x37] = 0x0a; }

static void spi(struct modem_spi *s)
{
	int r = s->reg, d = s->value;

	if (!reset_n) { s->value = 0; return; }
	if (s->write) {
		if (r == 0) { if (d & 0x81) reset_chip(); return; }
		if (running && (r == 0x0a || (r >= 0x41 && r <= 0x44))) rate_in_run = 1;
		if (r != 0x37) a[r] = d;
		if (r == 0x14) { if (d & 0x20) a[0x17] = 0x0a; else if (d & 5) a[0x17] = 5; }
		if (r == 0x16) a[0x16] = 0;
		/* transmitting (FDD) with this much attenuation */
		if (a[0x17] == 0x0a && attenuation() < max_power) max_power = attenuation();
		return;
	}
	d = a[r];
	if (r == 0x17) d = d ? d : 5;
	if (r == 0x5e) d |= 0x80;
	if (r == 0x247 || r == 0x287) d |= 2;
	if (r == 0x244 || r == 0x284) d |= 0xa0;
	if (r == 0xa7 || r == 0xa8) d = 3;
	if (r == 0x2b0) d = a[0x109];
	if (r == 0x2b5) d = a[0x10c];
	if (!d && (r == 0x1eb || r == 0x1ec)) d = 0x20;
	if (!d && r == 0x1e6) d = 1;
	s->value = d;
}

int __real_open(const char *, int, ...);
int __wrap_open(const char *p, int f, ...)
{
	if (strncmp(p, "/dev/spectra_modem", 18)) return __real_open(p, f);
	if (getenv("FAKE_NONE")) { errno = ENOENT; return -1; }
	opened = 1; max_power = 999; reset_n = 1; reset_chip();
	return FD;
}

int __wrap_ioctl(int fd, unsigned long c, ...)
{
	va_list v; void *p;

	va_start(v, c); p = va_arg(v, void *); va_end(v);
	if (fd != FD) abort();
	if (c == MODEM_START) { if (getenv("FAKE_BUSY")) { errno = EBUSY; return -1; } running = 1; full = 0; }
	else if (c == MODEM_STOP) running = 0;
	else if (c == MODEM_RFIC) { reset_n = *(__u32 *)p & 1; if (!reset_n) reset_chip(); }
	else if (c == MODEM_SPI) {
		if (getenv("FAKE_NO_CHIP")) ((struct modem_spi *)p)->value = 0xff; else spi(p);
	} else abort();
	return 0;
}

ssize_t __real_write(int, const void *, size_t);
ssize_t __wrap_write(int fd, const void *d, size_t n)
{
	if (fd != FD) return __real_write(fd, d, n);
	if (!running || n > sizeof(pkt)) abort();
	if (link_ok()) {
		memcpy(pkt, d, n); pkt_len = n; full = 1;
		pkt[0] = 0x52; pkt[5] |= 0x30;
	}
	return n;
}

ssize_t __real_read(int, void *, size_t);
ssize_t __wrap_read(int fd, void *d, size_t n)
{
	if (fd != FD) return __real_read(fd, d, n);
	if (!full || n < pkt_len) abort();
	memcpy(d, pkt, pkt_len); full = 0;
	return pkt_len;
}

int __wrap_poll(struct pollfd *p, nfds_t n, int ms)
{
	(void)n; (void)ms;
	p->revents = full ? POLLIN : 0;
	return full;
}

__attribute__((destructor)) static void state(void)
{
	if (!opened) return;
	printf("chip: rate %.0f %.0f lo %.0f %.0f delay %02x %02x att %d loop %d state %x agc %d gain %d "
	       "loudest %d running %d rate_in_run %d\n",
	       rate(0), rate(1), lo(0), lo(1), a[6], a[7], attenuation(), a[0x3f5] & 1, a[0x17], a[0xfa] & 3,
	       a[0x109], max_power, running, rate_in_run);
}
