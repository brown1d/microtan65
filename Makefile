PYTHON ?= python3
IVERILOG ?= iverilog
VVP ?= vvp
YOSYS ?= yosys
NEXTPNR ?= nextpnr-himbaechel
GOWIN_PACK ?= gowin_pack
LOADER ?= openFPGALoader

BOARD := boards/primer20k
CORE := rtl/third_party/arlet/ALU.v rtl/third_party/arlet/cpu.v
MACHINE := $(CORE) rtl/microtan.v rtl/text_video.v
DOCK := $(MACHINE) rtl/tmds.v $(BOARD)/dock.v
PART := GW2A-LV18PG256C8/I7
FAMILY := GW2A-18

.PHONY: all images sim bitstreams blink pattern phase1 program tanbug
all: sim

images:
	$(PYTHON) scripts/images.py

build:
	mkdir -p $@

sim: images build/phase1_tb.vvp build/tmds_tb.vvp
	$(VVP) build/phase1_tb.vvp
	$(VVP) build/tmds_tb.vvp

build/phase1_tb.vvp: $(MACHINE) sim/phase1_tb.v | build
	$(IVERILOG) -g2012 -s phase1_tb -o $@ $^

build/tmds_tb.vvp: rtl/tmds.v sim/tmds_tb.v | build
	$(IVERILOG) -g2012 -s tmds_tb -o $@ $^

bitstreams: blink pattern phase1
blink: build/blink.fs
pattern: build/pattern.fs
phase1: build/phase1.fs

build/blink.json: $(BOARD)/blink.v | build
	$(YOSYS) -l build/blink-synth.log -p 'read_verilog $^; synth_gowin -family gw2a -top blink -json $@'

build/pattern.json: $(DOCK) images
	$(YOSYS) -l build/pattern-synth.log -p 'read_verilog $(DOCK); chparam -set TEST_PATTERN 1 dock; synth_gowin -family gw2a -top dock -json $@'

build/phase1.json: $(DOCK) images
	$(YOSYS) -l build/phase1-synth.log -p 'read_verilog $(DOCK); synth_gowin -family gw2a -top dock -json $@'

# Keep a diagnostic build distinct from a locally supplied TANBUG ROM.
tanbug:
	test -n "$(ROM)" || { echo 'Supply ROM=/path/to/tanbug-v1.bin'; exit 1; }
	$(PYTHON) scripts/images.py --out build/tanbug --tanbug "$(ROM)"
	$(YOSYS) -l build/tanbug-synth.log -p 'read_verilog $(DOCK); chparam -set ROM_FILE "build/tanbug/monitor.hex" dock; synth_gowin -family gw2a -top dock -json build/tanbug.json'
	$(MAKE) build/tanbug.fs

build/blink.pnr.json: CST = $(BOARD)/blink.cst
build/blink.pnr.json: $(BOARD)/blink.cst $(BOARD)/dock.sdc
build/pattern.pnr.json build/phase1.pnr.json build/tanbug.pnr.json: CST = $(BOARD)/dock.cst
build/pattern.pnr.json build/phase1.pnr.json build/tanbug.pnr.json: $(BOARD)/dock.cst $(BOARD)/dock.sdc

build/%.pnr.json: build/%.json
	$(NEXTPNR) --device $(PART) --vopt family=$(FAMILY) --vopt cst=$(CST) --freq 27 --sdc $(BOARD)/dock.sdc \
		--json $< --write $@ --report build/$*-timing.json --log build/$*-pnr.log

build/%.fs: build/%.pnr.json
	$(GOWIN_PACK) -d $(FAMILY) -o $@ $<

BITSTREAM ?= build/phase1.fs
JTAG_FREQ ?= 1000000
program: $(BITSTREAM)
	$(LOADER) -b tangprimer20k --freq $(JTAG_FREQ) $(BITSTREAM)
