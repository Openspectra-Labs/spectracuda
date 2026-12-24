// SPDX-License-Identifier: BSD-2-Clause
/* AD9361 setup for the modem, see radio.h. From the IQ streamer's radio.c. */
#include "radio.h"

#include <errno.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include "spectra_modem.h"
#include "libm2sdr/m2sdr_config.h"      /* AD9361 defaults and FIR filters (LiteX-M2SDR) */

#define TCXO_HZ           40000000      /* this board's clock */
#define FIR_BELOW_HZ       2500000      /* the ADC can't run slowly enough without the FIR */
#define TX_MUTED             89750

static struct ad9361_rf_phy *phy;
static int spi_fd = -1;
static int spi_error;                   /* the AD9361 driver ignores most of them */

static int result(int rc)
{
	if (spi_error)
		return spi_error;
	return rc < 0 ? rc : 0;
}

/* ---- called by the AD9361 driver ---- */

static int spi(uint16_t reg, uint8_t *value, int write)
{
	struct modem_spi s = { .reg = reg, .value = *value, .write = write };

	if (ioctl(spi_fd, MODEM_SPI, &s) < 0) {
		if (!spi_error)
			spi_error = -errno;
		return -1;
	}
	*value = s.value;
	return 0;
}

int spi_write_then_read(struct spi_device *dev, const unsigned char *tx, unsigned n_tx,
			unsigned char *rx, unsigned n_rx)
{
	uint16_t reg = (tx[0] & 0x03) << 8 | tx[1];
	uint8_t v;
	unsigned i;

	(void)dev;
	if (n_tx == 3 && n_rx == 0) {
		v = tx[2];
		return spi(reg, &v, 1);
	}
	if (n_tx != 2)
		return -1;
	for (i = 0; i < n_rx; i++) {            /* the address counts down */
		rx[i] = 0;
		if (spi(reg - i, &rx[i], 0))
			return -1;
	}
	return 0;
}

void udelay(unsigned long us) { usleep(us); }
void mdelay(unsigned long ms) { usleep(ms * 1000); }
unsigned long msleep_interruptible(unsigned int ms) { usleep(ms * 1000); return 0; }
bool gpio_is_valid(int n) { (void)n; return false; }    /* reset is done below */
void gpio_set_value(unsigned n, int v) { (void)n; (void)v; }

/* ---- interface ---- */

int radio_init(int fd, struct radio_delay rx, struct radio_delay tx)
{
	AD9361_InitParam p = default_init_param;
	uint32_t pins = MODEM_RFIC_ENABLE;
	uint8_t id = 0;

	spi_fd = fd;
	spi_error = 0;
	if (ioctl(fd, MODEM_RFIC, &pins) < 0)
		return -errno;
	usleep(2000);
	pins |= MODEM_RFIC_RST_N;
	if (ioctl(fd, MODEM_RFIC, &pins) < 0)
		return -errno;
	usleep(5000);
	if (spi(REG_PRODUCT_ID, &id, 0) || (id & 0xf8) != 0x08)
		return result(-ENODEV);

	p.reference_clk_rate            = TCXO_HZ;
	p.two_rx_two_tx_mode_enable     = 0;
	p.two_t_two_r_timing_enable     = 0;
	p.one_rx_one_tx_mode_use_rx_num = 1;
	p.one_rx_one_tx_mode_use_tx_num = 1;
	p.tx_attenuation_mdB            = TX_MUTED;
	p.rx_data_clock_delay           = rx.clk;
	p.rx_data_delay                 = rx.data;
	p.tx_fb_clock_delay             = tx.clk;
	p.tx_data_delay                 = tx.data;
	return result(ad9361_init(&phy, &p, 1));
}

int radio_set_rate(uint32_t hz)
{
	const int fir = hz < FIR_BELOW_HZ;
	int rc;

	/* Switch the filters at a rate that works both with and without them. */
	if (fir == phy->bypass_rx_fir) {
		rc = ad9361_set_tx_sampling_freq(phy, FIR_BELOW_HZ);
		if (rc >= 0 && fir) {
			AD9361_RXFIRConfig f = rx_fir_config_dec4;

			f.rx_gain = -12;        /* unity gain with these coefficients */
			rc = ad9361_set_rx_fir_config(phy, f);
			if (rc >= 0)
				rc = ad9361_set_tx_fir_config(phy, tx_fir_config_int4);
		}
		if (rc >= 0)
			rc = ad9361_set_trx_fir_en_dis(phy, fir);
		if (rc < 0)
			return result(rc);
	}
	return result(ad9361_set_tx_sampling_freq(phy, hz));    /* sets RX too */
}

int radio_get_rate(uint32_t *hz)
{
	return result(ad9361_get_rx_sampling_freq(phy, hz));
}

int radio_set_bandwidth(uint32_t hz)
{
	int rc = ad9361_set_rx_rf_bandwidth(phy, hz);

	return result(rc < 0 ? rc : ad9361_set_tx_rf_bandwidth(phy, hz));
}

int radio_set_freq(int tx, uint64_t hz)
{
	return result(tx ? ad9361_set_tx_lo_freq(phy, hz) : ad9361_set_rx_lo_freq(phy, hz));
}

int radio_get_freq(int tx, uint64_t *hz)
{
	return result(tx ? ad9361_get_tx_lo_freq(phy, hz) : ad9361_get_rx_lo_freq(phy, hz));
}

int radio_set_rx_gain(int db)
{
	int rc = ad9361_set_rx_gain_control_mode(phy, 0, db < 0 ? RF_GAIN_SLOWATTACK_AGC : RF_GAIN_MGC);

	return result(rc < 0 || db < 0 ? rc : ad9361_set_rx_rf_gain(phy, 0, db));
}

int radio_set_tx_attenuation(uint32_t mdb)
{
	return result(ad9361_set_tx_attenuation(phy, 0, mdb));
}

int radio_set_delay(int tx, struct radio_delay d)
{
	int rc;

	ad9361_ensm_force_state(phy, ENSM_STATE_ALERT);
	rc = ad9361_spi_write(phy->spi, tx ? REG_TX_CLOCK_DATA_DELAY : REG_RX_CLOCK_DATA_DELAY,
			      tx ? FB_CLK_DELAY(d.clk) | TX_DATA_DELAY(d.data)
				 : DATA_CLK_DELAY(d.clk) | RX_DATA_DELAY(d.data));
	ad9361_ensm_force_state(phy, ENSM_STATE_FDD);
	return result(rc);
}

int radio_loopback(int on)
{
	return result(ad9361_bist_loopback(phy, on ? 1 : 0));
}
