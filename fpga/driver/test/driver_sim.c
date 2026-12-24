// SPDX-License-Identifier: GPL-2.0
/*
 * Runs modem.c as a normal program against a model of the FPGA: the kernel
 * functions it needs are replaced by the few lines below. "make test".
 *
 * The model follows LitePCIe's DMA as checked by soc/test_dma_packets.py. Its
 * modem returns every packet it is given. Single-threaded: interrupts come
 * from model_tick(), so this tests the logic, not the locking between CPUs.
 */
#define _GNU_SOURCE
#include <assert.h>
#include <endian.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <linux/ioctl.h>
#include <linux/types.h>

/* ---- the kernel ---- */
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32;
typedef uint64_t dma_addr_t;
typedef unsigned int __poll_t;
typedef int irqreturn_t;
#define __iomem
#define __user
#define ERESTARTSYS 512
#define IRQ_HANDLED 1
#define BIT(n) (1u << (n))
#define ALIGN(x, a) (((x) + (a) - 1) / (a) * (a))
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define lower_32_bits(x) ((u32)(x))
#define le16_to_cpu le16toh
#define dma_rmb() ((void)0)
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define EPOLLIN POLLIN
#define EPOLLOUT POLLOUT
#define EPOLLRDNORM 0
#define EPOLLWRNORM 0
#define EPOLLERR POLLERR
#define EPOLLHUP POLLHUP
#define GFP_KERNEL 0
#define PCI_IRQ_MSI 0
#define MISC_DYNAMIC_MINOR 255
#define THIS_MODULE NULL
#define DMA_BIT_MASK(n) 0
#define PCI_DEVICE(v, d) .vendor = v, .device = d
#define MODULE_DEVICE_TABLE(a, b)
#define MODULE_DESCRIPTION(x)
#define MODULE_LICENSE(x)
#define module_pci_driver(x) static void *drv_ __attribute__((unused)) = &x
#define dev_err(d, ...) ((void)(d), logs++)
#define dev_info(d, ...) ((void)(d))
#define dev_err_ratelimited dev_err
static int logs;

struct inode { int x; };
struct file { void *private_data; int f_flags; };
typedef struct { int x; } poll_table, wait_queue_head_t;
struct mutex { int held; };
struct kref { int n; };
struct device { int x; };
struct pci_dev { struct device dev; void *drvdata; };
struct pci_device_id { int vendor, device; };
struct pci_driver { const char *name; const void *id_table;
	int (*probe)(struct pci_dev *, const struct pci_device_id *); void (*remove)(struct pci_dev *); };
struct file_operations { void *owner; int (*open)(struct inode *, struct file *);
	int (*release)(struct inode *, struct file *);
	ssize_t (*read)(struct file *, char *, size_t, loff_t *);
	ssize_t (*write)(struct file *, const char *, size_t, loff_t *);
	__poll_t (*poll)(struct file *, poll_table *);
	long (*unlocked_ioctl)(struct file *, unsigned int, unsigned long);
	long (*compat_ioctl)(struct file *, unsigned int, unsigned long); };
struct miscdevice { int minor; const char *name; const struct file_operations *fops;
	struct device *parent; int mode; };
#define compat_ptr_ioctl NULL
#define DEFINE_IDA(x) int x __attribute__((unused))
#define ida_alloc(a, b) 0
#define ida_free(a, b) ((void)0)

static void mutex_init(struct mutex *m) { m->held = 0; }
static void mutex_lock(struct mutex *m) { assert(!m->held); m->held = 1; }
static int mutex_lock_interruptible(struct mutex *m) { mutex_lock(m); return 0; }
static void mutex_unlock(struct mutex *m) { assert(m->held); m->held = 0; }
static void init_waitqueue_head(wait_queue_head_t *w) { w->x = 0; }
static void wake_up_interruptible(wait_queue_head_t *w) { (void)w; }
static void poll_wait(struct file *f, wait_queue_head_t *w, poll_table *t) { (void)f; (void)w; (void)t; }
static void kref_init(struct kref *k) { k->n = 1; }
static void kref_get(struct kref *k) { k->n++; }
static void kref_put(struct kref *k, void (*f)(struct kref *)) { if (!--k->n) f(k); }
static void *kzalloc(size_t n, int f) { (void)f; return calloc(1, n); }
#define kfree free
static int copy_to_user(void *a, const void *b, size_t n) { memcpy(a, b, n); return 0; }
static int copy_from_user(void *a, const void *b, size_t n) { memcpy(a, b, n); return 0; }
#define get_user(v, p) ((v) = *(p), 0)
static int stream_open(struct inode *i, struct file *f) { (void)i; (void)f; return 0; }
static void synchronize_irq(int i) { (void)i; }

