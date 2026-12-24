/* SPDX-License-Identifier: BSD-2-Clause
 *
 * AD9361 setup for the modem (1R1T on RX1A / TX1A), on top of the Analog
 * Devices driver. One radio per program. Functions return 0 or a negative
 * error. Stop the modem before anything that changes DATA_CLK: init, rate.
 */
#ifndef RADIO_H
#define RADIO_H

#include <stdint.h>

struct radio_delay { uint8_t clk, data; };      /* 0..15, about 0.3 ns each */

int radio_init(int fd, struct radio_delay rx, struct radio_delay tx);  /* fd: /dev/spectra_modemN */
int radio_set_rate(uint32_t hz);                /* RX and TX */
int radio_get_rate(uint32_t *hz);
int radio_set_bandwidth(uint32_t hz);           /* RX and TX analog filters */
int radio_set_freq(int tx, uint64_t hz);
int radio_get_freq(int tx, uint64_t *hz);
int radio_set_rx_gain(int db);                  /* negative: automatic */
int radio_set_tx_attenuation(uint32_t mdb);     /* 0..89750, muted after init */
int radio_set_delay(int tx, struct radio_delay d);
int radio_loopback(int on);                     /* TX samples straight back to RX, digital */

#endif
