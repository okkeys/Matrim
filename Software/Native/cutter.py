#!/usr/bin/env python3
import argparse
import array
import ctypes
import fcntl
import glob
import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import select
import signal
import struct
import sys
import time
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parent / "vendor"))
from svgelements import (
    SVG,
    Shape,
    Path as SVGPath,
    Move,
    Line,
    Close,
    CubicBezier,
    QuadraticBezier,
    Arc,
)

HERE = Path(__file__).resolve().parent
SOFTWARE = HERE.parent
sys.path.insert(0, str(SOFTWARE / "Stock-USB"))
from stock_update import MacSerial

SETTINGS = json.loads((HERE / "settings.json").read_text())
MM_PER_PX = 25.4 / 96
TICKS_PER_MM = 404 / 25.4
CUTTER_MODELS = {
    0x0A: ("Cricut Personal", {(1, 31), (1, 34)}, "experimental"),
    0x14: ("Cricut Expression", {(2, 31), (2, 34), (2, 35), (2, 43)}, "standard"),
    0x1E: ("Cricut Mini", set(), "identify-only"),
}


def compile_svg(filename, maximum=None):
    with Path(filename).open("rb") as source:
        raw = source.read(5_000_001)
    upper = raw.upper()
    if len(raw) > 5_000_000 or b"<!DOCTYPE" in upper or b"<!ENTITY" in upper:
        raise ValueError("Use a local SVG under 5 MB without document entities")
    root = ET.fromstring(raw)
    allowed = {
        "svg",
        "g",
        "path",
        "rect",
        "circle",
        "ellipse",
        "line",
        "polyline",
        "polygon",
        "title",
        "desc",
        "metadata",
        "defs",
        "namedview",
    }
    for element in root.iter():
        tag = element.tag.split("}")[-1]
        namespace = element.tag.split("}")[0] if "}" in element.tag else ""
        if namespace and namespace != "{http://www.w3.org/2000/svg":
            continue
        if tag not in allowed or (tag == "svg" and element is not root):
            raise ValueError(f"Convert {tag} to plain paths in Inkscape first")
        for key, value in element.attrib.items():
            if (
                key.endswith("href")
                or "url(" in value
                or key in ("clip-path", "mask", "filter")
            ):
                raise ValueError(
                    "Resolve linked/clipped/filtered artwork to plain paths first"
                )
    document = SVG.parse(io.BytesIO(raw), ppi=96, reify=True, on_error="raise")
    width = float(document.width) * MM_PER_PX
    height = float(document.height) * MM_PER_PX
    maximum = maximum or (SETTINGS["width_mm"], SETTINGS["height_mm"])
    if not (0 < width <= maximum[0] + 0.001 and 0 < height <= maximum[1] + 0.001):
        raise ValueError("SVG page exceeds the selected mat dimensions")
    commands = []
    path_ranges = []

    def point(p):
        result = [float(p.x) * MM_PER_PX, float(p.y) * MM_PER_PX]
        if any(not math.isfinite(v) for v in result):
            raise ValueError("Non-finite SVG geometry")
        if not (
            -0.001 <= result[0] <= width + 0.001
            and -0.001 <= result[1] <= height + 0.001
        ):
            raise ValueError("Artwork or curve controls extend outside the page")
        return [max(0, v) for v in result]

    def add(segment):
        if len(commands) >= 100000:
            raise ValueError("SVG exceeds 100,000 segments")
        if isinstance(segment, Move):
            commands.append({"type": "M", "points": [point(segment.end)]})
        elif isinstance(segment, (Line, Close)):
            commands.append({"type": "L", "points": [point(segment.end)]})
        elif isinstance(segment, CubicBezier):
            commands.append(
                {
                    "type": "C",
                    "points": [
                        point(segment.start),
                        point(segment.control1),
                        point(segment.control2),
                        point(segment.end),
                    ],
                }
            )
        elif isinstance(segment, QuadraticBezier):
            a, c, b = segment.start, segment.control, segment.end
            commands.append(
                {
                    "type": "C",
                    "points": [
                        point(a),
                        point(a + (c - a) * (2 / 3)),
                        point(b + (c - b) * (2 / 3)),
                        point(b),
                    ],
                }
            )
        elif isinstance(segment, Arc):
            for cubic in segment.as_cubic_curves():
                add(cubic)
        else:
            raise ValueError(f"Unsupported SVG segment {type(segment).__name__}")

    for element in document.elements():
        if isinstance(element, Shape):
            if element.values.get("visibility") in ("hidden", "collapse"):
                continue
            start = len(commands)
            for segment in SVGPath(element):
                add(segment)
            path_ranges.append((start, len(commands)))
    if not any(c["type"] != "M" for c in commands):
        raise ValueError("SVG has no cuttable outlines or is too complex")
    return {
        "width_mm": width,
        "height_mm": height,
        "commands": commands,
        "path_ranges": path_ranges,
        "sha256": hashlib.sha256(raw).hexdigest(),
        "note": "Outline cuts; stroke widths ignored. Canvas left maps to the loaded carriage maximum; top maps to the roller minimum.",
    }