static void model_tick(void);
static void usleep_range(int a, int b) { (void)b; while (a-- > 1900) model_tick(); }
static void udelay(int n) { (void)n; }
/* Gives up like after Ctrl-C when nothing happens. */
#define wait_event_interruptible(wq, cond) ({ int n_ = 100000; \
	while (!(cond) && --n_) { model_tick(); } n_ ? 0 : -ERESTARTSYS; })

/* ---- the FPGA ---- */
#include "csr.h"
#include "soc.h"
#include "spectra_modem.h"

struct desc { u32 addr, len; };
struct fifo { struct desc d[64]; u32 w, r; };
static struct {
	bool present;
	const char *ident;
	struct fifo rx, tx, pend;               /* pend: counted, but not read yet */
	u32 rx_val[2], tx_val[2], rx_cnt, tx_cnt;
	bool rx_en, tx_en, rst, tx_stall, wait;   /* wait: pause TX rather than drop */
	u32 msi_en, vector; bool msi;
	u8 q[4][8704]; u32 q_w, q_r;            /* packets inside the "modem" */
	u16 frames, dropped, sent, bad;
	u32 mosi, rfic; u8 regs[1024];
} fpga;
static u8 bar[0x20000];
static u8 *host_mem[256]; static u32 host_n;
static irqreturn_t modem_irq(int irq, void *data);
static void *irq_data;

static void put(struct fifo *f, struct desc d) { assert(f->w - f->r < 64); f->d[f->w++ % 64] = d; }
static struct desc get(struct fifo *f) { assert(f->w != f->r); return f->d[f->r++ % 64]; }
static u8 *host(u32 dma) { assert(dma >> 16 >= 1 && dma >> 16 <= host_n && !(dma & 0xffff)); return host_mem[(dma >> 16) - 1]; }

static void model_modem(struct desc d)          /* a TX packet has arrived */
{
	u8 *p = host(d.addr), *o;
	u32 len = p[2] | p[3] << 8;

	assert(d.len % 8 == 0 && (p[0] | p[1] << 8) == 0x4D54 && d.len == ALIGN(16 + len, 8));
	fpga.sent++;
	if (fpga.q_w - fpga.q_r == 4) { fpga.dropped++; fpga.frames++; return; }
	o = fpga.q[fpga.q_w++ % 4];
	memset(o, 0, 8704);
	memcpy(o, p, 16 + len);
	o[0] = 0x52; o[5] |= 0x30; o[6] = fpga.frames; o[7] = fpga.frames >> 8;
	fpga.frames++;
}

static void model_tick(void)
{
	int e = rand() % 8;

	if (!fpga.present)
		return;
	if (fpga.tx_en && !fpga.tx_stall && e < 3 && fpga.tx.w != fpga.tx.r && fpga.pend.w - fpga.pend.r < 2) {
		put(&fpga.pend, get(&fpga.tx));
		fpga.tx_cnt++;
		if (fpga.msi_en & 1) { fpga.vector |= 1; fpga.msi = true; }
	}
	if (!fpga.tx_stall && e == 3 && fpga.pend.w != fpga.pend.r &&
	    !(fpga.wait && fpga.q_w - fpga.q_r == 4)) {
		struct desc d = get(&fpga.pend);
		if (fpga.tx_en && !fpga.rst) model_modem(d);
	}
	if (fpga.rx_en && !fpga.rst && e > 3 && fpga.rx.w != fpga.rx.r && fpga.q_w != fpga.q_r) {
		struct desc d = get(&fpga.rx);
		u8 *p = fpga.q[fpga.q_r++ % 4];
		u32 n = ALIGN(16 + (p[2] | p[3] << 8), 512);

		assert(d.len % 512 == 0 && n <= d.len);
		memcpy(host(d.addr), p, n);
		fpga.rx_cnt++;
		if (fpga.msi_en & 2) { fpga.vector |= 2; fpga.msi = true; }
	}
	if (fpga.msi && rand() % 3 == 0) { fpga.msi = false; modem_irq(0, irq_data); }
}

