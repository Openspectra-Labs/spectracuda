// SPDX-License-Identifier: BSD-2-Clause
/*
 * Sets up the AD9361 for the modem: run it once after power-up, and again to
 * change something. The radio keeps its settings after the program ends.
 *
 *   modem_radio --rate 10e6 --freq 2.4e9 --rx-gain 30 --tx-att 20
 *
 * The clock-to-data timing between FPGA and AD9361 is found by sending
 * packets through the AD9361's digital loopback. Nothing is transmitted
 * during that, or at all unless --tx-att is given.
 */
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <math.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include "radio.h"
#include "spectra_modem.h"

#define TUNE_RATE 40000000      /* the modem's fastest: the least timing margin */
#define RATE_MIN  521e3
#define RATE_MAX  40e6

static int fd;

static void check(int rc, const char *what)
{
	if (!rc)
		return;
	fprintf(stderr, "%s: %s\n", what, strerror(-rc));
	exit(1);
}

/*
 * Send n packets, 64-QAM, which needs the cleanest samples. Returns how many
 * came back right. The modem runs only during the test.
 */
static int packets_ok(int n)
{
	static struct {
		struct modem_hdr h;
		unsigned char data[MODEM_MAX_PAYLOAD];
	} __attribute__((packed)) tx, rx;
	const int len = 600;
	int i, k, good = 0;

	if (ioctl(fd, MODEM_START))
		check(-errno, "can't start the modem");
	for (k = 0; k < n; k++) {
		struct pollfd p = { fd, POLLIN, 0 };

		memset(&tx.h, 0, sizeof(tx.h));
		tx.h.magic = htole16(MODEM_TX_MAGIC);
		tx.h.len = htole16(len);
		tx.h.mod = 3;
		tx.h.user[0] = k;
		for (i = 0; i < len; i++)
			tx.data[i] = rand();
		if (write(fd, &tx, sizeof(tx.h) + len) < 0)
			check(-errno, "can't send a packet");
		/* Under 1 ms at the tuning rate, about 10 ms at the slowest. */
		if (poll(&p, 1, n > 5 ? 100 : 10) <= 0)
			break;
		if (read(fd, &rx, sizeof(rx)) != (ssize_t)sizeof(rx.h) + len ||
		    !(rx.h.flags & MODEM_RX_CRC_OK) || rx.h.user[0] != k ||
		    memcmp(rx.data, tx.data, len))
			break;
		good++;
	}
	ioctl(fd, MODEM_STOP);
	return good;
}

/* Position p, -15..15: data delayed by p steps, or the clock by -p. */
static struct radio_delay delay(int p)
{
	struct radio_delay d = { p < 0 ? -p : 0, p > 0 ? p : 0 };

	return d;
}

static int works(int rx, int tx)
{
	check(radio_set_delay(0, delay(rx)), "setting the RX delay");
	check(radio_set_delay(1, delay(tx)), "setting the TX delay");
	return packets_ok(3) == 3;
}

/* Middle of the longest run of positions that work, the other side fixed. */
static int middle(int sweep_tx, int other, int *length)
{
	int p, run = 0, best = 0;

	*length = 0;
	for (p = -15; p <= 16; p++) {
		if (p <= 15 && (sweep_tx ? works(other, p) : works(p, other))) {
			run++;
			continue;
		}
		if (run > *length) {
			*length = run;
			best = p - 1 - (run - 1) / 2;
		}
		run = 0;
	}
	return best;
}

/*
 * A packet needs both directions, so first look for any pair that works, the
 * usual one first, then centre one after the other.
 */
static int tune(int *rx, int *tx, int *rx_len, int *tx_len)
{
	int i, j, found = works(*rx, *tx);

	for (i = 0; i < 11 && !found; i++)
		for (j = 0; j < 11 && !found; j++) {
			/* 0, 3, -3, 6, -6, ... */
			*rx = (i + 1) / 2 * (i % 2 ? 3 : -3);
			*tx = (j + 1) / 2 * (j % 2 ? 3 : -3);
			found = works(*rx, *tx);
		}
	if (!found)
		return 0;
	i = middle(0, *tx, rx_len);
	if (*rx_len)
		*rx = i;
	i = middle(1, *rx, tx_len);
	if (*tx_len)
		*tx = i;
	return *rx_len && *tx_len && works(*rx, *tx);
}

static double number(const char *s, double lo, double hi, const char *what)
{
	char *end;
	double v = strtod(s, &end);

	if (end == s || *end || !(v >= lo && v <= hi)) {
		fprintf(stderr, "%s must be a number from %g to %g\n", what, lo, hi);
		exit(2);
	}
	return v;
}

