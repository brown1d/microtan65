# Microtan 65 on Tang Primer 20K

Phase 1 targets the Sipeed Tang Primer 20K **Dock** and its GW2A-LV18PG256C8/I7. It runs an NMOS 6502 core from a 750 kHz enable derived from the 27 MHz oscillator. 512 bytes of main RAM and 512 bytes of text RAM make up the 1 KiB machine. The HDMI connector carries a 640×480p60 DVI-compatible video stream at a 25.2 MHz pixel clock. The built-in diagnostic checks mirrored RAM, ROM and stack operation, then uses emulated video RAM to draw a pass/fail banner and a changing `0`/`1` below the banner.

| Address | Phase 1 behavior |
| --- | --- |
| `$0000–$7FFF` | The base 1 KiB repeats every 1 KiB. The second half of each mirror is the display RAM, canonically `$0200–$03FF`. |
| `$8000–$BFFF` | Text-only bring-up I/O. The idle keyboard read returns no key or pending interrupt. Other reads return `$FF`. |
| `$C000–$FFFF` | The 1 KiB monitor repeats every 1 KiB. The ROM's vectors are visible at `$FFFA–$FFFF`. |

The diagnostic and the uppercase glyphs are supplied as source in [scripts/images.py](scripts/images.py). USB keyboard input, keypad scanning, chunky graphics and delayed NMI are outside the Phase 1 diagnostic. See [PLAN.md](PLAN.md) for later phases.

## Simulate and build

Use Python 3, Icarus Verilog, and an [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) release with Yosys, nextpnr-himbaechel for Gowin, Apicula's `gowin_pack`, and openFPGALoader. From the repository root run

```sh
make sim
make bitstreams
```

The three bitstreams are `build/blink.fs`, `build/pattern.fs`, and `build/phase1.fs`. Yosys and place-and-route logs and timing reports are written alongside them. The Icarus benches cover reset-vector fetch, CPU enable cadence, stack and mirrored-memory checks through the diagnostic, CPU-written raster pixels, sync/blanking, warm reset, and TMDS symbol encoding.

The first bench build used OSS CAD Suite 2026-12-28, with Yosys 0.72+141, nextpnr 0.11.1-247 and openFPGALoader 1.2.0. On the development Mac the suite is available by running `source build/toolchain/oss-cad-suite/environment` in Bash.

## Bench sequence

1. Use the Dock port marked USB-JTAG and attach an HDMI display. Record the exact Dock revision and switch positions. Follow Sipeed's instructions for that revision. [Sipeed Dock documentation](https://wiki.sipeed.com/primer20k)
2. Run `openFPGALoader -b tangprimer20k --detect --freq 1000000`. Program each image into configuration SRAM in sequence.

   ```sh
   make program BITSTREAM=build/blink.fs
   make program BITSTREAM=build/pattern.fs
   make program
   ```

3. Check for a blinking LED at N16, then a stable red/green/blue pattern, then `MICROTAN 65 RAM OK` with the changing digit. The integrated build uses the active-low pushbutton at T2 for reset. Confirm the banner returns after reset. For a cold start with a JTAG-loaded image, cycle power and reload the SRAM bitstream before checking the display.
4. Measure the CPU-cycle probe at P11, Dock PMOD J12 pin 10 (D0), against ground. The expected waveform is a 27 MHz clock-wide pulse every 36 clocks, approximately 37 ns high and 1.333 μs between rising edges. Record the display mode and FPGA timing/resource reports.

### Bench results

- The SIPEED USB-JTAG adapter detected the Gowin GW2A device, and all three images loaded into SRAM at 1 MHz JTAG.
- The attached display showed the red, green, and blue bars. The integrated image showed `MICROTAN 65 RAM OK` with an alternating digit after the initial load, after a button reset, and after a Dock power cycle followed by an SRAM reload.
- Both native Icarus testbenches passed. Place and route reported 42.61 MHz on the 27 MHz system clock domain and 101.17 MHz on the 25.2 MHz pixel clock domain. The integrated build uses 3,345 LUT4s and three block RAMs.
- The CPU-cycle cadence passed in simulation. The scope measurement remains open.