static u32 readl(const void *p)
{
	u32 a = (const u8 *)p - bar;

	assert(fpga.present);
	if (a >= CSR_IDENTIFIER_MEM_BASE && a < CSR_IDENTIFIER_MEM_BASE + 0x400) {
		u32 i = (a - CSR_IDENTIFIER_MEM_BASE) / 4;
		return i < strlen(fpga.ident) ? fpga.ident[i] : 0;
	}
	switch (a) {
	case CSR_PCIE_MSI_VECTOR_ADDR: return fpga.vector;
	case CSR_PCIE_DMA0_WRITER_TABLE_LOOP_STATUS_ADDR: return fpga.rx_cnt;
	case CSR_PCIE_DMA0_READER_TABLE_LOOP_STATUS_ADDR: return fpga.tx_cnt;
	case CSR_PCIE_DMA0_READER_ENABLE_ADDR: return fpga.tx_en;
	case CSR_RFIC_SPI_STATUS_ADDR: return rand() % 4 == 0;
	case CSR_RFIC_SPI_MISO_ADDR: return 0xabcd00 | fpga.regs[fpga.mosi >> 8 & 0x3ff];
	case CSR_MODEM_TX_PACKETS_ADDR: return fpga.sent | fpga.bad << 16;
	case CSR_MODEM_RX_PACKETS_ADDR: return fpga.frames | fpga.dropped << 16;
	case CSR_MODEM_FLAGS_ADDR: return 0x55;
	case CSR_MODEM_RFIC_STATUS_ADDR: return 1;
	}
	assert(!"read of an unknown register");
}

static void writel(u32 v, void *p)
{
	u32 a = (u8 *)p - bar;

	assert(fpga.present);
	switch (a) {
	case CSR_MODEM_CONTROL_ADDR:
		fpga.rst = v & 1;
		if (fpga.rst) { fpga.q_r = fpga.q_w; fpga.frames = fpga.dropped = fpga.sent = 0; }
		else assert(fpga.rx.w - fpga.rx.r == 64);
		return;
	case CSR_PCIE_MSI_ENABLE_ADDR: fpga.msi_en = v; fpga.vector &= v; return;
	case CSR_PCIE_MSI_CLEAR_ADDR: fpga.vector &= ~v; return;
	case CSR_PCIE_DMA0_WRITER_ENABLE_ADDR: fpga.rx_en = v & 1; return;
	case CSR_PCIE_DMA0_READER_ENABLE_ADDR: fpga.tx_en = v & 1; return;
	case CSR_PCIE_DMA0_WRITER_TABLE_LOOP_PROG_N_ADDR:
	case CSR_PCIE_DMA0_READER_TABLE_LOOP_PROG_N_ADDR: assert(v == 0); return;
	case CSR_PCIE_DMA0_WRITER_TABLE_RESET_ADDR:
		assert(!fpga.rx_en); fpga.rx.r = fpga.rx.w; fpga.rx_cnt = 0; return;
	case CSR_PCIE_DMA0_READER_TABLE_RESET_ADDR:
		assert(!fpga.tx_en && fpga.pend.r == fpga.pend.w); fpga.tx.r = fpga.tx.w; fpga.tx_cnt = 0; return;
	case CSR_PCIE_DMA0_WRITER_TABLE_VALUE_ADDR:     fpga.rx_val[0] = v; return;
	case CSR_PCIE_DMA0_WRITER_TABLE_VALUE_ADDR + 4: fpga.rx_val[1] = v; return;
	case CSR_PCIE_DMA0_READER_TABLE_VALUE_ADDR:     fpga.tx_val[0] = v; return;
	case CSR_PCIE_DMA0_READER_TABLE_VALUE_ADDR + 4: fpga.tx_val[1] = v; return;
	case CSR_PCIE_DMA0_WRITER_TABLE_WE_ADDR:
		put(&fpga.rx, (struct desc){ fpga.rx_val[1], fpga.rx_val[0] }); return;
	case CSR_PCIE_DMA0_READER_TABLE_WE_ADDR:
		put(&fpga.tx, (struct desc){ fpga.tx_val[1], fpga.tx_val[0] }); return;
	case CSR_MODEM_RFIC_CONTROL_ADDR: fpga.rfic = v; return;
	case CSR_RFIC_SPI_MOSI_ADDR: fpga.mosi = v; return;
	case CSR_RFIC_SPI_CONTROL_ADDR:
		assert(v == (24 << 8 | 1));
		if (fpga.mosi >> 23) fpga.regs[fpga.mosi >> 8 & 0x3ff] = fpga.mosi;
		return;
	}
	assert(!"write to an unknown register");
}

