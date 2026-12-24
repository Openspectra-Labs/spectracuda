// SPDX-License-Identifier: GPL-2.0
/*
 * Spectra OFDM modem: PCIe driver for the FPGA design in soc/spectra_modem.py.
 *
 * One packet = one buffer = one DMA descriptor. LitePCIe's DMA keeps a table
 * of up to 64 descriptors and counts those it has finished (LOOP_STATUS), so
 * buffer n of a ring is always number n modulo 64.
 *
 *   RX: all buffers wait in the table. read() copies the oldest filled one out
 *       and puts it back.
 *   TX: write() fills the next free one and adds it to the table.
 */
#include <linux/delay.h>
#include <linux/dma-mapping.h>
#include <linux/fs.h>
#include <linux/idr.h>
#include <linux/interrupt.h>
#include <linux/kref.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/pci.h>
#include <linux/poll.h>
#include <linux/slab.h>
#include <linux/uaccess.h>
#include <linux/wait.h>

#include "csr.h"                /* generated: register addresses */
#include "soc.h"                /* generated: interrupt numbers */
#include "spectra_modem.h"

#define NAME     "spectra_modem"
#define IDENT    "Spectra OFDM modem"
#define RING     64             /* table_depth in soc/spectra_modem.py */
/*
 * Largest packet (16 + 8191), padded by the FPGA to 512 bytes. A buffer has
 * to be a multiple of 512, the DMA writer works in PCIe payload units.
 */
#define BUF_SIZE 8704
/*
 * A TX descriptor counts as finished when its last read request goes out, not
 * when the data is in. At most 2 requests are pending (max_pending_requests),
 * so a buffer is free once two later descriptors are finished.
 */
#define TX_MAX   (RING - 2)

#define IRQ_TX   BIT(PCIE_DMA0_READER_INTERRUPT)
#define IRQ_RX   BIT(PCIE_DMA0_WRITER_INTERRUPT)

struct buf {
	u8 *cpu;
	dma_addr_t dma;
};

struct modem {
	struct kref ref;
	struct pci_dev *pdev;
	void __iomem *bar;
	struct miscdevice misc;
	char name[24];
	int id, irq;

	struct mutex ctl_lock;          /* order: ctl_lock, rx_lock, tx_lock */
	struct mutex rx_lock, tx_lock;
	struct file *owner;             /* who started it */
	bool running, gone;             /* change with all three locks held */

	wait_queue_head_t rx_wait, tx_wait;
	struct buf rx[RING], tx[RING];
	u32 rx_head;                    /* packets handed to read() */
	u32 tx_head;                    /* packets added by write() */
	u32 rx_done, tx_done;           /* finished by the DMA */
};

static DEFINE_IDA(modem_ida);

static u32 rd(struct modem *m, u32 addr)
{
	return readl(m->bar + (addr - CSR_BASE));
}

static void wr(struct modem *m, u32 addr, u32 val)
{
	writel(val, m->bar + (addr - CSR_BASE));
}

/* ---- DMA ---- */

/* 64-bit registers: the upper half is at the lower address. */
static void add_rx(struct modem *m, const struct buf *b)
{
	wr(m, CSR_PCIE_DMA0_WRITER_TABLE_VALUE_ADDR, BUF_SIZE);
	wr(m, CSR_PCIE_DMA0_WRITER_TABLE_VALUE_ADDR + 4, lower_32_bits(b->dma));
	wr(m, CSR_PCIE_DMA0_WRITER_TABLE_WE_ADDR, 0);
}

static void add_tx(struct modem *m, const struct buf *b, u32 len)
{
	wr(m, CSR_PCIE_DMA0_READER_TABLE_VALUE_ADDR, len);
	wr(m, CSR_PCIE_DMA0_READER_TABLE_VALUE_ADDR + 4, lower_32_bits(b->dma));
	wr(m, CSR_PCIE_DMA0_READER_TABLE_WE_ADDR, 0);
}

