PYTHON ?= python3
IVERILOG ?= iverilog
VVP ?= vvp
YOSYS ?= yosys
NEXTPNR ?= nextpnr-himbaechel
GOWIN_PACK ?= gowin_pack
LOADER ?= openFPGALoader
ARDUINO_CLI ?= arduino-cli
TEENSY_CONFIG ?= build/teensy-toolchain/arduino-cli.yaml

BOARD := boards/primer20k
CORE := rtl/third_party/arlet/ALU.v rtl/third_party/arlet/cpu.v
SYSTEM := $(CORE) rtl/microtan.v rtl/tanex_via.v rtl/tandos_fdc.v
MACHINE := $(SYSTEM) rtl/text_video.v
DOCK := $(MACHINE) rtl/tmds.v $(BOARD)/dock.v
USB_VENDOR := rtl/third_party/usb_hid_host
USB := $(USB_VENDOR)/usb_hid_host.sv $(USB_VENDOR)/ukp.sv $(USB_VENDOR)/hid.sv \
	$(USB_VENDOR)/usb_hid_host_rom.v rtl/hid_ascii.v $(BOARD)/usb3317.v $(BOARD)/usb_keyboard.v
USB_ROM := $(USB_VENDOR)/usb_hid_host_rom.mem
MEDIA := $(BOARD)/media_spi.v $(BOARD)/media_probe.v $(BOARD)/media_rpc.v $(BOARD)/cassette_deck.v $(BOARD)/sector_spi.v $(BOARD)/dock_media.v $(BOARD)/boot_menu.v
PART := GW2A-LV18PG256C8/I7
FAMILY := GW2A-18

.PHONY: all images sim sim-tanbug sim-basic sim-media bitstreams blink pattern phase1 phase2 phase3 phase4 phase4-tang phase4-teensy phase5 phase5-tang phase5-teensy teensy-sram-loader boot-menu sim-boot-menu sim-tandos program tanbug tanex tanram
all: sim

images:
	$(PYTHON) scripts/images.py

build:
	mkdir -p $@

sim: images build/phase1_tb.vvp build/tmds_tb.vvp build/hid_ascii_tb.vvp build/tanex_via_tb.vvp
	$(VVP) build/phase1_tb.vvp
	$(VVP) build/tmds_tb.vvp
	$(VVP) build/hid_ascii_tb.vvp
	$(VVP) build/tanex_via_tb.vvp

build/phase1_tb.vvp: $(MACHINE) sim/phase1_tb.v | build
	$(IVERILOG) -g2012 -s phase1_tb -o $@ $^

build/tmds_tb.vvp: rtl/tmds.v sim/tmds_tb.v | build
	$(IVERILOG) -g2012 -s tmds_tb -o $@ $^

build/hid_ascii_tb.vvp: rtl/hid_ascii.v sim/hid_ascii_tb.v | build
	$(IVERILOG) -g2012 -s hid_ascii_tb -o $@ $^

build/tanex_via_tb.vvp: rtl/tanex_via.v sim/tanex_via_tb.v | build
	$(IVERILOG) -g2012 -s tanex_via_tb -o $@ $^

sim-tanbug: build/tanbug_tb.vvp
	test -n "$(ROM)" || { echo 'Supply ROM=/path/to/tanbug-v1.bin'; exit 1; }
	$(PYTHON) scripts/images.py --out build/tanbug --tanbug "$(ROM)"
	$(VVP) build/tanbug_tb.vvp

build/tanbug_tb.vvp: $(SYSTEM) sim/tanbug_tb.v | build
	$(IVERILOG) -g2012 -s tanbug_tb -o $@ $^

build/basic_tanex.vvp build/basic_tanram.vvp: $(SYSTEM) sim/basic_tb.sv | build
	$(IVERILOG) -g2012 -s basic_tb -Pbasic_tb.PROFILE='"$(PROFILE)"' -Pbasic_tb.RAM_LIMIT=$(RAM_END) -o $@ $^
build/basic_tanex.vvp: PROFILE = tanex
build/basic_tanex.vvp: RAM_END = 8192
build/basic_tanram.vvp: PROFILE = tanram
build/basic_tanram.vvp: RAM_END = 48128