static void *dmam_alloc_coherent(struct device *d, size_t n, dma_addr_t *dma, int f)
{
	(void)d; (void)f;
	assert(host_n < 256 && n <= 65536);
	host_mem[host_n++] = calloc(1, n);
	*dma = (dma_addr_t)host_n << 16;
	return host_mem[host_n - 1];
}
static void *iomap[1] = { bar };
#define pcim_enable_device(p) 0
#define pcim_iomap_regions(p, b, n) 0
#define pcim_iomap_table(p) iomap
#define pci_set_master(p) ((void)0)
#define dma_set_mask_and_coherent(d, m) 0
#define pci_alloc_irq_vectors(p, a, b, c) 1
#define pci_free_irq_vectors(p) ((void)0)
#define pci_irq_vector(p, n) 5
#define request_irq(i, h, f, n, d) (irq_data = (d), 0)
#define free_irq(i, d) ((void)0)
#define pci_set_drvdata(p, d) ((p)->drvdata = (d))
#define pci_get_drvdata(p) ((p)->drvdata)
static struct miscdevice *misc;
static int misc_register(struct miscdevice *m) { misc = m; return 0; }
static void misc_deregister(struct miscdevice *m) { assert(m == misc); misc = NULL; }

#include "modem.c"

/* ---- tests ---- */
#define CHECK(x) do { if (!(x)) { printf("FAIL line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
struct packet { struct modem_hdr h; u8 data[MODEM_MAX_PAYLOAD]; } __attribute__((packed));
static struct packet p;

static u32 make(u32 n)
{
	u32 i, x = n * 2654435761u + 1, len = n % 7 == 0 ? MODEM_MAX_PAYLOAD : n % 7 == 1 ? 496 : 1 + (x >> 16) % 3000;

	memset(&p.h, 0, sizeof(p.h));
	p.h.magic = MODEM_TX_MAGIC; p.h.len = len; p.h.mod = 1 + n % 3; p.h.flags = n % 4;
	memcpy(p.h.user, &n, 4);
	for (i = 0; i < len; i++) p.data[i] = (x = x * 69069 + 1) >> 24;
	return 16 + len;
}
static ssize_t tx(struct file *f, u32 n) { u32 s = make(n); return modem_write(f, (char *)&p, s, NULL); }
static u32 rx(struct file *f)                   /* returns the packet's number */
{
	static struct packet g; u32 n, s;
	ssize_t r = modem_read(f, (char *)&g, sizeof(g), NULL);

	CHECK(r > 16);
	memcpy(&n, g.h.user, 4);
	s = make(n);
	CHECK((size_t)r == s && g.h.magic == MODEM_RX_MAGIC && g.h.len == p.h.len && g.h.mod == p.h.mod);
	CHECK(g.h.flags == (p.h.flags | MODEM_RX_CRC_OK | MODEM_RX_RS_OK));
	CHECK(!memcmp(g.data, p.data, s - 16));
	return n;
}
static void opened(struct file *f) { f->private_data = misc; f->f_flags = 0; CHECK(!modem_open(NULL, f)); }
static void settle(void) { int i; for (i = 0; i < 5000; i++) model_tick(); }

