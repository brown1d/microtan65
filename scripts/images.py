"""Build the 1 KiB diagnostic monitor and an original 5x7 text font."""
import argparse
from pathlib import Path


def diagnostic():
    # An original 6502 program, assembled directly into the board's 1 KiB ROM.
    rom = bytearray()
    labels = {}
    fixups = []

    def emit(*values):
        rom.extend(values)

    def label(name):
        labels[name] = 0xFC00 + len(rom)

    def target(opcode, name, *, relative=False):
        emit(opcode)
        fixups.append((len(rom), name, relative))
        emit(*(0,) if relative else (0, 0))

    label("reset")
    emit(0x78, 0xD8)          # SEI; CLD
    emit(0xA2, 0xFF, 0x9A)    # LDX #$FF; TXS
    emit(0xA2, 0x00)          # LDX #0
    label("fill")
    emit(0x8A)                # TXA
    emit(0x95, 0x00)          # STA $00,X
    emit(0x49, 0x55)          # Use a different pattern on each page.
    emit(0x9D, 0x00, 0x01)    # STA $0100,X
    emit(0x49, 0xFF)          # EOR #$FF
    emit(0x9D, 0x00, 0x02)    # STA $0200,X
    emit(0x49, 0x55)          # EOR #$55
    emit(0x9D, 0x00, 0x03)    # STA $0300,X
    emit(0xE8)                # INX
    target(0xD0, "fill", relative=True)

    label("verify")
    emit(0x8A)                # TXA
    for page, mask in ((0x04, 0), (0x7D, 0x55), (0x06, 0xFF), (0x7F, 0x55)):
        if mask:
            emit(0x49, mask)  # EOR #mask
        emit(0xDD, 0x00, page)  # CMP mirrored RAM page,X
        target(0xD0, "fail", relative=True)
    emit(0xE8)                # INX
    target(0xD0, "verify", relative=True)

    emit(0xAD, 0x00, 0xC0)    # LDA $C000, mirrored ROM
    emit(0xC9, 0x78)          # CMP #$78, SEI at reset
    target(0xD0, "fail", relative=True)
    emit(0xA9, 0xA5, 0x48)    # LDA #$A5; PHA
    emit(0xA9, 0x00, 0x68)    # LDA #0; PLA
    emit(0xC9, 0xA5)          # CMP #$A5
    target(0xD0, "fail", relative=True)
    emit(0xA0, 0x00)          # LDY #0 (pass flag)
    target(0x4C, "screen")

    label("fail")
    emit(0xA0, 0x01)          # LDY #1 (fail flag)
    label("screen")
    emit(0xA2, 0x00, 0xA9, 0x20)  # LDX #0; LDA #' '
    label("clear")
    emit(0x9D, 0x00, 0x02, 0x9D, 0x00, 0x03, 0xE8)
    target(0xD0, "clear", relative=True)

    emit(0x98)                # TYA
    target(0xD0, "failed_message", relative=True)
    emit(0xA2, 0x00)          # LDX #0
    label("print_pass")
    target(0xBD, "pass_text") # LDA pass_text,X
    target(0xF0, "animate", relative=True)
    emit(0x9D, 0xA4, 0x02, 0xE8)
    target(0xD0, "print_pass", relative=True)

    label("animate")
    emit(0xA9, ord("0"), 0x8D, 0xD0, 0x02)
    emit(0xA2, 0x10)          # Brief initial delay for the first pulse.
    label("pulse")
    emit(0xA0, 0x00)          # LDY #0
    label("delay")
    emit(0x88)                # DEY
    target(0xD0, "delay", relative=True)
    emit(0xCA)                # DEX
    target(0xD0, "delay", relative=True)
    emit(0xAD, 0xD0, 0x02, 0x49, 0x01, 0x8D, 0xD0, 0x02)
    emit(0xA2, 0x00)          # LDX #0 for a ~0.44 s steady interval.
    target(0x4C, "pulse")

    label("failed_message")
    emit(0xA2, 0x00)          # LDX #0
    label("print_fail")
    target(0xBD, "fail_text")
    target(0xF0, "stop", relative=True)
    emit(0x9D, 0xA4, 0x02, 0xE8)
    target(0xD0, "print_fail", relative=True)
    label("stop")
    target(0x4C, "stop")

    label("pass_text")
    emit(*b"MICROTAN 65 RAM OK\0")
    label("fail_text")
    emit(*b"MICROTAN 65 RAM FAIL\0")

    for offset, name, relative in fixups:
        destination = labels[name]
        if relative:
            delta = destination - (0xFC00 + offset + 1)
            rom[offset] = delta.to_bytes(1, signed=True)[0]
        else:
            rom[offset:offset + 2] = destination.to_bytes(2, "little")

    if len(rom) > 1018:
        raise ValueError("Diagnostic overlaps the vector table")
    rom.extend(b"\xea" * (1018 - len(rom)))
    for name in ("stop", "reset", "stop"):
        rom.extend(labels[name].to_bytes(2, "little"))
    return rom