sim-basic: build/basic_tanex.vvp build/basic_tanram.vvp
	test -n "$(ROM)" || { echo 'Supply ROM=/path/to/tanbug.bin and BASIC ROMs'; exit 1; }
	$(PYTHON) scripts/images.py --out build/tanex $(expansion_options)
	$(PYTHON) scripts/images.py --out build/tanram $(expansion_options)
	$(VVP) build/basic_tanex.vvp
	$(VVP) build/basic_tanram.vvp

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
phase2: tanbug
tanbug: $(USB) $(USB_ROM)
	test -n "$(ROM)" || { echo 'Supply ROM=/path/to/tanbug-v1.bin'; exit 1; }
	$(PYTHON) scripts/images.py --out build/tanbug --tanbug "$(ROM)"
	$(YOSYS) -l build/tanbug-synth.log -p 'read_verilog -sv $(DOCK) $(USB); chparam -set USB_KEYBOARD 1 -set ROM_FILE "build/tanbug/monitor.hex" dock; synth_gowin -family gw2a -top dock -json build/tanbug.json'
	$(MAKE) build/tanbug.fs

phase3: tanex
tanex: RAM_END = 8192
tanram: RAM_END = 48128
basic_options = $(if $(BASIC),--basic "$(BASIC)",$(if $(strip $(BASIC_J2)$(BASIC_H2)$(BASIC_D3)),--basic-parts "$(BASIC_J2)" "$(BASIC_H2)" "$(BASIC_D3)"))
expansion_options = --expanded --tanbug "$(ROM)" $(basic_options) $(if $(XBUG),--xbug "$(XBUG)")
tanex tanram: $(USB) $(USB_ROM)
	test -n "$(ROM)" || { echo 'Supply ROM=/path/to/tanbug.bin'; exit 1; }
	$(PYTHON) scripts/images.py --out build/$@ $(expansion_options)
	$(YOSYS) -l build/$@-synth.log -p 'read_verilog -sv $(DOCK) $(USB); chparam -set USB_KEYBOARD 1 -set RAM_LIMIT $(RAM_END) -set ROM_FILE "build/$@/monitor.hex" dock; synth_gowin -family gw2a -top dock -json build/$@.json'
	$(MAKE) build/$@.fs

phase4: phase4-teensy phase4-tang
phase4-teensy:
	$(ARDUINO_CLI) --config-file "$(TEENSY_CONFIG)" compile --fqbn teensy:avr:teensy41 \
		--build-path build/phase4-teensy firmware/phase4_media

phase4-tang: $(USB) $(USB_ROM) $(MEDIA)
	test -n "$(ROM)" || { echo 'Supply ROM=/path/to/tanbug.bin'; exit 1; }
	$(PYTHON) scripts/images.py --out build/phase4 $(expansion_options)
	$(YOSYS) -l build/phase4-synth.log -p 'read_verilog -sv $(DOCK) $(USB) $(MEDIA); chparam -set USB_KEYBOARD 1 -set RAM_LIMIT 48128 -set CASSETTE 1 -set ROM_FILE "build/phase4/monitor.hex" dock; synth_gowin -family gw2a -top dock -json build/phase4.json'
	$(MAKE) build/phase4.fs

phase5: phase5-teensy phase5-tang
phase5-teensy:
	$(ARDUINO_CLI) --config-file "$(TEENSY_CONFIG)" compile --fqbn teensy:avr:teensy41 \
		--build-path build/phase5-teensy firmware/phase4_media

phase5_options = $(expansion_options) --tandos "$(TANDOS)"
phase5-tang: $(USB) $(USB_ROM) $(MEDIA)
	test -n "$(ROM)" && test -n "$(TANDOS)" || { echo 'Supply ROM=/path/to/tanbug-v31.bin TANDOS=/path/to/tandos.bin'; exit 1; }
	$(PYTHON) scripts/images.py --out build/phase5 $(phase5_options)
	$(YOSYS) -l build/phase5-synth.log -p 'read_verilog -sv $(DOCK) $(USB) $(MEDIA); chparam -set USB_KEYBOARD 1 -set RAM_LIMIT 48128 -set TANDOS 1 -set ROM_FILE "build/phase5/monitor.hex" dock; synth_gowin -family gw2a -top dock -json build/phase5.json'
	$(MAKE) build/phase5.fs