static void hw_stop(struct modem *m)
{
	wr(m, CSR_MODEM_CONTROL_ADDR, 1);       /* modem in reset */
	wr(m, CSR_PCIE_MSI_ENABLE_ADDR, 0);
	wr(m, CSR_PCIE_DMA0_WRITER_ENABLE_ADDR, 0);
	wr(m, CSR_PCIE_DMA0_READER_ENABLE_ADDR, 0);
	rd(m, CSR_PCIE_DMA0_READER_ENABLE_ADDR);
	usleep_range(2000, 3000);               /* let transfers under way end */
}

static void hw_start(struct modem *m)
{
	int i;

	hw_stop(m);
	synchronize_irq(m->irq);
	wr(m, CSR_PCIE_DMA0_WRITER_TABLE_LOOP_PROG_N_ADDR, 0);
	wr(m, CSR_PCIE_DMA0_READER_TABLE_LOOP_PROG_N_ADDR, 0);
	wr(m, CSR_PCIE_DMA0_WRITER_TABLE_RESET_ADDR, 1);
	wr(m, CSR_PCIE_DMA0_READER_TABLE_RESET_ADDR, 1);
	m->rx_head = m->tx_head = m->rx_done = m->tx_done = 0;
	for (i = 0; i < RING; i++)
		add_rx(m, &m->rx[i]);
	wr(m, CSR_PCIE_MSI_CLEAR_ADDR, IRQ_TX | IRQ_RX);
	wr(m, CSR_PCIE_MSI_ENABLE_ADDR, IRQ_TX | IRQ_RX);
	wr(m, CSR_PCIE_DMA0_WRITER_ENABLE_ADDR, 1);
	wr(m, CSR_PCIE_DMA0_READER_ENABLE_ADDR, 1);
	wr(m, CSR_MODEM_CONTROL_ADDR, 0);
}

static irqreturn_t modem_irq(int irq, void *data)
{
	struct modem *m = data;
	u32 v = rd(m, CSR_PCIE_MSI_VECTOR_ADDR);

	wr(m, CSR_PCIE_MSI_CLEAR_ADDR, v);      /* before reading the counts */
	if (v & IRQ_RX) {
		WRITE_ONCE(m->rx_done, rd(m, CSR_PCIE_DMA0_WRITER_TABLE_LOOP_STATUS_ADDR));
		wake_up_interruptible(&m->rx_wait);
	}
	if (v & IRQ_TX) {
		WRITE_ONCE(m->tx_done, rd(m, CSR_PCIE_DMA0_READER_TABLE_LOOP_STATUS_ADDR));
		wake_up_interruptible(&m->tx_wait);
	}
	return IRQ_HANDLED;
}

/* ---- start / stop ---- */

static void lock_all(struct modem *m)
{
	mutex_lock(&m->ctl_lock);
	mutex_lock(&m->rx_lock);
	mutex_lock(&m->tx_lock);
}

static void unlock_all(struct modem *m)
{
	mutex_unlock(&m->tx_lock);
	mutex_unlock(&m->rx_lock);
	mutex_unlock(&m->ctl_lock);
	wake_up_interruptible(&m->rx_wait);
	wake_up_interruptible(&m->tx_wait);
}

static int modem_start(struct modem *m, struct file *f)
{
	int ret = 0;

	lock_all(m);
	if (m->gone) {
		ret = -ENODEV;
	} else if (m->owner && m->owner != f) {
		ret = -EBUSY;
	} else {
		hw_start(m);
		m->owner = f;
		WRITE_ONCE(m->running, true);
	}
	unlock_all(m);
	return ret;
}

static void modem_stop(struct modem *m, struct file *f)
{
	lock_all(m);
	if (m->owner == f) {
		if (!m->gone)
			hw_stop(m);
		m->owner = NULL;
		WRITE_ONCE(m->running, false);
	}
	unlock_all(m);
}

/* ---- packets ---- */

static bool rx_ready(struct modem *m)
{
	return READ_ONCE(m->rx_done) != READ_ONCE(m->rx_head);
}

static bool tx_ready(struct modem *m)
{
	return READ_ONCE(m->tx_head) - READ_ONCE(m->tx_done) < TX_MAX;
}

/*
 * Take `lock` once the modem is running and `ready`. Only the program that
 * started the modem may use it.
 */