# One hexadecimal byte per five-bit row, top to bottom.
GLYPHS = {
    " ": "00000000000000", "!": "04040404040004",
    '"': "0a0a0000000000", "#": "0a1f0a0a1f0a00", "$": "040f140e051e04",
    "%": "19190204081313", "&": "0c12140815120d", "'": "04040800000000",
    "(": "02040808080402", ")": "08040202020408", "*": "00150e1f0e1500",
    "+": "0004041f040400", ",": "00000000000408", "-": "0000001f000000",
    ".": "00000000000004", "/": "01010204081010",
    "0": "0e11131519110e", "1": "040c040404040e", "2": "0e11010204081f",
    "3": "1e01010601111e", "4": "02060a121f0202", "5": "1f10101e01011e",
    "6": "0608101e11110e", "7": "1f010204080808", "8": "0e11110e11110e",
    "9": "0e11110f01020c", ":": "00040000040000", ";": "00040000040800",
    "<": "02040810080402", "=": "00001f001f0000", ">": "08040201020408",
    "?": "0e110102040004", "@": "0e11151716100f",
    "A": "0e11111f111111", "B": "1e11111e11111e", "C": "0f10101010100f",
    "D": "1e11111111111e", "E": "1f10101e10101f", "F": "1f10101e101010",
    "G": "0e11101711110e", "H": "1111111f111111", "I": "0e04040404040e",
    "J": "0702020212120c", "K": "11121418141211", "L": "1010101010101f",
    "M": "111b1515111111", "N": "11191915131311", "O": "0e11111111110e",
    "P": "1e11111e101010", "Q": "0e11111115120d", "R": "1e11111e141211",
    "S": "0f10100e01011e", "T": "1f040404040404", "U": "1111111111110e",
    "V": "11111111110a04", "W": "11111115151b11", "X": "11110a040a1111",
    "Y": "11110a04040404", "Z": "1f01020408101f", "[": "0e08080808080e",
    "\\": "10100804020101", "]": "0e02020202020e", "^": "040a1100000000",
    "_": "0000000000001f", "|": "04040404040404", "~": "00000d16000000",
}


def font():
    result = bytearray()
    for code in range(128):
        char = chr(code).upper()
        fallback = " " if code < 32 or code == 127 else "?"
        result.extend(row << 2 for row in bytes.fromhex(GLYPHS.get(char, GLYPHS[fallback])))
        result.append(0)
    return result


def write_hex(path, data):
    path.write_text("".join(f"{value:02x}\n" for value in data), encoding="ascii")


def read_image(path, size):
    data = path.read_bytes()
    if len(data) != size:
        raise ValueError(f"{path} must contain exactly {size} bytes")
    return data


