#!/usr/bin/env python3
import argparse
import array
import fcntl
import hashlib
import json
import os
from pathlib import Path
import select
import sys
import termios
import time

ROOT = Path(__file__).resolve().parent
IMAGES = {
    1: (
        "cricut_v2_34.enc",
        "df45836690ce2b8ec75b00c5c64c3a06c69f3667be4ff3658e3af34d4990aa7f",
    ),
    2: (
        "cricut_v2_34b.enc",
        "31b3b8448da0a0b74bd84a1efceb29bbaa353b79e883ffc6682a444547bfb82f",
    ),
}


def packets(data):
    result = []
    offset = 0
    while offset < len(data):
        if offset + 2 > len(data):
            raise ValueError("Truncated packet length")
        length = int.from_bytes(data[offset : offset + 2], "big")
        end = offset + 2 + length
        if length not in (18, 274) or end > len(data):
            raise ValueError(f"Invalid Expression 2.34 packet at offset {offset}")
        result.append(data[offset:end])
        offset = end
    if not result:
        raise ValueError("Empty firmware")
    return result


def image(stage):
    name, expected = IMAGES[stage]
    path = ROOT / "DesignStudio" / "Firmware Releases" / name
    raw = path.read_bytes()
    actual = hashlib.sha256(raw).hexdigest()
    if actual != expected:
        raise ValueError(f"Firmware SHA256 mismatch: {name}")
    data = bytes.fromhex(raw.decode("ascii"))
    frames = packets(data)
    if len(data) != 109440 or len(frames) != 736:
        raise ValueError("Unexpected Expression image geometry")
    return frames, {
        "file": str(path),
        "sha256": actual,
        "decoded_bytes": len(data),
        "packets": len(frames),
    }


def transfer(frames, transport, report):
    for index, frame in enumerate(frames):
        for attempt in range(1, 5):
            transport.drain_input()
            transport.write_packet(frame)
            ack = transport.read_ack()
            report(index, attempt, ack)
            if ack == b"\x11":
                break
            if not ack:
                raise RuntimeError(
                    f"No bootloader ACK at packet {index}; stopped without retry"
                )
        else:
            raise RuntimeError(f"Bootloader rejected packet {index} four times")


class MacSerial:
    def __init__(self, path):
        self.path = path
        self.fd = None
        self.saved = None

    def __enter__(self):
        if sys.platform != "darwin":
            raise RuntimeError("Hardware operation requires native macOS")
        if not self.path.startswith("/dev/cu.usbserial-"):
            raise ValueError("Expected the rediscovered FTDI callout device")
        self.fd = os.open(self.path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
        try:
            fcntl.ioctl(self.fd, termios.TIOCEXCL)
            self.saved = termios.tcgetattr(self.fd)
            attrs = termios.tcgetattr(self.fd)
            attrs[0] = attrs[1] = attrs[3] = 0
            attrs[2] = termios.CS8 | termios.CLOCAL | termios.CREAD
            attrs[4] = attrs[5] = termios.B9600
            attrs[6][termios.VMIN] = 0
            attrs[6][termios.VTIME] = 0
            termios.tcsetattr(self.fd, termios.TCSANOW, attrs)
            speed = array.array("L", [14400])
            if speed.itemsize != 8:
                raise RuntimeError("Unexpected native speed_t size")
            fcntl.ioctl(self.fd, 0x80085402, speed)
            time.sleep(0.5)
            return self
        except BaseException:
            self.__exit__(None, None, None)
            raise

    def __exit__(self, *args):
        if self.fd is not None:
            try:
                if self.saved is not None:
                    termios.tcsetattr(self.fd, termios.TCSANOW, self.saved)
            finally:
                os.close(self.fd)
                self.fd = None

    def drain_input(self):
        deadline = time.monotonic() + 0.25
        while select.select([self.fd], [], [], 0)[0]:
            if time.monotonic() > deadline:
                raise RuntimeError("Continuous unexpected bootloader input")
            if not os.read(self.fd, 4096):
                break

    def write_packet(self, frame):
        remaining = memoryview(frame)
        deadline = time.monotonic() + 4
        while remaining:
            wait = deadline - time.monotonic()
            if wait <= 0 or not select.select([], [self.fd], [], wait)[1]:
                raise RuntimeError("Firmware write timed out; keep machine powered")
            try:
                count = os.write(self.fd, remaining)
            except BlockingIOError:
                continue
            if count <= 0:
                raise RuntimeError("Firmware write made no progress")
            remaining = remaining[count:]
        termios.tcdrain(self.fd)

    def read_ack(self):
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            if select.select([self.fd], [], [], deadline - time.monotonic())[0]:
                try:
                    reply = os.read(self.fd, 1)
                except BlockingIOError:
                    continue
                if reply:
                    return reply
        return b""


def self_test():
    class Fake:
        def __init__(self, replies):
            self.replies = iter(replies)
            self.writes = []

        def drain_input(self):
            pass

        def write_packet(self, frame):
            self.writes.append(frame)

        def read_ack(self):
            return next(self.replies)

    frames = packets(b"\x00\x12" + b"a" * 18)
    for bad in (b"", b"\x00", b"\x00\x00", b"\x01\x12a"):
        try:
            packets(bad)
        except ValueError:
            pass
        else:
            raise AssertionError("Malformed firmware accepted")
    fake = Fake([b"\x00", b"\x11", b"\x11"])
    transfer(frames * 2, fake, lambda *args: None)
    assert len(fake.writes) == 3
    for replies, expected in (([b""], 1), ([b"\x00"] * 4, 4)):
        fake = Fake(replies)
        try:
            transfer(frames * 2, fake, lambda *args: None)
        except RuntimeError:
            assert len(fake.writes) == expected
        else:
            raise AssertionError("Failed ACK did not stop update")
    for stage in IMAGES:
        image(stage)
    print("PASS: both pinned images, packet boundaries, ACK retry and timeout stop")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--stage", type=int, choices=(1, 2), default=1)
    parser.add_argument("--flash", action="store_true")
    parser.add_argument("--port")
    parser.add_argument("--model", choices=("CREX001",))
    parser.add_argument("--update-mode-confirmed", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return
    frames, metadata = image(args.stage)
    print(
        json.dumps({"stage": args.stage, "baud": 14400, "format": "8N1", **metadata}),
        flush=True,
    )
    if not args.flash:
        print("Validation only. No device opened.")
        return
    if not (args.port and args.model and args.update_mode_confirmed):
        parser.error(
            "Flash requires --port, --model CREX001 and --update-mode-confirmed"
        )

    def report(index, attempt, ack):
        print(
            json.dumps({"packet": index, "attempt": attempt, "ack": ack.hex()}),
            flush=True,
        )

    with MacSerial(args.port) as port:
        transfer(frames, port, report)
    print(
        "All 736 packets acknowledged. Port closed/settings restored. Waiting 12 seconds.",
        flush=True,
    )
    time.sleep(12)
    print(
        "Transfer complete; verify startup display and normal identity. A second STOP-mode pass may be required."
    )


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError) as error:
        print(f"STOP: {error}", file=sys.stderr)
        sys.exit(1)
