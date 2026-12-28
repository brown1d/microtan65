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

The VIA models at `$BFC0–$BFCF` and `$BFE0–$BFEF` cover port and direction registers, interval timers and their IRQs. External pin handshakes, shift transfers and cassette behavior are still pending.

## Phase 4 — Teensy SD and SPI bring-up

The Teensy 4.1 firmware mounts its built-in microSD slot and inventories the card through its USB serial port. The Tang build keeps the TANRAM machine running and polls the Teensy for mount status and file count over J6. The Tang sends each result over the Dock's USB-JTAG UART at 115200 baud.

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
  BASIC_J2=roms/BASIC_J2.BIN BASIC_H2=roms/BASIC_H2.BIN BASIC_D3=roms/BASIC_D3.BIN
make sim-media
make program BITSTREAM=build/phase4.fs
python3 scripts/media_report.py teensy /dev/cu.usbmodemYOUR_PORT
python3 scripts/media_report.py tang /dev/cu.usbserialYOUR_UART_PORT
```

The Teensy build uses Teensyduino 1.62.0 and produces `build/phase4-teensy/phase4_media.ino.hex`. Load it with Teensy Loader after a brief Program button press. On the Teensy serial console, `L` lists the card, `R` remounts and lists it, and `P` prints SPI counters. [Teensy Loader instructions](https://www.pjrc.com/teensy/loader_cli.html)

The SPI probe uses 500 kHz, mode 0, MSB first. The Tang sends `A5 01 ID 00` in one chip-select frame. Once the Teensy raises READY, the Tang clocks a second frame with four zero bytes and receives `5A ID STATUS COUNT`. Status `01` means mounted and listed, `02` means mount failed, and `03` means the inventory was incomplete. The count includes hidden files and saturates at 255. A valid UART report starts with `SD`. A timeout prints `ER 00000000`; an invalid reply prints `ER` followed by the received word.

On the bench, the `TEENSY` volume mounted and the Teensy counted 95 files, all under `.fseventsd` and `.Spotlight-V100`. The FPGA received the same count over SPI. The card contained no Microtan tape or disk images. This diagnostic reads the filesystem without modifying it. File transfer and guest cassette playback remain to be implemented.

## Third-party RTL

The vendored [Arlet Ottens NMOS 6502 RTL](https://github.com/Arlet/verilog-6502) retains its original license notices. The module name `ALU` was changed to `arlet_alu` to avoid a collision with Gowin's hard ALU primitive. The upstream Git blobs are `ed8da62316dc16022e11a85da780e4dd8cb1c333` for `cpu.v` and `8d05fc03b0f982a556e5fb8eb9b22d0b8de1ee5a` for `ALU.v`.

The keyboard host uses the [m1nl USB HID host dual-port RTL and UKP microcode](https://github.com/m1nl/usb_hid_host/tree/dualport) under [Apache 2.0](rtl/third_party/usb_hid_host/LICENSE). Port 0 is the Dock PHY. Port 1 is held disconnected. The imported top-level RTL and ROM blobs are `38ea18ef6f79fa874ee074adac6ddb9c6ad621cb` and `4a7897b05e99df9211aa16d0d7d8fc0d11edbe11`.