static int wait_ready(struct modem *m, struct file *f, struct mutex *lock,
		      wait_queue_head_t *wq, bool (*ready)(struct modem *))
{
	int ret;

	for (;;) {
		if (mutex_lock_interruptible(lock))
			return -ERESTARTSYS;
		ret = m->gone ? -ENODEV : !m->running || m->owner != f ? -EPIPE : 0;
		if (ret || ready(m))
			break;
		mutex_unlock(lock);
		if (f->f_flags & O_NONBLOCK)
			return -EAGAIN;
		if (wait_event_interruptible(*wq, ready(m) || !READ_ONCE(m->running)))
			return -ERESTARTSYS;
	}
	if (ret)
		mutex_unlock(lock);
	return ret;
}

static ssize_t modem_read(struct file *f, char __user *to, size_t size, loff_t *pos)
{
	struct modem *m = f->private_data;
	const struct modem_hdr *h;
	const struct buf *b;
	ssize_t ret;
	u32 len;

	ret = wait_ready(m, f, &m->rx_lock, &m->rx_wait, rx_ready);
	if (ret)
		return ret;
	dma_rmb();
	b = &m->rx[m->rx_head % RING];
	h = (const struct modem_hdr *)b->cpu;
	len = sizeof(*h) + le16_to_cpu(h->len);
	if (READ_ONCE(m->rx_done) - m->rx_head > RING ||
	    le16_to_cpu(h->magic) != MODEM_RX_MAGIC || len > BUF_SIZE) {
		/* Never expected: the FPGA is gone, or DMA and driver disagree. */
		dev_err_ratelimited(&m->pdev->dev, "bad RX packet, restart the modem\n");
		ret = -EIO;
	} else if (size < len) {
		ret = -EMSGSIZE;                /* the packet stays */
	} else if (copy_to_user(to, b->cpu, len)) {
		ret = -EFAULT;
	} else {
		add_rx(m, b);
		WRITE_ONCE(m->rx_head, m->rx_head + 1);
		ret = len;
	}
	mutex_unlock(&m->rx_lock);
	return ret;
}

static ssize_t modem_write(struct file *f, const char __user *from, size_t size, loff_t *pos)
{
	struct modem *m = f->private_data;
	const struct buf *b;
	struct modem_hdr h;
	ssize_t ret;
	u32 len;

	if (size < sizeof(h))
		return -EINVAL;
	if (copy_from_user(&h, from, sizeof(h)))
		return -EFAULT;
	len = le16_to_cpu(h.len);
	if (le16_to_cpu(h.magic) != MODEM_TX_MAGIC || !len || len > MODEM_MAX_PAYLOAD ||
	    h.mod < 1 || h.mod > 3 || size != sizeof(h) + len)
		return -EINVAL;

	ret = wait_ready(m, f, &m->tx_lock, &m->tx_wait, tx_ready);
	if (ret)
		return ret;
	b = &m->tx[m->tx_head % RING];
	memcpy(b->cpu, &h, sizeof(h));
	if (copy_from_user(b->cpu + sizeof(h), from + sizeof(h), len)) {
		ret = -EFAULT;
	} else {
		memset(b->cpu + size, 0, ALIGN(size, 8) - size);
		add_tx(m, b, ALIGN(size, 8));   /* writel: after the buffer */
		WRITE_ONCE(m->tx_head, m->tx_head + 1);
		ret = size;
	}
	mutex_unlock(&m->tx_lock);
	return ret;
}

static __poll_t modem_poll(struct file *f, poll_table *wait)
{
	struct modem *m = f->private_data;
	__poll_t ret = 0;

	poll_wait(f, &m->rx_wait, wait);
	poll_wait(f, &m->tx_wait, wait);
	if (READ_ONCE(m->gone) || !READ_ONCE(m->running))
		return EPOLLERR | EPOLLHUP;
	if (rx_ready(m))
		ret |= EPOLLIN | EPOLLRDNORM;
	if (tx_ready(m))
		ret |= EPOLLOUT | EPOLLWRNORM;
	return ret;
}

/* ---- control ---- */