int main(void)
{
	struct pci_dev pdev = {};
	struct file a, b;
	struct modem_status st;
	struct modem_spi spi = { 0x123, 0x5a, 1 };
	u32 i, s, r, n, v = 3;
	char small[20];

	fpga.present = true;
	fpga.ident = "Spectra SDR 2026";
	CHECK(modem_probe(&pdev, NULL) == -ENODEV);
	fpga.ident = "Spectra OFDM modem 2026-12-24";
	CHECK(modem_probe(&pdev, NULL) == 0);
	opened(&a); opened(&b);
	CHECK(tx(&a, 0) == -EPIPE && modem_read(&a, small, 20, NULL) == -EPIPE);
	CHECK(modem_poll(&a, NULL) & POLLERR);
	CHECK(modem_ioctl(&a, MODEM_START, 0) == 0 && modem_ioctl(&b, MODEM_START, 0) == -EBUSY);
	CHECK(tx(&b, 0) == -EPIPE);

	/* any mix of reads and writes, in order, nothing lost (at most 4 inside) */
	for (s = r = 0; r < 20000;) {
		if (s < 20000 && s - r < 4 && rand() % 2) { CHECK(tx(&a, s) > 0); s++; }
		else if (s != r) { CHECK(rx(&a) == r); r++; }
	}
	CHECK(modem_ioctl(&a, MODEM_STATUS, (unsigned long)&st) == 0);
	CHECK(st.tx_sent == 20000 && st.rx_frames == 20000 && !st.rx_dropped && st.running && st.flags == 0x55);

	/* bad packets are refused, a short read keeps the packet */
	make(3); CHECK(modem_write(&a, (char *)&p, 10, NULL) == -EINVAL);
	s = make(3); CHECK(modem_write(&a, (char *)&p, s - 1, NULL) == -EINVAL);
	p.h.mod = 4; CHECK(modem_write(&a, (char *)&p, s, NULL) == -EINVAL);
	make(3); p.h.magic = 1; CHECK(modem_write(&a, (char *)&p, s, NULL) == -EINVAL);
	make(3); p.h.len = 0; CHECK(modem_write(&a, (char *)&p, 16, NULL) == -EINVAL);
	CHECK(tx(&a, 3) > 0 && modem_read(&a, small, 20, NULL) == -EMSGSIZE && rx(&a) == 3);

	/* TX faster than the FPGA reads: the ring fills up, then nothing gets
	   overwritten before it was read. */
	fpga.wait = true;
	a.f_flags = O_NONBLOCK;
	fpga.tx_stall = true;
	for (n = 0; tx(&a, n) > 0; n++) ;
	CHECK(n == TX_MAX && !(modem_poll(&a, NULL) & POLLOUT));
	fpga.tx_stall = false;
	for (r = 0, s = n; r < 5000;) {
		if (modem_poll(&a, NULL) & POLLIN) { CHECK(rx(&a) == r); r++; }
		else if (tx(&a, s) > 0) s++;
		else model_tick();
	}

	fpga.wait = false;

	/* RX not read: 64 buffers + 4 in the FPGA, the rest is dropped there */
	CHECK(modem_ioctl(&a, MODEM_START, 0) == 0);
	for (s = 0; s < 100; ) if (tx(&a, s) > 0) s++; else model_tick();
	settle();
	for (r = 0; modem_poll(&a, NULL) & POLLIN; r++) { CHECK(rx(&a) == r); settle(); }
	CHECK(r == 68 && fpga.dropped == 32);
	CHECK(modem_read(&a, (char *)&p, sizeof(p), NULL) == -EAGAIN);
	CHECK(tx(&a, 500) > 0); settle(); CHECK(rx(&a) == 500);

	/* restart with packets everywhere: clean start */
	for (i = 0; i < 200; i++) {
		CHECK(modem_ioctl(&a, MODEM_START, 0) == 0);
		CHECK(!(modem_poll(&a, NULL) & POLLIN));
		for (n = rand() % 60, s = 0; s < n; s++) { CHECK(tx(&a, 1000 * i + s) > 0); model_tick(); }
		for (s = rand() % 200; s; s--) model_tick();
		if (n && modem_poll(&a, NULL) & POLLIN) CHECK(rx(&a) == 1000 * i);
	}

	CHECK(modem_ioctl(&b, MODEM_SPI, (unsigned long)&spi) == 0 && fpga.regs[0x123] == 0x5a);
	spi = (struct modem_spi){ 0x123, 0, 0 };
	CHECK(modem_ioctl(&b, MODEM_SPI, (unsigned long)&spi) == 0 && spi.value == 0x5a);
	spi.reg = 0x400; CHECK(modem_ioctl(&b, MODEM_SPI, (unsigned long)&spi) == -EINVAL);
	CHECK(modem_ioctl(&b, MODEM_RFIC, (unsigned long)&v) == 0 && fpga.rfic == 3);
	v = 0x100; CHECK(modem_ioctl(&b, MODEM_RFIC, (unsigned long)&v) == -EINVAL);
	CHECK(modem_ioctl(&b, 12345, 0) == -ENOTTY);

	/* closing stops the modem and frees it for the next program */
	modem_release(NULL, &a);
	CHECK(fpga.rst && !fpga.rx_en && !fpga.tx_en);
	CHECK(modem_ioctl(&b, MODEM_START, 0) == 0 && tx(&b, 9) > 0 && rx(&b) == 9);

	/* the device goes away while open: errors, and no register is touched */
	modem_remove(&pdev);
	CHECK(fpga.rst && !fpga.rx_en && !fpga.tx_en);
	fpga.present = false;
	CHECK(tx(&b, 1) == -ENODEV && modem_read(&b, (char *)&p, sizeof(p), NULL) == -ENODEV);
	CHECK(modem_ioctl(&b, MODEM_START, 0) == -ENODEV && modem_ioctl(&b, MODEM_STATUS, (unsigned long)&st) == -ENODEV);
	modem_release(NULL, &b);
	CHECK(logs == 1);                       /* only the wrong FPGA image */
	for (i = 0; i < host_n; i++) free(host_mem[i]);
	printf("DRIVER PASS\n");
	return 0;
}
