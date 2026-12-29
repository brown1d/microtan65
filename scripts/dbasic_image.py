#!/usr/bin/env python3
"""Build a DBASIC disk copy for the verified Phase 5 BASIC ROM set."""
import argparse
from hashlib import sha256
from pathlib import Path


MASTER_SHA256 = "5072c9401ab6c2bfbba0d34a3f81ed8de132b46967bf2617170c04dbc4697d43"
BASIC_WINDOW_SHA256 = "1213cce666a3631f6b8022f8ebcac4e64e8271542a96afa9dc106c76179a4aa1"
DBASIC_CHECKSUM_OPERAND = 0x18F0B


def make_image(master, monitor):
    """Update DBASIC's expected additive checksum for a known compatible ROM."""
    if sha256(master).hexdigest() != MASTER_SHA256:
        raise ValueError("expected the original 80-track TANDOS master image")
    basic_window = monitor[:0x3000]
    if sha256(basic_window).hexdigest() != BASIC_WINDOW_SHA256:
        raise ValueError("expected the verified Phase 5 BASIC window at $C000–$EFFF")

    image = bytearray(master)
    image[DBASIC_CHECKSUM_OPERAND] = sum(basic_window) & 0xFF
    return image


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("master", type=Path)
    parser.add_argument("monitor_hex", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        image = make_image(args.master.read_bytes(), bytes.fromhex(args.monitor_hex.read_text()))
        with args.output.open("xb") as output:
            output.write(image)
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
