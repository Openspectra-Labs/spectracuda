# Spectra OFDM modem: kernel module, radio setup and test programs, all
# built in fpga/build/driver/ (not tracked by git).
#
#   make                      everything, for the running kernel
#   sudo make install         load it now and at every boot
#   make test                 driver and modem_radio against software models
#
# modem_radio needs Analog Devices' AD9361 driver. It comes with LiteX-M2SDR,
# fetched into fpga/build/ on the first build. To use a copy: make M2SDR=/path
#
# Other kernel:  make KERNEL_PATH=/path/to/linux-headers
# From a PC for an ARM board (easiest is to build on the board itself):
#   make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KERNEL_PATH=/path/to/headers

KERNEL_PATH ?= /lib/modules/$(shell uname -r)/build
HERE := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
OUT  := $(HERE)/../build/driver$(if $(ARCH),-$(ARCH))
CSR  := $(HERE)/../build/soc/software/kernel
UCC  := $(CROSS_COMPILE)gcc

M2SDR        ?= $(HERE)/../build/litex_m2sdr
M2SDR_COMMIT := ee4a8c4c8787c16a2cbf8a4bb02ed6ead005f355
AD           := $(M2SDR)/litex_m2sdr/software/user
RADIO_SRC     = $(HERE)/modem_radio.c $(HERE)/radio.c $(OUT)/ad9361/*.o
RADIO_INC     = -I$(HERE) -I$(AD) -I$(AD)/ad9361

all: module tools

tools: $(OUT)/modem_test $(OUT)/modem_radio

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

$(AD)/ad9361/ad9361.c:
	git clone -q https://github.com/enjoy-digital/litex_m2sdr $(M2SDR)
	git -C $(M2SDR) checkout -q $(M2SDR_COMMIT)

$(OUT)/ad9361/ad9361.o: $(AD)/ad9361/ad9361.c
	@mkdir -p $(OUT)/ad9361
	cd $(OUT)/ad9361 && $(UCC) -O2 -w -c $(addprefix $(abspath $(AD))/ad9361/,ad9361.c ad9361_api.c ad9361_conv.c util.c)

$(OUT)/modem_radio: $(HERE)/modem_radio.c $(HERE)/radio.c $(HERE)/radio.h $(HERE)/spectra_modem.h $(OUT)/ad9361/ad9361.o
	$(UCC) -O2 -Wall -Wextra $(RADIO_INC) -o $@ $(RADIO_SRC) -lm

test: test-driver test-radio

test-radio: $(OUT)/modem_radio
	$(UCC) -g -O1 -Wall $(RADIO_INC) -Wl,--wrap=open,--wrap=ioctl,--wrap=read,--wrap=write,--wrap=poll \
		-o $(OUT)/radio_sim $(HERE)/test/fake_board.c $(RADIO_SRC) -lm
	$(HERE)/test/radio_sim.sh $(OUT)/radio_sim

test-driver: prepare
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

.PHONY: all module tools prepare test test-driver test-radio install uninstall clean
