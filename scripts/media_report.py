"""Control Teensy media and read FPGA configuration reports."""
import argparse
import os
import select
import termios
import time
import tty


def read_report(port, kind, timeout, samples, wave, play, image, writable, eject, drive, load, reboot):
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    old = termios.tcgetattr(fd)
    try:
        tty.setraw(fd)
        attributes = termios.tcgetattr(fd)
        attributes[4] = attributes[5] = termios.B115200
        attributes[2] |= termios.CLOCAL | termios.CREAD
        termios.tcsetattr(fd, termios.TCSANOW, attributes)
        termios.tcflush(fd, termios.TCIFLUSH)
        if kind in ("teensy", "tape", "disk", "fpga"):
            # Opening USB CDC establishes the serial session for the sketch.
            time.sleep(0.2)
            if kind == "teensy":
                command = b"l"
            elif kind == "tape":
                command = b"a" if play else f"m {wave}\n".encode()
            elif kind == "fpga":
                command = b"b" if reboot else b"g" if load else b"v"
            elif eject:
                command = b"k" if drive else b"j"
            else:
                operation = "w" if writable else "i"
                path = f"1:{image}" if drive else image
                command = f"{operation} {path}\n".encode()
            os.write(fd, command)
        deadline = time.monotonic() + timeout
        pending = b""
        inventory_started = False
        replies = 0
        while time.monotonic() < deadline:
            remaining = deadline - time.monotonic()
            if not select.select([fd], [], [], max(remaining, 0))[0]:
                break
            part = os.read(fd, 4096)
            if not part:
                break
            if kind == "deck":
                for event in part:
                    if event in b"PDE":
                        print({"P": "CASSETTE PLAYING", "D": "CASSETTE COMPLETE",
                               "E": "CASSETTE TRANSFER ERROR"}[chr(event)], flush=True)
                        if event != ord("P"):
                            return event == ord("D")
                continue
            pending += part
            while b"\n" in pending:
                raw, pending = pending.split(b"\n", 1)
                line = raw.rstrip(b"\r").decode("utf-8", errors="replace")
                if kind == "teensy":
                    if line == "SD INVENTORY BEGIN":
                        inventory_started = True
                    if inventory_started:
                        print(line, flush=True)
                    if inventory_started and line == "SD INVENTORY END":
                        return True
                elif kind == "tape":
                    if line.startswith(("TAPE LOADED", "TAPE QUEUED", "TAPE ERROR")):
                        print(line, flush=True)
                        return not line.startswith("TAPE ERROR")
                elif kind == "disk":
                    if line.startswith(("DISK MOUNTED", "DISK EJECTED", "DISK ERROR")):
                        print(line, flush=True)
                        return not line.startswith("DISK ERROR")
                elif kind == "fpga":
                    if line.startswith("FPGA "):
                        print(line, flush=True)
                        if line.startswith("FPGA ERROR"):
                            return False
                        if line.startswith(("FPGA ID=", "FPGA SRAM DONE", "FPGA BOOT FLASH")):
                            return True
                elif len(line) == 11 and line[:3] in ("SD ", "ER "):
                    try:
                        word = bytes.fromhex(line[3:])
                    except ValueError:
                        continue
                    if line.startswith("SD ") and word[0] == 0x5A:
                        _, sequence, status, files = word
                        count = "255+" if files == 255 else str(files)
                        print(f"{line}  request={sequence} status={status} files={count}", flush=True)
                        replies += 1
                        if replies >= samples:
                            return True
                    else:
                        print(line, flush=True)
        return False
    finally:
        termios.tcsetattr(fd, termios.TCSANOW, old)
        os.close(fd)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=("teensy", "tang", "tape", "deck", "disk", "fpga"))
    parser.add_argument("port")
    parser.add_argument("--timeout", type=float, default=8)
    parser.add_argument("--samples", type=int, default=1, help="Number of valid Tang reports to capture")
    tape = parser.add_mutually_exclusive_group()
    tape.add_argument("--wave", help="WAV path on the Teensy SD card")
    tape.add_argument("--play", action="store_true", help="Queue playback of the selected WAV")
    disk = parser.add_mutually_exclusive_group()
    disk.add_argument("--image", help="Raw disk path on the Teensy SD card")
    disk.add_argument("--eject", action="store_true", help="Eject disk 0")
    parser.add_argument("--drive", type=int, choices=(0, 1), default=0, help="TANDOS drive number")
    parser.add_argument("--writable", action="store_true", help="Explicitly allow writes to the mounted image")
    fpga = parser.add_mutually_exclusive_group()
    fpga.add_argument("--load", action="store_true", help="Load /PHASE5.FS into FPGA SRAM")
    fpga.add_argument("--reboot", action="store_true", help="Reload the Dock from its boot flash")
    args = parser.parse_args()
    if args.samples < 1 or args.timeout <= 0:
        parser.error("samples and timeout must be positive")
    if (args.kind == "tape") != bool(args.wave or args.play):
        parser.error("tape requires --wave or --play")
    if args.wave and any(c in args.wave for c in "\r\n"):
        parser.error("WAV path must be one line")
    if (args.kind == "disk") != bool(args.image or args.eject):
        parser.error("disk requires --image or --eject")
    if args.drive and args.kind != "disk":
        parser.error("--drive requires disk")
    if args.writable and not args.image:
        parser.error("--writable requires --image")
    if args.image and any(c in args.image for c in "\r\n"):
        parser.error("Disk path must be one line")
    if (args.load or args.reboot) and args.kind != "fpga":
        parser.error("--load and --reboot require fpga")
    if not read_report(args.port, args.kind, args.timeout, args.samples, args.wave, args.play,
                       args.image, args.writable, args.eject, args.drive, args.load, args.reboot):
        parser.exit(1, "No complete report received before timeout\n")


if __name__ == "__main__":
    main()
