#!/usr/bin/env python3
"""Generate the indexed pixel art used by the FPGA boot menu."""
from argparse import ArgumentParser
from math import sqrt
from pathlib import Path


def union_flag():
    for row in range(24):
        for column in range(48):
            # Work in the College of Arms 60 by 30 construction grid.
            x = (column + 0.5) * 60 / 48
            y = (row + 0.5) * 30 / 24
            rise = (y - (30 - x / 2)) / sqrt(1.25)
            fall = (y - x / 2) / sqrt(1.25)
            if abs(x - 30) < 3 or abs(y - 15) < 3:
                yield 2
            elif abs(x - 30) < 5 or abs(y - 15) < 5:
                yield 1
            elif 0 <= (fall if x < 30 else -fall) < 2 or \
                 0 <= (-rise if x < 30 else rise) < 2:
                yield 2
            elif abs(rise) < 3 or abs(fall) < 3:
                yield 1
            else:
                yield 0


def police_box():
    width, height = 32, 44
    pixels = [0] * (width * height)

    def rectangle(x, y, w, h, color):
        for row in range(y, y + h):
            start = row * width + x
            pixels[start:start + w] = [color] * w

    # Lamp, tiered roof, lintel and plinth.
    rectangle(13, 1, 6, 2, 1)
    rectangle(12, 3, 8, 4, 2)
    rectangle(14, 3, 4, 3, 6)
    rectangle(15, 3, 2, 3, 7)
    rectangle(9, 7, 14, 2, 1)
    rectangle(7, 9, 18, 2, 3)
    rectangle(5, 11, 22, 2, 4)
    rectangle(4, 13, 24, 6, 2)
    rectangle(5, 14, 22, 4, 1)

    # Four-pixel-tall lettering is drawn into the dark lintel.
    letters = ("6764", "7557", "4447", "2222", "7447", "7467")
    for index, letter in enumerate(letters):
        offset = 4 + 4 * index
        for row, pattern in enumerate(letter):
            for column in range(3):
                if int(pattern) & (4 >> column):
                    rectangle(offset + column, 14 + row, 1, 1, 7)

    rectangle(5, 19, 22, 22, 2)
    rectangle(7, 19, 8, 21, 3)
    rectangle(17, 19, 8, 21, 3)
    rectangle(6, 19, 1, 21, 4)
    rectangle(25, 19, 1, 21, 4)
    for door in (8, 18):
        rectangle(door, 20, 6, 7, 6)
        rectangle(door + 2, 20, 1, 7, 3)
        rectangle(door, 23, 6, 1, 3)
        rectangle(door, 28, 6, 5, 2)
        rectangle(door + 1, 29, 4, 3, 4)
        rectangle(door, 34, 6, 5, 2)
        rectangle(door + 1, 35, 4, 3, 4)
    rectangle(9, 28, 3, 4, 7)
    rectangle(9, 29, 3, 1, 5)
    rectangle(14, 31, 1, 2, 6)
    rectangle(4, 40, 24, 2, 4)
    rectangle(3, 42, 26, 1, 2)
    rectangle(2, 43, 28, 1, 1)
    return pixels


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("asset", choices=("union_flag", "police_box"))
    args = parser.parse_args()
    pixels = union_flag() if args.asset == "union_flag" else police_box()
    Path(f"build/{args.asset}.hex").write_text(
        "".join(f"{pixel:x}\n" for pixel in pixels), encoding="ascii"
    )