def read_xbug(path):
    if path.suffix.lower() not in (".hex", ".ihx", ".int"):
        return read_image(path, 2048)
    image = {}
    eof = False
    origin = None
    for number, line in enumerate(path.read_text(encoding="ascii").splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        error = f"{path}:{number}: invalid XBUG Intel HEX record"
        if not line.startswith(":") or eof:
            raise ValueError(error)
        try:
            record = bytes.fromhex(line[1:])
        except ValueError as exc:
            raise ValueError(error) from exc
        if len(record) < 5 or len(record) != record[0] + 5 or sum(record) & 255:
            raise ValueError(error)
        address = int.from_bytes(record[1:3], "big")
        if record[0] == 0 and ((record[3] == 1 and address == 0) or
                               (record[3] == 0 and address in (0, 0x0800, 0xF800))):
            eof = True
        elif record[3] == 0 and record[0] != 0:
            if origin is None:
                origin = 0xF000 if address >= 0xF000 else 0
            if not origin <= address or address + record[0] > origin + 2048:
                raise ValueError(error)
            for offset, value in enumerate(record[4:-1]):
                key = address + offset - origin
                if key in image:
                    raise ValueError(error)
                image[key] = value
        else:
            raise ValueError(error)
    if not eof or not image:
        raise ValueError(f"{path}: expected XBUG data and an Intel HEX EOF record")
    return bytes(image.get(offset, 255) for offset in range(2048))


def monitor_image(path, expanded):
    monitor = path.read_bytes() if path else diagnostic()
    if len(monitor) == 2048 and monitor[:1024] in (bytes(1024), b"\xff" * 1024):
        monitor = monitor[1024:]
    if len(monitor) != 1024 and not (expanded and len(monitor) == 2048):
        raise ValueError("TANBUG requires a 1 KiB image or a compatible 2 KiB EPROM dump")
    base = 0x10000 - len(monitor)
    if int.from_bytes(monitor[-4:-2], "little") < base:
        raise ValueError(f"TANBUG reset vector must point into ${base:04X}–$FFFF")
    return monitor * 2 if expanded and len(monitor) == 1024 else monitor


def expanded_image(args, monitor):
    space = bytearray(b"\xff" * 0x4000)
    if args.basic:
        space[:0x2800] = read_image(args.basic, 0x2800)
    elif args.basic_parts:
        for path, start, size in zip(args.basic_parts, (0, 0x1000, 0x2000), (4096, 4096, 2048)):
            space[start:start + size] = read_image(path, size)
    if args.xbug:
        space[0x3000:0x3800] = read_xbug(args.xbug)
    space[0x3800:] = monitor
    return space


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=Path("build"))
    parser.add_argument("--tanbug", type=Path, help="Local standalone ROM or a 2716 EPROM dump")
    parser.add_argument("--expanded", action="store_true", help="Emit the TANEX $C000–$FFFF window")
    basic = parser.add_mutually_exclusive_group()
    basic.add_argument("--basic", type=Path, help="Combined 10 KiB BASIC image")
    basic.add_argument("--basic-parts", nargs=3, type=Path, metavar=("J2", "H2", "D3"))
    parser.add_argument("--xbug", type=Path, help="Optional 2 KiB XBUG at $F000")
    parser.add_argument("--tandos", type=Path, help="Physical 4 KiB TANDOS/DBASIC EPROM dump")
    args = parser.parse_args()
    if args.expanded and not args.tanbug:
        parser.error("Expanded builds require --tanbug")
    if not args.expanded and (args.basic or args.basic_parts or args.xbug):
        parser.error("BASIC and XBUG require --expanded")
    if args.tandos and not args.expanded:
        parser.error("TANDOS requires --expanded")
    try:
        disk_rom = read_image(args.tandos, 4096) if args.tandos else None
        monitor = monitor_image(args.tanbug, args.expanded)
        if args.expanded:
            monitor = expanded_image(args, monitor)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    args.out.mkdir(parents=True, exist_ok=True)
    write_hex(args.out / "monitor.hex", monitor)
    if disk_rom is not None:
        write_hex(args.out / "tandos.hex", disk_rom)
    write_hex(args.out / "font.hex", font())


if __name__ == "__main__":
    main()