def simplify_pen_lines(commands, tolerance=0.15):
    output = []
    index = 0
    while index < len(commands):
        command = commands[index]
        if command["type"] != "L" or not output:
            output.append(command)
            index += 1
            continue
        points = [output[-1]["points"][-1]]
        while index < len(commands) and commands[index]["type"] == "L":
            points.append(commands[index]["points"][0])
            index += 1
        last = len(points) - 1
        keep = {last}
        pending = [(0, last)]
        while pending:
            start, end = pending.pop()
            x, y = points[start]
            dx, dy = points[end][0] - x, points[end][1] - y
            length = dx * dx + dy * dy
            largest = tolerance * tolerance
            split = None
            for k in range(start + 1, end):
                px, py = points[k][0] - x, points[k][1] - y
                t = min(1, max(0, (px * dx + py * dy) / length)) if length else 0
                distance = (px - t * dx) ** 2 + (py - t * dy) ** 2
                if distance > largest:
                    split, largest = k, distance
            if split is not None:
                keep.add(split)
                pending.extend(((start, split), (split, end)))
        output.extend({"type": "L", "points": [points[k]]} for k in sorted(keep))
    return output


def optimize_marker_job(job):
    output = []
    source = job["commands"]
    for start, end in job.get("path_ranges", [(0, len(source))]):
        output.extend(optimize_marker_paths(source[start:end]))
    return output