static void usage(void)
{
	fprintf(stderr,
		"usage: modem_radio [options]\n"
		"  --rate HZ        sample rate, 0.521e6 to 40e6 (default 10e6)\n"
		"  --bandwidth HZ   analog filters (default: the sample rate)\n"
		"  --freq HZ        RX and TX frequency, 70e6 to 6e9 (default 2.4e9)\n"
		"  --tx-freq HZ     TX frequency, if different\n"
		"  --rx-gain DB     0 to 76, or auto (default 30)\n"
		"  --tx-att DB      TX attenuation, 0 (full power) to 89.75; without it TX is muted\n"
		"  --loopback       leave the digital loopback on, for \"modem_test loop\"\n"
		"  --device PATH    default /dev/spectra_modem0\n");
	exit(2);
}

int main(int argc, char **argv)
{
	static const struct option opts[] = {
		{ "rate", 1, 0, 'r' }, { "bandwidth", 1, 0, 'b' }, { "freq", 1, 0, 'f' },
		{ "tx-freq", 1, 0, 't' }, { "rx-gain", 1, 0, 'g' }, { "tx-att", 1, 0, 'a' },
		{ "loopback", 0, 0, 'l' }, { "device", 1, 0, 'd' }, { "help", 0, 0, 'h' }, { 0 }
	};
	double rate = 10e6, bw = 0, freq = 2.4e9, tx_freq = 0, att = -1;
	int gain = 30, loopback = 0, rx = 1, tx = 5, rx_len = 0, tx_len = 0, tuned, n, c;
	const char *dev = "/dev/spectra_modem0";
	uint64_t f_rx = 0, f_tx = 0;
	uint32_t real_rate = 0;

	while ((c = getopt_long(argc, argv, "", opts, NULL)) != -1) {
		switch (c) {
		case 'r': rate = number(optarg, RATE_MIN, RATE_MAX, "--rate"); break;
		case 'b': bw = number(optarg, 200e3, 56e6, "--bandwidth"); break;
		case 'f': freq = number(optarg, 70e6, 6e9, "--freq"); break;
		case 't': tx_freq = number(optarg, 70e6, 6e9, "--tx-freq"); break;
		case 'g': gain = strcmp(optarg, "auto") ? (int)number(optarg, 0, 76, "--rx-gain") : -1; break;
		case 'a': att = number(optarg, 0, 89.75, "--tx-att"); break;
		case 'l': loopback = 1; break;
		case 'd': dev = optarg; break;
		default: usage();
		}
	}
	if (optind != argc)
		usage();
	if (!tx_freq)
		tx_freq = freq;
	if (!bw)
		bw = rate < 200e3 ? 200e3 : rate;

	fd = open(dev, O_RDWR);
	if (fd < 0)
		check(-errno, dev);
	/* Owning the modem now makes sure nobody uses it meanwhile. */
	if (ioctl(fd, MODEM_START))
		check(-errno, "can't get the modem");
	ioctl(fd, MODEM_STOP);

	check(radio_init(fd, delay(rx), delay(tx)), "AD9361 setup");
	check(radio_set_rate(TUNE_RATE), "setting the sample rate");
	check(radio_loopback(1), "loopback");
	tuned = tune(&rx, &tx, &rx_len, &tx_len);
	if (!tuned) {
		fprintf(stderr, "FAIL: no timing works between FPGA and AD9361, no packet came back\n");
		return 1;
	}
	printf("interface timing: RX clock %d data %d (%d settings work), TX clock %d data %d (%d work)\n",
	       delay(rx).clk, delay(rx).data, rx_len, delay(tx).clk, delay(tx).data, tx_len);
	if (rx_len < 4 || tx_len < 4)
		fprintf(stderr, "warning: that is little margin\n");

	check(radio_set_rate((uint32_t)lround(rate)), "setting the sample rate");
	check(radio_set_bandwidth((uint32_t)lround(bw)), "setting the bandwidth");
	check(radio_set_freq(0, (uint64_t)llround(freq)), "setting the RX frequency");
	check(radio_set_freq(1, (uint64_t)llround(tx_freq)), "setting the TX frequency");
	check(radio_set_rx_gain(gain), "setting the RX gain");
	n = packets_ok(20);
	if (n != 20) {
		fprintf(stderr, "FAIL: at %.3f MSPS only %d of 20 test packets came back\n", rate / 1e6, n);
		return 1;
	}
	check(radio_loopback(loopback), "loopback");
	if (att >= 0)
		check(radio_set_tx_attenuation((uint32_t)lround(att * 4) * 250), "setting the TX power");

	check(radio_get_rate(&real_rate), "reading the sample rate");
	check(radio_get_freq(0, &f_rx), "reading the RX frequency");
	check(radio_get_freq(1, &f_tx), "reading the TX frequency");
	printf("ready: %.6f MSPS, RX %.6f MHz, TX %.6f MHz, ", real_rate / 1e6, f_rx / 1e6, f_tx / 1e6);
	if (gain < 0) printf("RX gain auto, "); else printf("RX gain %d dB, ", gain);
	if (att < 0) printf("TX muted"); else printf("TX attenuation %.2f dB", lround(att * 4) / 4.0);
	printf("%s\n", loopback ? ", LOOPBACK ON" : "");
	return 0;
}
