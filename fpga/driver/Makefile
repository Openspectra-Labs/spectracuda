# Spectra OFDM modem: kernel module and test program, both built in
# fpga/build/driver/ (not tracked by git).
#
#   make                      module + modem_test, for the running kernel
#   sudo make install         load it now and at every boot
#   make test                 driver logic against a software model of the FPGA
#
# Other kernel:  make KERNEL_PATH=/path/to/linux-headers
# From a PC for an ARM board (easiest is to build on the board itself):
#   make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KERNEL_PATH=/path/to/headers

KERNEL_PATH ?= /lib/modules/$(shell uname -r)/build
HERE := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
OUT  := $(HERE)/../build/driver$(if $(ARCH),-$(ARCH))
CSR  := $(HERE)/../build/soc/software/kernel
UCC  := $(CROSS_COMPILE)gcc

all: module $(OUT)/modem_test

module: prepare
	@test -d $(KERNEL_PATH) || { echo "ERROR: no kernel headers at $(KERNEL_PATH)"; \
		echo "On Ubuntu/Debian: sudo apt install linux-headers-\$$(uname -r)"; exit 1; }
	$(MAKE) -C $(KERNEL_PATH) M=$(abspath $(OUT)) modules

prepare:
	@grep -qs CSR_MODEM_BASE $(CSR)/csr.h || { echo "ERROR: no register addresses in $(CSR)"; \
		echo "Run soc/spectra_modem.py first, without --build (no Vivado needed)."; exit 1; }
	@mkdir -p $(OUT)
	@cp $(CSR)/csr.h $(CSR)/soc.h $(HERE)/modem.c $(HERE)/spectra_modem.h $(OUT)/
	@printf 'obj-m = spectra_modem.o\nspectra_modem-objs = modem.o\n' > $(OUT)/Makefile

$(OUT)/modem_test: $(HERE)/modem_test.c $(HERE)/spectra_modem.h | prepare
	$(UCC) -O2 -Wall -Wextra -o $@ $<

test: prepare
	@# empty kernel headers: driver_sim.c defines what modem.c needs
	@rm -rf $(OUT)/shim && mkdir -p $(OUT)/shim/linux
	@cd $(OUT)/shim && touch $$(grep -oh '<linux/.*>' ../modem.c | tr -d '<>')
	gcc -g -O1 -Wall -Wno-unused-function -fsanitize=address,undefined -I$(OUT)/shim -I$(OUT) \
		-o $(OUT)/driver_sim $(HERE)/test/driver_sim.c
	$(OUT)/driver_sim

install:
	$(MAKE) -C $(KERNEL_PATH) M=$(abspath $(OUT)) modules_install
	depmod -a
	modprobe spectra_modem

uninstall:
	-rmmod spectra_modem
	rm -f /lib/modules/$(shell uname -r)/updates/spectra_modem.ko*
	depmod -a

clean:
	rm -rf $(OUT)

.PHONY: all module prepare test install uninstall clean
