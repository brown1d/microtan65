# Microtan 65 FPGA implementation plan

The first milestone is a Tangerine Microtan 65 that boots on a **Sipeed Tang Primer 20K with the Dock carrier**, runs an NMOS 6502 at **0.75 MHz**, and displays live output over HDMI using **1 KiB of emulated RAM**. The original machine included its 512-byte display buffer in that 1 KiB. The Teensy 4.1 first enters the project at the cassette milestone. [Microtan history](https://www.geoff.org.uk/microtan/history/) · [Sipeed board documentation](https://wiki.sipeed.com/primer20k)

## Architecture

| Component | Responsibility |
| --- | --- |
| Tang board support | Gowin device and pin constraints, clock generation, resets, HDMI/TMDS output, USB keyboard host, and eventually the Teensy link |
| Microtan machine logic on Tang | 6502, memory decode, RAM and ROM, text generation, keyboard latch, interrupts, and later TANEX cassette and TANDOS floppy-controller behavior |
| Teensy 4.1 | Mount the SD card through its built-in native SDIO interface, manage open media files and image geometry, and serve tape bytes or disk sectors to the Tang. [PJRC Teensy 4.1 documentation](https://www.pjrc.com/store/teensy41.html) |

Keep board-specific logic in a Tang wrapper and keep the Microtan address map inside the machine module. Give the platform three small interfaces: a timed RGB pixel stream, physical key events with modifiers and press/release state, and an asynchronous media request/response link. The Microtan converts those key events to its ASCII latch and generates its own raster. A future RM 380Z build can reuse the same board support and Teensy file service while supplying its own Z80, memory and I/O decode, keyboard behavior, video generator, and disk controller. Use separate bitstreams per machine initially. Keep RAM behind a simple interface and revisit external DDR3 only if implementation reports show a need. [RM 380Z overview](https://en.wikipedia.org/wiki/Research_Machines_380Z) · [Science Museum 380Z collection record](https://collection.sciencemuseumgroup.org.uk/objects/co62677)

## Phase 1 — CPU, 1 KiB RAM, and HDMI on Tang alone

1. **Prove the carrier and display path.** Record the Dock revision, FPGA part, reference clock, Gowin tool version, and pin constraints. Program a blink build and a static test-pattern build through JTAG. Use the Sipeed Dock examples to validate reset and TMDS pin assignments. Target 640×480p60 DVI-compatible video over the HDMI connector and verify monitor lock with the actual display. [Sipeed reference projects](https://github.com/sipeed/TangPrimer-20K-example)
2. **Bring up the 6502 and decode.** Evaluate an existing NMOS 6502 RTL core, such as Arlet's synchronous-memory core, for license, decimal arithmetic, interrupt behavior, and bus timing. Use a clock enable from the system clock, with a divide-by-36 enable if the fitted reference is 27 MHz. Qualify memory and I/O side effects once per emulated bus cycle. Map zero page and stack at $0000–$01FF and video RAM at $0200–$03FF. Use a 1 KiB monitor ROM at the top of memory with reset vectors at $FFFC–$FFFD. Implement the original standalone RAM and ROM mirroring and the monitor-visible I/O decode from the manual. [Arlet 6502](https://github.com/Arlet/verilog-6502) · [Microtan system manual, memory mapping](https://www.microtan.ukpc.net/MT65Manual_1.pdf#page=21)
3. **Prove CPU-to-screen operation.** Use dual-port video RAM and an original diagnostic ROM that checks RAM and writes an evolving pattern to the 32×16 text display. Start with an openly licensed or original glyph set. Add a board-button reset. Boot a locally provided TANBUG v1 ROM as a separate compatibility check. Keep proprietary ROM dumps out of version control and document expected sizes, mappings, and checksums when fixtures are available. [TANBUG firmware versions](https://www.microtan.ukpc.net/pageFirmware.html)

**Exit check:** With only the Tang, its power/programming connection, and HDMI attached, power up to a stable display that changes in response to CPU writes. Verify reset-vector fetch, RAM aliases, stack use, and display writes in simulation. Measure 750 kHz CPU-cycle cadence at a debug pin or with the FPGA analyzer, and repeat reset and cold boot on hardware. Record the TANBUG boot result separately if its ROM is available.

## Phase 2 — USB keyboard on Tang

Bring up USB host mode on the Dock's USB3317 ULPI path in a standalone test build. Sipeed's USB serial example is a PHY reference. Prove host enumeration and interrupt-IN polling with one wired HID boot-protocol keyboard before integrating it. If the ULPI host path stalls development, evaluate a Tang-controlled USB host peripheral while keeping keyboard ownership on the Tang. Map typed characters and control keys to the Microtan ASCII latch, including keyboard-ready/IRQ and the acknowledge write at $BFF0. Add delayed NMI support for TANBUG single-step as a separate bus-timing check. [Dock USB reference](https://github.com/sipeed/TangPrimer-20K-example) · [Microtan I/O map](https://www.geoff.org.uk/microtan/memory_map.htm)

**Exit check:** From USB, use TANBUG to examine and change RAM and run a short program. Verify that unplugging and reconnecting the keyboard restores input. The Teensy is still absent.

## Phase 3 — TANEX expansion and BASIC

Keep the standalone 1 KiB build as a regression target. Add a TANEX configuration with 8 KiB total RAM at $0000–$1FFF and its expanded decode. Replace the standalone mirroring in that configuration. Map the chosen TANBUG, BASIC, and XBUG firmware by version, including the BASIC window at $C000–$E7FF and XBUG at $F000–$F7FF. Add the VIA behavior required by the chosen ROMs. Add a larger TANRAM-backed profile after BASIC works. Reserve the TANDOS ROM, RAM, and I/O windows in the disk profile so that adding RAM cannot shadow them. Check block RAM use and timing after each expansion. [TANEX manual](https://www.geoff.org.uk/microtan/documentation/manuals/tanex/) · [Expanded memory map](https://www.geoff.org.uk/microtan/memory_map.htm)

**Exit check:** Start BASIC from the keyboard using the selected monitor's documented command, enter and list a short program, and run it repeatedly. Verify the reported free memory and the usable RAM boundaries for each configuration. [Monitor commands](https://www.geoff.org.uk/microtan/documentation/technical-reference/monitor-commands/)

## Phase 4 — Teensy SD and simulated cassette

Start with a short 3.3 V SPI link, Tang as master and Teensy as slave, after verifying the selected Dock pins and bank voltage. Use a common ground and a ready GPIO so SD work can run outside the SPI interrupt handler. First prove the Teensy can read a fixture from SDIO. Then add protocol version discovery, request IDs, bounded payloads, explicit status, and timeouts. Use a simulated media backend to test the Tang without hardware. Keep SD stalls outside the 6502 clock and prebuffer tape data before playback. [Sipeed board electrical details](https://wiki.sipeed.com/primer20k) · [PJRC pinout](https://www.pjrc.com/teensy/card11b_rev4_web.pdf)

Support one documented Microtan tape-dump format first, such as the legacy emulator's Microtan .TAP format. Validate its filename, address range, and payload length against a known fixture. Let the user select a tape through a development console initially. Keep cassette timing in the Tang and feed a synthesized input to the TANEX VIA so the guest can load through a normal XBUG command. Start with one documented tape speed. A direct RAM import can help debug the link, while the phase gate requires a guest-driven load. [XBUG manual](https://www.geoff.org.uk/microtan/documentation/manuals/xbug/) · [Microtan tape-dump format](https://www.geoff.org.uk/microtan/emulators/legacy-windows/)

**Exit check:** Select a fixture on SD, load it from XBUG, verify the target bytes, and run it. Missing media, malformed files, and stalled reads should return a recoverable error. BASIC cassette commands and tape saving can follow the first working load.

## Phase 5 — TANDOS floppy images

Choose a documented TANDOS board revision, compatible TANBUG/TANDOS ROM set, and one raw image geometry. The Tang owns the WD1793-style guest registers at $BF90–$BF93, board control/status at $BF94, ROM/RAM decode, and guest-visible busy, DRQ, and interrupt timing. Confirm all ROM windows for the chosen board, including the DBASIC extension where applicable. The Teensy translates track, side, and sector to image offsets and performs bounded sector I/O. Prefetch a whole read sector before raising guest DRQ. Buffer write data and surface backend failures through controller status. Begin with a single read-only drive, then enable writes against a scratch image. [TANDOS reference manual](https://www.microtan.ukpc.net/Microtan-R/TANDOSManual.pdf#page=11) · [Reference emulator disk behavior](https://www.geoff.org.uk/microtan/emulators/current/)

**Exit check:** Boot to the documented TANDOS prompt, list the directory, and load a file from the known image. In the writable milestone, save a file to a scratch image, flush, remount, and reload it. Verify read-only and missing-media status. Add further drive geometries, low-level formatting, and DBASIC as follow-on compatibility work.

## Work to start with

1. Create the Dock target and record the carrier revision, tool version, and clock.
2. Build and program the blink and HDMI pattern images. Record the display mode that locks on the bench.
3. Select the NMOS 6502 core and build the diagnostic ROM, simulated address decoder, and text RAM path.
4. Program the first integrated bitstream and capture the reset-to-display result, measured CPU cadence, and Gowin timing/resource report.

Retain the Phase 1 hardware smoke check and simulation fixtures as the regression baseline for every later build.