## Phase 2 — TANBUG and USB keyboard

Use the Dock's user USB-C port in host mode with a wired USB HID keyboard and a USB-C host adapter. Use the USB-JTAG port for programming. The FPGA initializes the Dock's USB3317 in 6-pin serial mode and runs the HID host in the PHY's 60 MHz clock domain. The LED at N14 lights when the host has enumerated a device. [Sipeed Dock documentation](https://wiki.sipeed.com/primer20k) · [USB3317 serial-mode reference](https://github.com/kami4ka/tang_computer/blob/main/gateware/usb_host.py)

Supply a local standalone TANBUG v1 ROM. The build accepts either a 1,024-byte binary mapped at `$FC00–$FFFF` or a 2,048-byte 2716 dump with a blank lower half. The bench build uses the upper half of `roms/TANBUGv1_2716.BIN`.

```sh
make phase2 ROM=roms/TANBUGv1_2716.BIN
make sim-tanbug ROM=roms/TANBUGv1_2716.BIN
make program BITSTREAM=build/tanbug.fs
```

The US key map sends uppercase letters, shifted punctuation, and Control+A through Control+Z. Main Enter sends carriage return. Keypad Enter and Ctrl+J send linefeed for sequential memory entry. At `$BFF3`, bit 7 is keyboard-ready, and the other bits are ASCII. A write to `$BFF0` clears the pending keyboard interrupt. A write to `$BFF1` schedules the delayed NMI used by single-step. [Microtan system manual](https://www.geoff.org.uk/microtan/documentation/manuals/system-manual/) · [MAME Microtan timing reference](https://github.com/mamedev/mame/blob/master/src/mame/tangerine/microtan_m.cpp)

The bench keyboard listed ROM bytes with `LFC00,1`, entered `A9 5A 00` at `$0100`, and ran the program with `G100`. TANBUG reported the accumulator as `5A`. Keyboard input returned after an unplug/replug without a Dock reset. The Icarus tests also passed TANBUG's `S`, `G` and `P` single-step sequence. Place and route met the 27 MHz system, 25.2 MHz pixel and 60 MHz USB clock constraints.

## Phase 3 — TANEX, TANRAM and BASIC

The expanded profiles use the TANEX address decode. The 1 KiB standalone builds retain their original mirroring and remain available through `make phase1` and `make phase2`.

| Profile | RAM window | BASIC free bytes after cold start |
| --- | --- | ---: |
| TANEX | `$0000–$1FFF` (8 KiB) | 7,167 |
| TANEX + TANRAM | `$0000–$BBFF` (47 KiB) | 47,103 |

Both profiles include the 512-byte screen RAM at `$0200–$03FF`. BASIC J2, H2 and D3 map to `$C000–$CFFF`, `$D000–$DFFF` and `$E000–$E7FF`. The 2 KiB D3 dump leaves `$E800–$EFFF` empty. The optional XBUG window is `$F000–$F7FF`, and TANBUG occupies `$F800–$FFFF`. The build mirrors a standalone 1 KiB TANBUG within that final window. The TANRAM range ends before the `$BC00–$BFFF` I/O window. A future disk profile can give its TANDOS ROM and work RAM precedence over the overlapping TANRAM addresses. [TANEX manual](https://www.geoff.org.uk/microtan/documentation/manuals/tanex/) · [Microtan firmware socket map](https://www.microtan.ukpc.net/pageFirmware.html)

Build the two images and run the regression with the local ROMs.

```sh
make phase3 tanram sim-basic \
  ROM=roms/TANBUGv1_2716.BIN \
  BASIC_J2=roms/BASIC_J2.BIN BASIC_H2=roms/BASIC_H2.BIN BASIC_D3=roms/BASIC_D3.BIN
make program BITSTREAM=build/tanram.fs
```

A combined 10 KiB BASIC image can be supplied as `BASIC=/path/to/basic.bin`. Add `XBUG=/path/to/xbug.bin` to map a local 2 KiB XBUG ROM. The bench images use TANBUG v1 and the three supplied BASIC ROMs.

At TANBUG, enter `GE2ED` and accept the defaults for memory size and terminal width. On the TANRAM image BASIC scans more memory before displaying the second prompt. Enter `10 PRINT 2+3`, then use `LIST` and `RUN`. Both profiles ran the program and printed `5` on the Dock. Simulation confirmed the free-memory counts, repeated runs and the RAM, ROM and VIA boundaries. [Microtan BASIC user manual](https://bbproj.org/files/computer/machine-microtan-65/m65-basic-manual.pdf#page=5)

The VIA models at `$BFC0–$BFCF` and `$BFE0–$BFEF` cover port and direction registers, interval timers and their IRQs. Phase 4 adds cassette input on the first VIA's CB2 pin.

## Phase 4 — Cassette playback from microSD

The Teensy 4.1 reads a cassette WAV from its built-in microSD slot and serves packed signal levels to the Tang over J6. The Tang buffers those levels and supplies the 22,050 Hz playback clock to the emulated TANEX cassette input. XBUG loads the program through the guest's VIA at the normal 0.75 MHz CPU speed.

| Signal | Dock J6 | Teensy 4.1 |
| --- | --- | --- |
| SCK | 5 (B12) | 13 |
| MOSI | 6 (C12) | 12, SDI |
| MISO | 7 (B13) | 11, SDO |
| CS, active low | 8 (A14) | 10 |
| READY, active high | 9 (B14) | 14 |
| Ground | 3 or 4 | GND |

Use 3.3 V logic, short wires and a common ground. Power each board through its own USB device connector and leave the power rails disconnected between boards. [Dock J6 pinout](https://github.com/terenceang/tang-primer-20k-starter/blob/main/docs/pinout.md#rgb-lcd-480272-rgb565--pmods-j5j6) · [Teensy 4.1 pinout](https://www.pjrc.com/teensy/card11b_rev4_web.pdf)

```sh
make phase4-teensy TEENSY_CONFIG=build/teensy-toolchain/arduino-cli.yaml
make phase4-tang ROM=roms/TANBUGv1_2716.BIN \
  BASIC_J2=roms/BASIC_J2.BIN BASIC_H2=roms/BASIC_H2.BIN BASIC_D3=roms/BASIC_D3.BIN \
  XBUG=roms/XBUG5_3.INT
make sim-media
make program BITSTREAM=build/phase4.fs
```

Use the archived XBUG 5.3 Intel HEX file at the `XBUG` path. The Teensy build uses Teensyduino 1.62.0 and produces `build/phase4-teensy/phase4_media.ino.hex`. Load it with Teensy Loader after a brief Program button press. On the Teensy serial console, `L` lists the card, `R` remounts and lists it, and `P` prints SPI counters. [Microtan firmware archive](https://www.microtan.ukpc.net/pageFirmware.html) · [Teensy Loader instructions](https://www.pjrc.com/teensy/loader_cli.html)

1. Copy `LIFE.wav` to the SD card root. With the card in the Teensy, select it with `python3 scripts/media_report.py tape /dev/cu.usbmodemYOUR_PORT --wave /LIFE.wav`.
2. At TANBUG, type `F` and press Enter to enter XBUG. Type `F,LIFE` and press Enter to wait for the FAST recording. [XBUG manual](https://www.microtan.ukpc.net/XBugManual.pdf#page=11)
3. Start playback with `python3 scripts/media_report.py tape /dev/cu.usbmodemYOUR_PORT --play`. The Dock's USB-JTAG UART reports playback start, completion, or error at 115200 baud. To watch those events, run `python3 scripts/media_report.py deck /dev/cu.usbserialYOUR_UART_PORT --timeout 30` in a second terminal before starting playback.
4. XBUG reports `LIFE.A  00B0`. Enter `G00B0` at TANBUG to run the loaded program. LIFE clears the screen and waits for input. Press `A` to place a live cell. Use `L` and `R` to move left and right, `M` and `D` to move up and down, and `G` to start evolving the pattern.

On the bench, the Dock reported playback complete, XBUG displayed the load address, and LIFE responded to movement and placed live cells on the HDMI display.

Playback is read-only and accepts mono, 22,050 Hz RIFF/WAV in signed PCM16, signed PCM32, or IEEE float32, with up to 524,288 samples (about 23.8 seconds). The Teensy rejects an invalid file at selection. After a playback error, restart the XBUG load command and queue playback again.

The SPI link runs at 500 kHz, mode 0, MSB first. Each request is one chip-select frame of `A5 COMMAND ID ARGUMENT`. The Tang waits for READY, then clocks four zero bytes in a second frame to read `5A ID DATA_HI DATA_LO` or an error headed by `E5`. Commands `10`, `11`, and `12` poll, open, and release a playback selection. Commands `80` through `FF` encode the top seven bits of the packed word offset, with the low byte in the argument. The earlier SD inventory probe uses command `01` on the same link.

## Phase 5 — TANDOS floppy images on microSD

This profile runs TANBUG 3.1 with the TANDOS 1.0 ROM. The Tang maps the DBASIC ROM at `$A800–$AFFF`, the TANDOS ROM at `$B000–$B7FF`, work RAM at `$B800–$BBFF`, and the controller registers at `$BF90–$BF94`. The Teensy reads and writes SD sectors. The Tang buffers a complete sector before read DRQ and collects a complete sector before sending a write to the Teensy. Cassette playback and floppy access share the Phase 4 SPI wiring. [TANDOS hardware and ROM map](https://www.microtan.ukpc.net/Microtan-R/TANDOSManual.pdf#page=11)

Place the original TANBUG 3.1 binary and the physical 4 KiB TANDOS 1.0 EPROM dump in `roms/`. Use the raw TANDOS master image as the read-only test fixture and give it a separate filename on microSD, such as `TANDOS.IMG`. The documented master fixture has 80 tracks and 10 sectors per track. [ROM archive](https://www.microtan.ukpc.net/pageFirmware.html) · [TANDOS master image and format notes](https://github.com/geo255/microtan65/blob/main/docs/TANDOS.md)

```sh
make phase5 ROM=roms/TANBUGv31.BIN TANDOS=roms/TANDOSv1_0.BIN \
  BASIC_J2=roms/BASIC_J2.BIN BASIC_H2=roms/BASIC_H2.BIN BASIC_D3=roms/BASIC_D3.BIN \
  XBUG=roms/XBUG5_3.INT
make program BITSTREAM=build/phase5.fs
python3 scripts/media_report.py disk /dev/cu.usbmodemYOUR_PORT --image /TANDOS.IMG
```

Load `build/phase5-teensy/phase4_media.ino.hex` onto the Teensy with the same loader as Phase 4. On the HDMI display, wait for TANBUG's `0>` prompt, type `DIR`, and press Enter. The master lists `V1DRV0` and utilities including `DSAVE`, `DZAP`, and `DBASIC`. Enter `DLOAD DZAP` to load and start the sector editor. Mounts default to read-only. Select the image again after a Teensy reset. The Tang bitstream is loaded into SRAM. Run the programming command again if the Dock returns to its startup color bars. [TANDOS testing procedure](https://www.microtan.ukpc.net/Microtan-R/TANDOSManual.pdf#page=8)

Use `--drive 1 --image /SCRATCH.IMG --writable` to mount a writable copy as `1:` while leaving the system disk on `0:`. In TANBUG, `DIR 1:` lists the scratch disk. In DBASIC, `DSAVE "1:DEMO"` writes a BASIC program to that disk and `DLOAD "1:DEMO"` loads it. Use `--drive 1 --eject` to eject it. Both drives support raw single-sided images with 35, 40, or 80 tracks, 9 or 10 sectors per track, and 256 bytes per sector. Images start at track 0, sector 1 and store each track's sectors consecutively. Track formatting and direct HFE mounting are outside this profile.

The shared link uses the Phase 4 frame format. `20–27` stage a sector read and `30` reads a staged 16-bit word by index. `40–47` begin a sector write, `35` appends one byte, and `36` commits and syncs a full 256-byte sector. Bit 2 of the open command selects drive `1:`. The command's low two bits and the argument byte carry the logical block number. Commands `38` and `39` report geometry for drives `0:` and `1:` respectively, with writable in bit 15, tracks in bits 14–8, and sectors per track in bits 3–0.

On the bench, the master listed its directory and launched DZAP. The scratch image retained `P5TEST.BIN` across eject, read-only remount, and reload.

The archived master’s `DBASIC` program expects an additive checksum of `$26` over `$C000–$EFFF`. The documented Phase 5 BASIC ROMs with an empty E2 socket produce `$DD`. `scripts/dbasic_image.py` validates the original master and the exact Phase 5 ROM window, then makes a separate disk copy with the expected checksum updated. The original disk and ROM files are preserved.

```sh
python3 scripts/dbasic_image.py /path/to/tandos_master.img build/phase5/monitor.hex build/phase5/DBASIC.IMG
python3 scripts/media_report.py disk /dev/cu.usbmodemYOUR_PORT --image /DBASIC.IMG
```

Copy `DBASIC.IMG` to the SD card root before mounting. At `0>`, enter `DBASIC`, then press Enter at `MEMORY SIZE?` and `TERMINAL WIDTH?`. The master’s system definition sets the default BASIC memory size. [TANDOS DBASIC manual](https://www.microtan.ukpc.net/Microtan-R/TANDOSManual.pdf#page=12)

Run the original-ROM regression with the full Phase 5 firmware set.

```sh
make sim-tandos ROM=roms/TANBUGv31.BIN TANDOS=roms/TANDOSv1_0.BIN \
  BASIC_J2=roms/BASIC_J2.BIN BASIC_H2=roms/BASIC_H2.BIN BASIC_D3=roms/BASIC_D3.BIN \
  XBUG=roms/XBUG5_3.INT DISK=/path/to/tandos_master.img
```

## Dock power-on menu

The Dock menu lists up to 64 `.FS` files from the root of the Teensy's microSD card in alphabetical order. Use the Up and Down arrows to move, Enter to load the selected core, and R to rescan the card. The Union Jack is in the upper-right corner and the blue police telephone box is in the lower-right corner. The selected core runs in FPGA SRAM. Press the Dock's reconfigure button or power-cycle the Dock to return to the menu.

If the menu stays at `WAITING FOR TEENSY`, check the J6 media link. The Teensy serial console accepts `P` for SPI counters and `Q` for a 1.4-second input measurement. Clock and data activity with no `PCS` pulses points to the chip-select connection from Dock J6 pin 8 (A14) to Teensy pin 10. The menu retries while the link is unavailable.

Build the FPGA menu with `make boot-menu` and the Teensy firmware with `make teensy-sram-loader`. Install the Teensy firmware and keep the Phase 5 J6 wiring. For normal menu use, connect the Dock's USB-JTAG port to the Teensy USB-host adapter. The computer is optional after both boards have been programmed.

With USB-JTAG connected to the Mac and the OSS CAD Suite loaded, test the image in SRAM and then write it to the Dock's external flash:

```sh
make program BITSTREAM=build/boot-menu.fs
openFPGALoader -b tangprimer20k --freq 1000000 --write-flash --verify build/boot-menu.fs
```

On this Dock, the bundled programmer reported FTDI timeouts during the flash write. The local recovery build at `build/boot-flash-tool/bin/openFPGALoader` completed the same command using a 2 MHz flash clock and 128-byte pages, then verified the image by read-back. The pre-update boot region is saved in `build/dock-original-boot.bin`.

Use uncompressed, board-compatible GW2A-18 bitstreams. Invalid images stay in the menu and show an error. If a JTAG programming failure occurs after the transfer starts and the bridge still responds, the Teensy requests a reload from boot flash. [Sipeed flash programming guide](https://wiki.sipeed.com/hardware/en/tang/common-doc/flash-in-linux) · [College of Arms Union Flag artwork specification](https://www.college-of-arms.gov.uk/images/downloads/Union_Flag_2-1_guide_v3.pdf)

## Loading Phase 5 from the Teensy into FPGA SRAM

The optional Teensy SRAM-loader build keeps the SD media service and adds a USB-host driver for the Dock's onboard JTAG debugger. The Teensy reads `/PHASE5.FS` directly from its built-in microSD slot and programs configuration SRAM. Its ordinary USB connection can carry a load command and status messages. The existing J6 SPI link continues to serve tapes and disks.

1. Build with `make teensy-sram-loader` and install `build/teensy-sram-loader/phase4_media.ino.hex` on the Teensy. Copy the known working `build/phase5.fs` to `PHASE5.FS` in the root of its SD card.
2. Connect an adapter to the Teensy 4.1 USB-host header. Move the Dock's USB-JTAG cable from the computer to this adapter, and keep the Teensy's regular USB cable connected to the computer for the serial console. The Dock's HDMI and existing J6 wiring can stay connected. [PJRC USB-host adapter](https://www.pjrc.com/store/cable_usb_host_t36.html) · [Sipeed Dock documentation](https://wiki.sipeed.com/primer20k)
3. Probe the chain, then request the SRAM load.

```sh
python3 scripts/media_report.py fpga /dev/cu.usbmodemYOUR_PORT
python3 scripts/media_report.py fpga /dev/cu.usbmodemYOUR_PORT --load --timeout 90
```

The probe should report GW2A-18 ID `0000081B`. A completed load reports `FPGA SRAM DONE` and the FPGA user code. The verified Phase 5 image has user code `0000F43C` and boots to TANBUG's `0>` prompt. A power cycle restores the flash boot image. This loader accepts uncompressed Gowin `.fs` files built for the GW2A-18 and uses the fixed SD filename `PHASE5.FS` for this proof. [Gowin SRAM programming reference](https://github.com/trabucayre/openFPGALoader/blob/v1.2.0/src/gowin.cpp)

On the bench, the Dock USB-JTAG cable was connected to the Teensy host port and absent from the Mac. The Teensy decoded 907,418 configuration bytes from microSD, reported `STATUS=00006020 USERCODE=0000F43C`, and TANBUG appeared over HDMI.

## Third-party RTL

The vendored [Arlet Ottens NMOS 6502 RTL](https://github.com/Arlet/verilog-6502) retains its original license notices. The module name `ALU` was changed to `arlet_alu` to avoid a collision with Gowin's hard ALU primitive. The core also accepts a TANDOS set-overflow pulse and initializes X for TANBUG 3.1's power-on delay. The upstream Git blobs are `ed8da62316dc16022e11a85da780e4dd8cb1c333` for `cpu.v` and `8d05fc03b0f982a556e5fb8eb9b22d0b8de1ee5a` for `ALU.v`.

The keyboard host uses the [m1nl USB HID host dual-port RTL and UKP microcode](https://github.com/m1nl/usb_hid_host/tree/dualport) under [Apache 2.0](rtl/third_party/usb_hid_host/LICENSE). Port 0 is the Dock PHY. Port 1 is held disconnected. The imported top-level RTL and ROM blobs are `38ea18ef6f79fa874ee074adac6ddb9c6ad621cb` and `4a7897b05e99df9211aa16d0d7d8fc0d11edbe11`.