static int spi_transfer_reg(struct modem *m, struct modem_spi *s)
{
	int tries = 1000;

	if (s->reg > 0x3ff)
		return -EINVAL;
	wr(m, CSR_RFIC_SPI_MOSI_ADDR,
	   (s->write ? 1 << 23 | s->value : 0) | (u32)s->reg << 8);
	wr(m, CSR_RFIC_SPI_CONTROL_ADDR, 24 << 8 | 1);
	while (!(rd(m, CSR_RFIC_SPI_STATUS_ADDR) & 1)) {
		if (!--tries)
			return -ETIMEDOUT;
		udelay(1);
	}
	if (!s->write)
		s->value = rd(m, CSR_RFIC_SPI_MISO_ADDR);
	return 0;
}

static void get_status(struct modem *m, struct modem_status *s)
{
	u32 tx = rd(m, CSR_MODEM_TX_PACKETS_ADDR);
	u32 rx = rd(m, CSR_MODEM_RX_PACKETS_ADDR);

	s->tx_sent     = tx;
	s->tx_bad      = tx >> 16;
	s->rx_frames   = rx;
	s->rx_dropped  = rx >> 16;
	s->flags       = rd(m, CSR_MODEM_FLAGS_ADDR);
	s->running     = m->running;
	s->rfic_status = rd(m, CSR_MODEM_RFIC_STATUS_ADDR);
}

static long modem_ioctl(struct file *f, unsigned int cmd, unsigned long arg)
{
	struct modem *m = f->private_data;
	void __user *p = (void __user *)arg;
	struct modem_status st = {};
	struct modem_spi spi;
	long ret = 0;
	u32 v;

	if (cmd == MODEM_START)
		return modem_start(m, f);
	if (cmd == MODEM_STOP) {
		modem_stop(m, f);
		return 0;
	}

	if (mutex_lock_interruptible(&m->ctl_lock))
		return -ERESTARTSYS;
	if (m->gone) {
		ret = -ENODEV;
	} else if (cmd == MODEM_STATUS) {
		get_status(m, &st);
		if (copy_to_user(p, &st, sizeof(st)))
			ret = -EFAULT;
	} else if (cmd == MODEM_SPI) {
		if (copy_from_user(&spi, p, sizeof(spi)))
			ret = -EFAULT;
		else
			ret = spi_transfer_reg(m, &spi);
		if (!ret && copy_to_user(p, &spi, sizeof(spi)))
			ret = -EFAULT;
	} else if (cmd == MODEM_RFIC) {
		if (get_user(v, (u32 __user *)p))
			ret = -EFAULT;
		else if (v & ~(MODEM_RFIC_RST_N | MODEM_RFIC_ENABLE | MODEM_RFIC_TXNRX))
			ret = -EINVAL;
		else
			wr(m, CSR_MODEM_RFIC_CONTROL_ADDR, v);
	} else {
		ret = -ENOTTY;
	}
	mutex_unlock(&m->ctl_lock);
	return ret;
}

static void modem_free(struct kref *ref)
{
	kfree(container_of(ref, struct modem, ref));
}

static int modem_open(struct inode *inode, struct file *f)
{
	struct modem *m = container_of(f->private_data, struct modem, misc);

	kref_get(&m->ref);
	f->private_data = m;
	return stream_open(inode, f);
}

static int modem_release(struct inode *inode, struct file *f)
{
	struct modem *m = f->private_data;

	modem_stop(m, f);
	kref_put(&m->ref, modem_free);
	return 0;
}

static const struct file_operations modem_fops = {
	.owner          = THIS_MODULE,
	.open           = modem_open,
	.release        = modem_release,
	.read           = modem_read,
	.write          = modem_write,
	.poll           = modem_poll,
	.unlocked_ioctl = modem_ioctl,
	.compat_ioctl   = compat_ptr_ioctl,
};

/* ---- PCI ---- */

static int alloc_bufs(struct modem *m)
{
	struct device *dev = &m->pdev->dev;
	int i;

	for (i = 0; i < RING; i++) {
		m->rx[i].cpu = dmam_alloc_coherent(dev, BUF_SIZE, &m->rx[i].dma, GFP_KERNEL);
		m->tx[i].cpu = dmam_alloc_coherent(dev, BUF_SIZE, &m->tx[i].dma, GFP_KERNEL);
		if (!m->rx[i].cpu || !m->tx[i].cpu)
			return -ENOMEM;
	}
	return 0;
}

