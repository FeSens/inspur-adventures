# Inspur YPCB-00338 blink -- openXC7 flow
#
# Run inside `nix develop` (see README). The dev shell exports:
#   NEXTPNR_XILINX_DIR, NEXTPNR_XILINX_PYTHON_DIR, PRJXRAY_DB_DIR, PYPY3
# and puts yosys / nextpnr-xilinx / fasm / bbasm / openFPGALoader on PATH.

PROJECT  := blink
TOP      := blink
PART     := xc7k480tffg1156-2
DBPART   := xc7k480tffg1156
FAMILY   := kintex7
CABLE    := xilinxPlatformCableUsb
FIRMWARE := firmware/xusb_xp2.hex
FIRMWARE_URL := https://raw.githubusercontent.com/bwhite/fpga-image-registration/master/edk_project/install_drivers/linux_drivers/pcusb/xusb_xp2.hex

# Unknown JTAG device sits in front of the xc7k480t on this card
# (probably an Inspur system CPLD). It reports IDCODE 0x10931093 which
# isn't in openFPGALoader's DB, so we declare it explicitly with an
# 8-bit IR (typical for XC9500XL-class CPLDs) to let chain-walk reach
# the FPGA.
MISC_DEV := --misc-device 0x10931093,8,inspur_cpld

# Detect at 500 kHz (conservative SI margin on the JTAG chain;
# detect is short either way), program at 6 MHz (faster bitstream
# load for the ~18 MB .bit).
FREQ_DETECT  := --freq 500000
FREQ_PROGRAM := --freq 6000000

RTL      := rtl/blink.v
XDC      := constraints/blink.xdc

BUILD    := build
CHIPDB   := $(BUILD)/chipdb

PYPY3    ?= pypy3

.PHONY: all program detect clean pnrclean help
.DEFAULT_GOAL := all

all: $(BUILD)/$(PROJECT).bit

$(BUILD) $(CHIPDB):
	mkdir -p $@

# ---- 1. Synthesis: Verilog -> JSON netlist ----
$(BUILD)/$(PROJECT).json: $(RTL) | $(BUILD)
	yosys -p "synth_xilinx -flatten -abc9 -arch xc7 -top $(TOP); write_json $@" $(RTL)

# ---- 2. Chipdb generation (one-time, ~5-15 min on first run with pypy3) ----
# Cached in build/chipdb so `make clean` doesn't blow it away.
$(CHIPDB)/$(DBPART).bin: | $(CHIPDB)
	@echo ">> Generating chipdb for $(PART) (slow, but cached after)..."
	$(PYPY3) $(NEXTPNR_XILINX_PYTHON_DIR)/bbaexport.py --device $(PART) --bba $(BUILD)/$(DBPART).bba
	bbasm -l $(BUILD)/$(DBPART).bba $@
	rm -f $(BUILD)/$(DBPART).bba

# ---- 3. Place and route: JSON + XDC + chipdb -> FASM ----
$(BUILD)/$(PROJECT).fasm: $(BUILD)/$(PROJECT).json $(CHIPDB)/$(DBPART).bin $(XDC)
	nextpnr-xilinx --chipdb $(CHIPDB)/$(DBPART).bin --xdc $(XDC) --json $(BUILD)/$(PROJECT).json --fasm $@

# ---- 4. FASM -> frames -> bitstream ----
$(BUILD)/$(PROJECT).frames: $(BUILD)/$(PROJECT).fasm
	fasm2frames --part $(PART) --db-root $(PRJXRAY_DB_DIR)/$(FAMILY) $< > $@

$(BUILD)/$(PROJECT).bit: $(BUILD)/$(PROJECT).frames
	xc7frames2bit --part_file $(PRJXRAY_DB_DIR)/$(FAMILY)/$(PART)/part.yaml --part_name $(PART) --frm_file $< --output_file $@

# ---- 5. Programming ----
# `make detect` first to confirm the JTAG cable sees the FPGA's IDCODE.
# Xilinx Platform Cable USB II is a Cypress FX2 device that needs firmware
# loaded into RAM on every plug-in (xusb_xp2.hex). The driver auto-loads
# it once we point --probe-firmware at the .hex file.
$(FIRMWARE):
	@mkdir -p $(@D)
	curl -fsSL -o $@ $(FIRMWARE_URL)

.PHONY: fetch-firmware
fetch-firmware: $(FIRMWARE)

# XPCU/macOS USB state is occasionally flaky between runs ("no device
# found", aliased IDCODE reads, GPIO_TRANSFER wedge). Retry up to 10
# times. When attempt 1 fails specifically with GPIO_TRANSFER timeout,
# the cable's USB control endpoint wedges; subsequent retries all fail
# at "Unable to read constant" and only a physical USB replug recovers.
# Software libusb_reset_device does NOT recover a wedged cable on macOS
# (the reset itself times out and macOS drops the device from the bus).
OFL_BASE := openFPGALoader --cable $(CABLE) --probe-firmware $(FIRMWARE) $(MISC_DEV)
RETRIES  := $(shell seq 1 10)

detect: $(FIRMWARE)
	@for i in $(RETRIES); do \
	  echo ">> detect attempt $$i"; \
	  $(OFL_BASE) $(FREQ_DETECT) --detect && exit 0; \
	  sleep 2; \
	done; \
	echo "detect failed after 10 attempts -- if all attempts after #1"; \
	echo "showed 'Unable to read constant', the cable is wedged. Physical"; \
	echo "unplug+replug of the USB cable from the Mac is required."; \
	exit 1

program: $(BUILD)/$(PROJECT).bit $(FIRMWARE)
	@for i in $(RETRIES); do \
	  echo ">> program attempt $$i"; \
	  $(OFL_BASE) $(FREQ_PROGRAM) --index-chain 0 $< && exit 0; \
	  sleep 2; \
	done; \
	echo "program failed after 10 attempts -- if all attempts after #1"; \
	echo "showed 'Unable to read constant', the cable is wedged. Physical"; \
	echo "unplug+replug of the USB cable from the Mac is required."; \
	exit 1

# ---- Housekeeping ----
clean:
	rm -rf $(BUILD)

# Keep the (slow-to-build) chipdb but blow away PnR artifacts.
pnrclean:
	rm -f $(BUILD)/$(PROJECT).json $(BUILD)/$(PROJECT).fasm \
	      $(BUILD)/$(PROJECT).frames $(BUILD)/$(PROJECT).bit

help:
	@echo "Targets:"
	@echo "  all       - build $(BUILD)/$(PROJECT).bit (default)"
	@echo "  detect    - probe JTAG chain via openFPGALoader (--cable $(CABLE))"
	@echo "  program   - load bitstream onto FPGA SRAM (volatile)"
	@echo "  pnrclean  - delete PnR artifacts but keep chipdb"
	@echo "  clean     - delete everything including chipdb"
