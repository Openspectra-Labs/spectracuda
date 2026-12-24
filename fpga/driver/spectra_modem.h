/* SPDX-License-Identifier: GPL-2.0 WITH Linux-syscall-note
 *
 * Spectra OFDM modem: interface of /dev/spectra_modemN, for programs and driver.
 *
 * write() sends one packet, read() returns one: struct modem_hdr + payload.
 * MODEM_START has to come first, after the AD9361 has been set up (the modem
 * runs on its DATA_CLK). Closing the file stops the modem; packets still
 * waiting are lost.
 */
#ifndef SPECTRA_MODEM_H
#define SPECTRA_MODEM_H

#include <linux/ioctl.h>
#include <linux/types.h>

#define MODEM_TX_MAGIC    0x4D54
#define MODEM_RX_MAGIC    0x4D52
#define MODEM_MAX_PAYLOAD 8191

/* As in rtl/host/host_tx.v and host_rx.v, little endian. */
struct modem_hdr {
	__le16 magic;           /* MODEM_TX_MAGIC to write(), MODEM_RX_MAGIC from read() */
	__le16 len;             /* payload bytes, 1..MODEM_MAX_PAYLOAD */
	__u8   mod;             /* 1 QPSK, 2 16-QAM, 3 64-QAM */
	__u8   flags;           /* [1:0] DMRS code; from read() also MODEM_RX_... */
	__le16 seq;             /* from read(): frame counter, a gap = lost frames */
	__u8   user[6];         /* sent in the frame header */
	__le16 zero;
};
#define MODEM_RX_CRC_OK 0x10    /* payload is good */
#define MODEM_RX_RS_OK  0x20

struct modem_status {
	__u16 tx_sent, tx_bad;          /* wrap around; cleared by MODEM_START */
	__u16 rx_frames, rx_dropped;
	__u16 flags;                    /* error bits, see rtl/top/modem_host_top.v */
	__u8  running;
	__u8  rfic_status;              /* bit 0: AD9361 BBPLL locked */
};

struct modem_spi {
	__u16 reg;                      /* AD9361 register, 0..0x3ff */
	__u8  value;
	__u8  write;
};

#define MODEM_RFIC_RST_N  0x01
#define MODEM_RFIC_ENABLE 0x02
#define MODEM_RFIC_TXNRX  0x10

#define MODEM_START   _IO('M', 0)       /* start, or restart from scratch */
#define MODEM_STOP    _IO('M', 1)
#define MODEM_STATUS  _IOR('M', 2, struct modem_status)
#define MODEM_SPI     _IOWR('M', 3, struct modem_spi)
#define MODEM_RFIC    _IOW('M', 4, __u32)       /* AD9361 pins: MODEM_RFIC_... */

#endif
