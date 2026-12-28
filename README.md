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
- The CPU-cycle cadence passed in simulation. The scope measurement and TANBUG ROM boot remain open.

### Optional TANBUG v1 boot

Supply a locally obtained 1,024-byte TANBUG v1 binary representing `$FC00–$FFFF` and run

```sh
make tanbug ROM=/absolute/path/to/tanbug-v1.bin
make program BITSTREAM=build/tanbug.fs
```

Compare the monitor's boot display with the [Microtan manual](https://www.microtan.ukpc.net/MT65Manual_1.pdf). The original ROM is a separate compatibility check and the diagnostic bitstream builds independently.

## CPU core provenance

The vendored [Arlet Ottens NMOS 6502 RTL](https://github.com/Arlet/verilog-6502) retains its original license notices. The module name `ALU` was changed to `arlet_alu` to avoid a collision with Gowin's hard ALU primitive. The upstream Git blobs are `ed8da62316dc16022e11a85da780e4dd8cb1c333` for `cpu.v` and `8d05fc03b0f982a556e5fb8eb9b22d0b8de1ee5a` for `ALU.v`.