def economical_marker_curves(commands):
    output = []
    for command in commands:
        if command["type"] != "C":
            output.append(command)
            continue
        pending = [command["points"]]
        lines = []
        while pending and len(lines) + len(pending) < 4:
            a, b, c, d = pending.pop()
            dx, dy = d[0] - a[0], d[1] - a[1]
            length = dx * dx + dy * dy

            def distance_squared(point):
                t = (
                    max(
                        0,
                        min(
                            1,
                            ((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / length,
                        ),
                    )
                    if length
                    else 0
                )
                return (point[0] - a[0] - t * dx) ** 2 + (point[1] - a[1] - t * dy) ** 2

            if max(distance_squared(b), distance_squared(c)) <= 0.05**2:
                lines.append({"type": "L", "points": [d]})
            else:

                def middle(p, q):
                    return [(p[i] + q[i]) / 2 for i in (0, 1)]

                ab, bc, cd = middle(a, b), middle(b, c), middle(c, d)
                abc, bcd = middle(ab, bc), middle(bc, cd)
                center = middle(abc, bcd)
                pending.extend(((center, bcd, cd, d), (a, ab, abc, center)))
        output.extend([command] if pending else lines)
    return output


def optimize_marker_paths(commands):
    original = []
    previous = None
    for command in simplify_pen_lines(economical_marker_curves(commands)):
        point = tuple(round(v * TICKS_PER_MM) for v in command["points"][-1])
        if command["type"] != "L" or point != previous:
            original.append(command)
        previous = point
    points, edges, neighbors = {}, {}, {}

    def node(point):
        key = tuple(round(v * TICKS_PER_MM) for v in point)
        points.setdefault(key, point)
        return key

    previous = None
    for command in original:
        current = node(command["points"][-1])
        if command["type"] != "M" and previous is not None:
            geometry = (
                (previous, current)
                if command["type"] == "L"
                else tuple(node(p) for p in command["points"])
            )
            key = (command["type"], min(geometry, geometry[::-1]))
            if key not in edges:
                edges[key] = (previous, current, command)
                neighbors.setdefault(previous, set()).add(key)
                neighbors.setdefault(current, set()).add(key)
        previous = current

    trails = []
    for seed in sorted(neighbors):
        if seed not in neighbors:
            continue
        component, pending = set(), [seed]
        while pending:
            vertex = pending.pop()
            if vertex in component:
                continue
            component.add(vertex)
            for key in neighbors[vertex]:
                a, b, _ = edges[key]
                pending.extend(p for p in (a, b) if p not in component)
        odd = sorted(
            v
            for v in component
            if sum(2 if edges[k][0] == edges[k][1] else 1 for k in neighbors[v]) % 2
        )
        hub = None
        if odd:
            neighbors[hub] = set()
            for vertex in odd:
                key = ("virtual", vertex)
                edges[key] = (hub, vertex, None)
                neighbors[hub].add(key)
                neighbors[vertex].add(key)
        stack, circuit = [(hub if odd else seed, None)], []
        while stack:
            vertex, incoming = stack[-1]
            if neighbors[vertex]:
                key = min(neighbors[vertex], key=repr)
                a, b, command = edges.pop(key)
                target = b if vertex == a else a
                neighbors[a].discard(key)
                neighbors[b].discard(key)
                if command is not None:
                    command = (
                        {"type": "C", "points": command["points"][::-1]}
                        if vertex != a and command["type"] == "C"
                        else {"type": "L", "points": [points[target]]}
                        if command["type"] == "L"
                        else command
                    )
                stack.append((target, command))
            else:
                circuit.append(stack.pop())
        trail = []
        for vertex, command in reversed(circuit):
            if command is None:
                if len(trail) > 1:
                    trails.append(trail)
                trail = (
                    [{"type": "M", "points": [points[vertex]]}]
                    if vertex is not None
                    else []
                )
            else:
                trail.append(command)
        if len(trail) > 1:
            trails.append(trail)
        for vertex in component:
            del neighbors[vertex]
        if odd:
            del neighbors[hub]

    optimized, position = [], [0, 0]
    trails.reverse()
    while trails:
        nearest = min(
            range(len(trails) - 1, max(-1, len(trails) - 257), -1),
            key=lambda i: (math.dist(position, trails[i][0]["points"][0]), -i),
        )
        trail = trails[nearest]
        trails[nearest] = trails[-1]
        trails.pop()
        optimized.extend(trail)
        position = trail[-1]["points"][-1]
    optimized = simplify_pen_lines(optimized)

    def cost(path):
        count = sum(4 if c["type"] == "C" else 1 for c in path)
        distance = 0
        previous = [0, 0]
        for command in path:
            target = command["points"][-1]
            distance += math.dist(previous, target)
            previous = target
        return count, distance

    return min((original, optimized), key=cost)


class CutterSerial(MacSerial):
    def __enter__(self):
        super().__enter__()
        try:
            speed = array.array("L", [SETTINGS["baud"]])
            fcntl.ioctl(self.fd, 0x80085402, speed)
            time.sleep(0.25)
            self.drain_input()
            return self
        except BaseException:
            self.__exit__(None, None, None)
            raise

    trace = None

    def record(self, direction, data):
        if self.trace:
            self.trace.write(f"{time.time():.3f} {direction} {data.hex()}\n")

    def send(self, data):
        self.record("TX", data)
        for byte in data:
            self.write_packet(bytes([byte]))
            time.sleep(0.001)

    def read_exact(self, size, timeout=3):
        result = bytearray()
        deadline = time.monotonic() + timeout
        while len(result) < size and time.monotonic() < deadline:
            if select.select([self.fd], [], [], max(0, deadline - time.monotonic()))[0]:
                try:
                    result.extend(os.read(self.fd, size - len(result)))
                except BlockingIOError:
                    continue
        if len(result) != size:
            raise RuntimeError(
                f"Incomplete cutter response: expected {size}, received {len(result)} bytes"
            )
        return bytes(result)

    def response(self, expected, timeout=3):
        length = self.read_exact(1, timeout=timeout)[0]
        if length != expected:
            raise RuntimeError(
                f"Invalid cutter response length {length}; expected {expected}"
            )
        payload = self.read_exact(expected)
        self.record("RX", bytes([length]) + payload)
        return payload

    def query(self, opcode, length):
        time.sleep(0.25)
        self.send(bytes([4, opcode, 0, 0, 0]))
        return self.response(length)


def paper_control(port, action):
    if action not in ("paper-status", "load-paper", "load-last", "unload-paper"):
        raise ValueError("Unknown paper control")
    info = identity(port)
    if info["support"] != "standard" and not (
        action == "paper-status" and info["support"] == "experimental"
    ):
        raise ValueError("Paper controls are unavailable for this model and firmware")

    def loaded():
        return struct.unpack(">HH", port.query(0x14, 4))[1] == 1

    state = loaded()
    if action != "paper-status" and state != (action in ("load-paper", "load-last")):
        port.send(
            bytes(
                [
                    4,
                    0x84,
                    {"load-paper": 1, "load-last": 2, "unload-paper": 3}[action],
                    0,
                    0,
                ]
            )
        )
        port.response(4)
        for _ in range(8):
            state = loaded()
            if state == (action in ("load-paper", "load-last")):
                break
        else:
            raise RuntimeError("Paper sensor did not confirm the requested change")
    return {**info, "loaded": state}


def identity(port):
    model, major, minor = struct.unpack(">HHH", port.query(0x12, 6))
    name, firmware_versions, support = CUTTER_MODELS.get(
        model, (f"Unknown Cricut (0x{model:02x})", set(), "identify-only")
    )
    firmware = f"{major}.{minor}"
    if (major, minor) not in firmware_versions:
        support = "identify-only"
    return {
        "model": name,
        "firmware": firmware,
        "device_id": f"{model}:{firmware}",
        "support": support,
        "cut_supported": support == "standard",
    }


def encryption():
    source = (SOFTWARE / "Sources/licut/src/licut_io.cpp").read_text()
    block = source.split("g_cmd_keys[8][4] = {", 1)[1].split("};", 1)[0]
    values = [int(x, 16) for x in re.findall(r"0x[0-9a-fA-F]+", block)]
    if len(values) != 32:
        raise ValueError("Unexpected pinned licut public command table")
    keys = [(ctypes.c_uint32 * 4)(*values[n : n + 4]) for n in range(0, 32, 4)]
    library = ctypes.CDLL(str(SOFTWARE / "Build/libcutter/lib/libcutter.dylib"))
    encrypt = library.btea
    encrypt.argtypes = [
        ctypes.POINTER(ctypes.c_uint32),
        ctypes.c_int,
        ctypes.POINTER(ctypes.c_uint32),
    ]
    encrypt.restype = ctypes.c_int
    return encrypt, keys


def device_point(point, bounds):
    roller = bounds[0] + round(point[1] * TICKS_PER_MM)
    carriage = bounds[3] - round(point[0] * TICKS_PER_MM)
    if not (bounds[0] <= roller <= bounds[2] and bounds[1] <= carriage <= bounds[3]):
        raise ValueError(
            "Artwork exceeds the actual loaded paper bounds; no cut started"
        )
    return roller, carriage


def command_status(reply):
    if len(reply) != 4:
        raise ValueError("Expected four bytes of cutter status")
    return reply[0]


def cut(
    job,
    port,
    progress=None,
    stop_requested=lambda: False,
    *,
    expected_device=None,
    experimental_marker=False,
):
    info = identity(port)
    if expected_device is not None and expected_device != info["device_id"]:
        raise RuntimeError("Cutter changed after confirmation. Identify it again.")
    if not (
        info["cut_supported"]
        or (
            info["support"] == "experimental"
            and experimental_marker
            and expected_device
            and job["commands"]
        )
    ):
        raise RuntimeError(
            f"{info['model']} firmware {info['firmware']} does not support this operation"
        )
    _, mat = struct.unpack(">HH", port.query(0x14, 4))
    if mat != 1:
        raise RuntimeError("Cutter does not report a loaded mat; no cut started")
    bounds = struct.unpack(">HHHH", port.query(0x11, 8))
    if not (bounds[0] < bounds[2] and bounds[1] < bounds[3]):
        raise RuntimeError("Invalid loaded paper bounds; no cut started")
    converted = [
        (c["type"], [device_point(p, bounds) for p in c["points"]])
        for c in job["commands"]
    ]
    if converted:
        converted.insert(0, ("M", [(bounds[0], bounds[1])]))
    encrypt, keys = encryption()

    def send_point(kind, x, y):
        words = (ctypes.c_uint32 * 3)(12345, x, y)
        encrypt(words, 3, keys[{"M": 2, "L": 0, "C": 1}[kind]])
        port.send(b"\x0d\x40" + bytes(words))
        return port.response(4, timeout=30)

    if stop_requested():
        raise RuntimeError("Step stopped before motion")
    port.send(b"\x04\x21\x00\x00\x00")
    last_update = 0.0
    packet_done = 0
    packet_total = sum(len(points) for _, points in converted) + 1
    try:
        for index, (kind, points) in enumerate(converted, 1):
            if stop_requested():
                break
            for part, (x, y) in enumerate(points, 1):
                reply = send_point(kind, x, y)
                status = command_status(reply)
                if status != 0:
                    raise RuntimeError(
                        f"Cutter stopped at command {index}/{len(converted)} ({kind}, point {part}): status {status}, reply {reply.hex()}"
                    )
                packet_done += 1
            if progress and (
                time.monotonic() - last_update >= 0.25 or index == len(converted)
            ):
                progress(packet_done, packet_total)
                last_update = time.monotonic()
        reply = send_point("M", bounds[0], bounds[1])
        if command_status(reply):
            raise RuntimeError(f"Default position rejected: {reply.hex()}")
        if progress:
            progress(packet_done + 1, packet_total)
    finally:
        port.send(b"\x04\x22\x00\x00\x00")
    if stop_requested():
        raise RuntimeError("Step stopped. Default position acknowledged.")
    return {
        **info,
        "commands_sent": len(converted),
        "result": "Toolpath acknowledged; measure physical result",
    }


def self_test():
    sample = SOFTWARE.parent / "Acceptance/one-inch-square.svg"
    job = compile_svg(sample)
    assert len(job["commands"]) == 5
    assert abs(job["width_mm"] - 304.8) < 0.001
    expected = [(25.4, 25.4), (50.8, 25.4), (50.8, 50.8), (25.4, 50.8), (25.4, 25.4)]
    for command, point in zip(job["commands"], expected):
        assert all(abs(a - b) < 0.001 for a, b in zip(command["points"][0], point))
    assert device_point([25.4, 50.8], (316, 50, 4962, 4696)) == (1124, 4292)
    try:
        device_point([400, 0], (316, 50, 4962, 4696))
    except ValueError:
        pass
    else:
        raise AssertionError("Out-of-bounds cut accepted")

    class Fake:
        def query(self, opcode, length):
            return b"\x00\x14\x00\x02\x00\x22"

    assert identity(Fake())["firmware"] == "2.34"
    encrypt, keys = encryption()
    words = (ctypes.c_uint32 * 3)(12345, 404, 808)
    original = bytes(words)
    encrypt(words, 3, keys[2])
    assert bytes(words) != original
    encrypt(words, -3, keys[2])
    assert bytes(words) == original
    print(
        "PASS: dimensioned SVG, five path commands, axis/origin mapping, bounds, identity parsing, native encryption roundtrip; no device opened"
    )


def resolve_port(path):
    if path:
        return path
    ports = glob.glob("/dev/cu.usbserial-*")
    if len(ports) != 1:
        raise ValueError(
            "Select the Cricut USB port explicitly; automatic detection needs exactly one USB serial device"
        )
    return ports[0]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "operation",
        choices=(
            "illustrator",
            "import",
            "preview",
            "identify",
            "paper-status",
            "load-paper",
            "load-last",
            "unload-paper",
            "home",
            "cut",
            "self-test",
        ),
    )
    parser.add_argument("--svg")
    parser.add_argument("--marker", action="store_true")
    parser.add_argument("--run-directory", type=Path)
    parser.add_argument("--board", type=int, default=0)
    parser.add_argument("--layers")
    parser.add_argument("--port", default=SETTINGS["port"])
    parser.add_argument("--attended-material-confirmed", action="store_true")
    parser.add_argument("--expected-svg-sha256")
    parser.add_argument("--expected-device")
    parser.add_argument("--experimental-marker", action="store_true")
    parser.add_argument("--mat-width", type=float, default=SETTINGS["width_mm"])
    parser.add_argument("--mat-height", type=float, default=SETTINGS["height_mm"])
    args = parser.parse_args()
    if args.operation == "illustrator":
        sys.path.insert(0, str(HERE))
        from illustrator import read_artboards

        print(
            json.dumps(
                read_artboards(
                    args.svg,
                    args.board,
                    args.layers.split(",") if args.layers is not None else None,
                )
            )
        )
        return
    if args.operation == "self-test":
        self_test()
        return
    if not (
        math.isfinite(args.mat_width)
        and math.isfinite(args.mat_height)
        and 10 <= args.mat_width <= 304.8
        and 10 <= args.mat_height <= 609.6
    ):
        parser.error("Mat must be at most 304.8 × 609.6 mm")
    if args.operation in ("import", "preview", "cut"):
        if not args.svg:
            parser.error("--svg required")
        maximum = (
            (10000, 10000)
            if args.operation == "import"
            else (args.mat_width, args.mat_height)
        )
        job = compile_svg(args.svg, maximum)
        if args.marker and args.operation in ("preview", "cut"):
            job["commands"] = optimize_marker_job(job)
            if not any(command["type"] != "M" for command in job["commands"]):
                raise ValueError(
                    "No drawable marker paths. Enlarge the artwork or simplify the step."
                )
        job["motion_commands"] = sum(
            4 if c["type"] == "C" else 1 for c in job["commands"]
        ) + (2 if job["commands"] else 1)
        if args.operation in ("import", "preview"):
            print(json.dumps(job))
            return
        if not args.attended_material_confirmed:
            parser.error("Cut requires attended material/mat confirmation")
        if args.expected_svg_sha256 != job["sha256"]:
            parser.error(
                "SVG changed since preview; reopen it and check the new preview before cutting"
            )
    if args.experimental_marker and not (
        args.operation == "cut" and args.marker and args.expected_device
    ):
        parser.error(
            "Experimental motion requires a confirmed marker step and identified cutter"
        )
    motion_options = {
        "expected_device": args.expected_device,
        "experimental_marker": args.experimental_marker,
    }
    stopped = False

    def request_stop(signum, frame):
        nonlocal stopped
        stopped = True

    if args.operation == "cut":
        signal.signal(signal.SIGINT, request_stop)
    with CutterSerial(resolve_port(args.port)) as port:
        if args.operation == "identify":
            result = {**identity(port), "port": port.path}
        elif args.operation in (
            "paper-status",
            "load-paper",
            "load-last",
            "unload-paper",
        ):
            result = paper_control(port, args.operation)
        elif args.operation == "home":
            result = cut({"commands": []}, port)
        elif args.run_directory:
            args.run_directory.mkdir(parents=True, exist_ok=False)

            def progress(done, total):
                pending = args.run_directory / "progress.tmp"
                pending.write_text(f"{done}/{total}")
                pending.replace(args.run_directory / "progress")

            with (args.run_directory / "usb.log").open("x", buffering=1) as port.trace:
                result = cut(job, port, progress, lambda: stopped, **motion_options)
        else:
            result = cut(job, port, stop_requested=lambda: stopped, **motion_options)
    print(json.dumps(result))


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("Drawing stopped")
    except Exception as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