build/blink.pnr.json: CST = $(BOARD)/blink.cst
build/blink.pnr.json: $(BOARD)/blink.cst $(BOARD)/dock.sdc
build/pattern.pnr.json build/phase1.pnr.json build/tanbug.pnr.json build/tanex.pnr.json build/tanram.pnr.json: CST = $(BOARD)/dock.cst
build/pattern.pnr.json build/phase1.pnr.json build/tanbug.pnr.json build/tanex.pnr.json build/tanram.pnr.json: $(BOARD)/dock.cst
build/tanbug.pnr.json build/tanex.pnr.json build/tanram.pnr.json: SDC = $(BOARD)/dock_usb.sdc
build/tanbug.pnr.json build/tanex.pnr.json build/tanram.pnr.json: $(BOARD)/dock_usb.sdc
build/phase4.pnr.json build/phase5.pnr.json build/boot-menu.pnr.json: CST = $(BOARD)/dock.cst
build/phase4.pnr.json build/phase5.pnr.json build/boot-menu.pnr.json: SDC = $(BOARD)/dock_usb.sdc
build/phase4.pnr.json build/phase5.pnr.json build/boot-menu.pnr.json: $(BOARD)/dock.cst $(BOARD)/dock_usb.sdc
SDC = $(BOARD)/dock.sdc

build/%.pnr.json: build/%.json $(BOARD)/dock.sdc
	$(NEXTPNR) --device $(PART) --vopt family=$(FAMILY) --vopt cst=$(CST) --freq 27 --sdc $(SDC) \
		--json $< --write $@ --report build/$*-timing.json --log build/$*-pnr.log

build/%.fs: build/%.pnr.json
	$(GOWIN_PACK) -d $(FAMILY) -o $@ $<

BITSTREAM ?= build/phase1.fs
JTAG_FREQ ?= 1000000
program: $(BITSTREAM)
	$(LOADER) -b tangprimer20k --freq $(JTAG_FREQ) $(BITSTREAM)

sim-media: build/media_probe_tb.vvp build/cassette_deck_tb.vvp
	$(VVP) build/media_probe_tb.vvp
	$(VVP) build/cassette_deck_tb.vvp

build/media_probe_tb.vvp: $(MEDIA) sim/media_probe_tb.v | build
	$(IVERILOG) -g2012 -s media_probe_tb -o $@ $^

build/cassette_deck_tb.vvp: $(MEDIA) sim/cassette_deck_tb.v | build
	$(IVERILOG) -g2012 -s cassette_deck_tb -o $@ $^

sim-tandos: build/tandos_tb.vvp
	test -n "$(ROM)" && test -n "$(TANDOS)" && test -n "$(DISK)" || { echo 'Supply ROM=..., TANDOS=..., DISK=...'; exit 1; }
	$(PYTHON) scripts/images.py --out build/phase5 $(phase5_options)
	$(VVP) build/tandos_tb.vvp +IMAGE="$(DISK)"

build/tandos_tb.vvp: $(SYSTEM) $(BOARD)/sector_spi.v sim/tandos_tb.sv | build
	$(IVERILOG) -g2012 -s tandos_tb -o $@ $^

teensy-sram-loader:
	$(ARDUINO_CLI) --config-file "$(TEENSY_CONFIG)" compile --fqbn teensy:avr:teensy41 \
		--build-property "build.flags.defs=-D__IMXRT1062__ -DTEENSYDUINO=160 -DTEENSY_SRAM_LOADER" \
		--build-path build/teensy-sram-loader firmware/phase4_media

boot-menu: build/boot-menu.fs

build/union_flag.hex build/police_box.hex: build/%.hex: scripts/boot_art.py | build
	$(PYTHON) scripts/boot_art.py $*

build/boot-menu.json: $(DOCK) $(USB) $(USB_ROM) $(MEDIA) build/font.hex build/union_flag.hex build/police_box.hex
	$(YOSYS) -l build/boot-menu-synth.log -p 'read_verilog -sv $(DOCK) $(USB) $(MEDIA); chparam -set USB_KEYBOARD 1 -set BOOT_MENU 1 dock; synth_gowin -family gw2a -top dock -json $@'

build/font.hex: scripts/images.py | build
	$(PYTHON) scripts/images.py

sim-boot-menu: build/font.hex build/union_flag.hex build/police_box.hex build/boot_menu_tb.vvp
	$(VVP) build/boot_menu_tb.vvp

build/boot_menu_tb.vvp: $(BOARD)/boot_menu.v $(BOARD)/media_rpc.v $(BOARD)/media_spi.v rtl/text_video.v sim/boot_menu_tb.v | build
	$(IVERILOG) -g2012 -s boot_menu_tb -o $@ $^
