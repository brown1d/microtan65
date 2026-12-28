"""Read the Teensy SD inventory or Tang SPI status from a local serial port."""
import argparse
import os
import select
import termios
import time
import tty


def read_report(port, kind, timeout, samples):
    fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    old = termios.tcgetattr(fd)
    try:
        tty.setraw(fd)
        attributes = termios.tcgetattr(fd)
        attributes[4] = attributes[5] = termios.B115200
        attributes[2] |= termios.CLOCAL | termios.CREAD
        termios.tcsetattr(fd, termios.TCSANOW, attributes)
        termios.tcflush(fd, termios.TCIFLUSH)
        if kind == "teensy":
            # Opening USB CDC establishes the serial session for the sketch.
            time.sleep(0.2)
            os.write(fd, b"l")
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
    parser.add_argument("kind", choices=("teensy", "tang"))
    parser.add_argument("port")
    parser.add_argument("--timeout", type=float, default=8)
    parser.add_argument("--samples", type=int, default=1, help="Number of valid Tang reports to capture")
    args = parser.parse_args()
    if args.samples < 1 or args.timeout <= 0:
        parser.error("samples and timeout must be positive")
    if not read_report(args.port, args.kind, args.timeout, args.samples):
        parser.exit(1, "No complete report received before timeout\n")


if __name__ == "__main__":
    main()