static int modem_probe(struct pci_dev *pdev, const struct pci_device_id *id)
{
	struct device *dev = &pdev->dev;
	char ident[sizeof(IDENT)] = "";
	struct modem *m;
	int i, ret;

	m = kzalloc(sizeof(*m), GFP_KERNEL);
	if (!m)
		return -ENOMEM;
	kref_init(&m->ref);
	m->pdev = pdev;
	mutex_init(&m->ctl_lock);
	mutex_init(&m->rx_lock);
	mutex_init(&m->tx_lock);
	init_waitqueue_head(&m->rx_wait);
	init_waitqueue_head(&m->tx_wait);

	ret = pcim_enable_device(pdev);
	if (ret)
		goto err_free;
	ret = pcim_iomap_regions(pdev, BIT(0), NAME);
	if (ret)
		goto err_free;
	m->bar = pcim_iomap_table(pdev)[0];
	for (i = 0; i < sizeof(ident) - 1; i++)
		ident[i] = rd(m, CSR_IDENTIFIER_MEM_BASE + 4 * i);
	if (strcmp(ident, IDENT)) {
		dev_err(dev, "this FPGA image is not the OFDM modem\n");
		ret = -ENODEV;
		goto err_free;
	}
	hw_stop(m);             /* a crashed kernel may have left it running */

	ret = dma_set_mask_and_coherent(dev, DMA_BIT_MASK(32));
	if (!ret)
		ret = alloc_bufs(m);
	if (ret)
		goto err_free;
	pci_set_master(pdev);
	ret = pci_alloc_irq_vectors(pdev, 1, 1, PCI_IRQ_MSI);
	if (ret < 0)
		goto err_free;
	m->irq = pci_irq_vector(pdev, 0);
	ret = request_irq(m->irq, modem_irq, 0, NAME, m);
	if (ret)
		goto err_vec;

	ret = ida_alloc(&modem_ida, GFP_KERNEL);
	if (ret < 0)
		goto err_irq;
	m->id = ret;
	snprintf(m->name, sizeof(m->name), NAME "%d", m->id);
	m->misc.minor  = MISC_DYNAMIC_MINOR;
	m->misc.name   = m->name;
	m->misc.fops   = &modem_fops;
	m->misc.parent = dev;
	m->misc.mode   = 0666;
	pci_set_drvdata(pdev, m);
	ret = misc_register(&m->misc);
	if (ret)
		goto err_ida;
	dev_info(dev, "/dev/%s ready\n", m->name);
	return 0;

err_ida:
	ida_free(&modem_ida, m->id);
err_irq:
	free_irq(m->irq, m);
err_vec:
	pci_free_irq_vectors(pdev);
err_free:
	kref_put(&m->ref, modem_free);
	return ret;
}

static void modem_remove(struct pci_dev *pdev)
{
	struct modem *m = pci_get_drvdata(pdev);

	misc_deregister(&m->misc);
	lock_all(m);
	hw_stop(m);
	WRITE_ONCE(m->gone, true);
	WRITE_ONCE(m->running, false);
	unlock_all(m);          /* open files get -ENODEV from here on */
	free_irq(m->irq, m);
	pci_free_irq_vectors(pdev);
	ida_free(&modem_ida, m->id);
	kref_put(&m->ref, modem_free);
}

static const struct pci_device_id modem_ids[] = {
	{ PCI_DEVICE(0x10ee, 0x7053) },         /* set in soc/spectra_modem.py */
	{ }
};
MODULE_DEVICE_TABLE(pci, modem_ids);

static struct pci_driver modem_driver = {
	.name     = NAME,
	.id_table = modem_ids,
	.probe    = modem_probe,
	.remove   = modem_remove,
};
module_pci_driver(modem_driver);

MODULE_DESCRIPTION("Spectra OFDM modem");
MODULE_LICENSE("GPL");
