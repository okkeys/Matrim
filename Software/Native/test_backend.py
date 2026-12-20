import io
import unittest
import ctypes
import subprocess
from unittest.mock import Mock, patch
import cutter


class BackendTests(unittest.TestCase):
    def test_pattern_optimizer_joins_and_deduplicates_without_bridging_gaps(self):
        commands = []
        for a, b in [
            ([0, 0], [10, 0]),
            ([10, 0], [20, 0]),
            ([20, 0], [10, 0]),
            ([30, 0], [40, 0]),
        ]:
            commands += [{"type": "M", "points": [a]}, {"type": "L", "points": [b]}]
        result = cutter.optimize_marker_paths(commands)
        self.assertEqual(len(result), 4)
        self.assertEqual(sum(c["type"] == "M" for c in result), 2)
        spans = [
            sorted((result[i]["points"][0][0], result[i + 1]["points"][0][0]))
            for i in (0, 2)
        ]
        self.assertEqual(sorted(spans), [[0, 20], [30, 40]])
        repeated = cutter.optimize_marker_job(
            {"commands": commands * 2, "path_ranges": [(0, 8), (8, 16)]}
        )
        self.assertEqual(repeated, result * 2)

    def test_connected_curve_and_branch_are_one_trail_without_retracing(self):
        curve = {"type": "C", "points": [[0, 0], [0, 5], [10, 5], [10, 0]]}
        commands = [
            {"type": "M", "points": [[10, 0]]},
            {"type": "L", "points": [[0, 0]]},
            {"type": "M", "points": [[0, 0]]},
            curve,
            {"type": "M", "points": [[0, 0]]},
            {"type": "L", "points": [[-5, 0]]},
        ]
        result = cutter.optimize_marker_paths(commands)
        self.assertEqual(sum(c["type"] == "M" for c in result), 1)
        self.assertEqual(sum(c["type"] == "C" for c in result), 1)
        self.assertEqual(sum(c["type"] == "L" for c in result), 2)
        previous = None
        for c in result:
            if c["type"] == "C":
                self.assertEqual(c["points"][0], previous)
            previous = c["points"][-1]

    def test_four_odd_vertices_need_exactly_two_continuous_trails(self):
        commands = []
        for point in ([10, 0], [0, 10], [-10, 0]):
            commands += [
                {"type": "M", "points": [[0, 0]]},
                {"type": "L", "points": [point]},
            ]
        result = cutter.optimize_marker_paths(commands)
        self.assertEqual(sum(c["type"] == "M" for c in result), 2)

    def test_short_curves_use_fewer_packets_without_flattening_large_curves(self):
        tiny = {"type": "C", "points": [[0, 0], [0.01, 0.01], [0.02, 0.01], [0.03, 0]]}
        large = {"type": "C", "points": [[0, 0], [0, 50], [50, 50], [50, 0]]}
        result = cutter.economical_marker_curves([tiny, large])
        self.assertEqual(result, [{"type": "L", "points": [[0.03, 0]]}, large])

    def test_zero_length_lines_do_not_hold_the_pen_at_one_point(self):
        commands = [
            {"type": "M", "points": [[1, 1]]},
            {"type": "L", "points": [[1, 1]]},
            {"type": "L", "points": [[1.001, 1.001]]},
            {"type": "L", "points": [[5, 1]]},
        ]
        result = cutter.optimize_marker_paths(commands)
        self.assertEqual(len(result), 2)
        self.assertEqual(result[-1]["points"], [[5, 1]])

    def test_acknowledged_motion_has_no_host_imposed_dwell(self):
        port = Mock()
        port.query.side_effect = [
            bytes.fromhex(x) for x in ("001400020022", "00010001", "013c003213621258")
        ]
        port.response.return_value = bytes(4)
        with patch.object(cutter.time, "sleep") as sleep:
            cutter.cut(
                {
                    "commands": [
                        {"type": "M", "points": [[1, 1]]},
                        {"type": "L", "points": [[1, 11]]},
                    ]
                },
                port,
            )
        sleep.assert_not_called()

    def test_run_returns_pen_up_before_first_drawing_motion(self):
        port = Mock()
        port.query.side_effect = [
            bytes.fromhex(x) for x in ("001400020022", "00010001", "013c003213621258")
        ]
        port.response.return_value = bytes(4)
        cutter.cut(
            {
                "commands": [
                    {"type": "M", "points": [[1, 1]]},
                    {"type": "L", "points": [[1, 11]]},
                ]
            },
            port,
        )
        packets = [
            call.args[0]
            for call in port.send.call_args_list
            if call.args[0][:2] == b"\x0d\x40"
        ]
        encrypt, keys = cutter.encryption()
        home = (ctypes.c_uint32 * 3)(12345, 316, 50)
        encrypt(home, 3, keys[2])
        self.assertEqual(packets[0], b"\x0d\x40" + bytes(home))
        self.assertEqual(packets[-1], packets[0])
        self.assertEqual(len(packets), 4)

    def test_cutter_models_and_firmware(self):
        for model, major, minor, name, support in (
            (0x14, 2, 34, "Cricut Expression", "standard"),
            (0x0A, 1, 34, "Cricut Personal", "experimental"),
            (0x0A, 1, 10, "Cricut Personal", "identify-only"),
            (0x1E, 1, 2, "Cricut Mini", "identify-only"),
            (0xFF, 1, 2, "Unknown Cricut (0xff)", "identify-only"),
        ):
            with self.subTest(model=model, major=major, minor=minor):
                port = Mock()
                port.query.return_value = bytes((0, model, 0, major, 0, minor))
                info = cutter.identity(port)
                self.assertEqual((info["model"], info["support"]), (name, support))
                port.query.assert_called_once_with(0x12, 6)
                port.send.assert_not_called()

    def test_personal_motion_requires_mat_bounds_and_explicit_marker_confirmation(self):
        job = {
            "commands": [
                {"type": "M", "points": [[1, 1]]},
                {"type": "L", "points": [[1, 11]]},
            ]
        }
        identity, loaded, bounds = map(
            bytes.fromhex, ("000a00010022", "00010001", "013c003213621258")
        )
        for options in (
            {},
            {"expected_device": "20:2.34", "experimental_marker": True},
            {"expected_device": "10:1.34"},
            {"experimental_marker": True},
        ):
            with self.subTest(options=options):
                port = Mock()
                port.query.return_value = identity
                with self.assertRaises(RuntimeError):
                    cutter.cut(job, port, **options)
                port.send.assert_not_called()
        port = Mock()
        port.query.side_effect = [identity, loaded, bytes.fromhex("013c003201400036")]
        with self.assertRaisesRegex(ValueError, "actual loaded paper bounds"):
            cutter.cut(job, port, expected_device="10:1.34", experimental_marker=True)
        port.send.assert_not_called()
        port.query.side_effect = [identity, loaded, bounds]
        port.response.return_value = bytes(4)
        result = cutter.cut(
            job, port, expected_device="10:1.34", experimental_marker=True
        )
        self.assertEqual(result["model"], "Cricut Personal")
        self.assertEqual(port.send.call_count, 6)

    def test_dense_marker_path_preserves_disconnected_strokes(self):
        commands = [
            {"type": kind, "points": [[3 * i + dx, 0]]}
            for i in range(300)
            for kind, dx in (("M", 0), ("L", 1))
        ]
        result = cutter.optimize_marker_paths(commands)
        self.assertEqual(len(result), len(commands))
        self.assertEqual(
            sorted(
                tuple(sorted((a["points"][0][0], b["points"][0][0])))
                for a, b in zip(result[::2], result[1::2])
            ),
            [(3 * i, 3 * i + 1) for i in range(300)],
        )

    def test_motion_response_waits_for_first_byte(self):
        port = cutter.CutterSerial.__new__(cutter.CutterSerial)
        port.read_exact = Mock(side_effect=[bytes([4]), bytes(4)])
        port.record = Mock()
        self.assertEqual(port.response(4, timeout=30), bytes(4))
        self.assertEqual(port.read_exact.call_args_list[0].kwargs, {"timeout": 30})

    def test_marker_simplification_preserves_corner_subpath_and_closure(self):
        cmds = [
            {"type": kind, "points": [point]}
            for kind, point in [
                ("M", [0, 0]),
                ("L", [1, 0.05]),
                ("L", [2, 0]),
                ("L", [2, 2]),
                ("L", [0, 0]),
                ("M", [4, 4]),
                ("L", [5, 5]),
            ]
        ]
        self.assertEqual(cutter.simplify_pen_lines(cmds), cmds[:1] + cmds[2:])

    def test_paper_control_checks_sensor_and_uses_vendor_packet(self):
        port = Mock()
        port.query.side_effect = [
            bytes.fromhex(x) for x in ("001400020022", "00010000", "00010001")
        ]
        self.assertTrue(cutter.paper_control(port, "load-paper")["loaded"])
        port.send.assert_called_once_with(bytes.fromhex("0484010000"))
        port.reset_mock()
        port.query.side_effect = [
            bytes.fromhex(x) for x in ("001400020022", "00010000")
        ]
        self.assertFalse(cutter.paper_control(port, "unload-paper")["loaded"])
        port.send.assert_not_called()

    def test_asymmetric_letter_from_loading_edge(self):
        bounds = (316, 50, 4962, 4696)
        points = [(25.4, 50.8), (50.8, 50.8), (25.4, 50.8), (25.4, 76.2), (38.1, 76.2)]
        self.assertEqual(
            [cutter.device_point(p, bounds) for p in points],
            [(1124, 4292), (1124, 3888), (1124, 4292), (1528, 4292), (1528, 4090)],
        )
        with self.assertRaises(ValueError):
            cutter.device_point([-1, 0], bounds)
        with self.assertRaises(ValueError):
            cutter.device_point([300, 0], bounds)

    def test_unambiguous_port_detection(self):
        with patch.object(cutter.glob, "glob", return_value=["/dev/cu.usbserial-test"]):
            self.assertEqual(cutter.resolve_port(""), "/dev/cu.usbserial-test")
        for ports in ([], ["/dev/cu.usbserial-one", "/dev/cu.usbserial-two"]):
            with (
                patch.object(cutter.glob, "glob", return_value=ports),
                self.assertRaises(ValueError),
            ):
                cutter.resolve_port("")
        self.assertEqual(
            cutter.resolve_port("/dev/cu.usbserial-explicit"),
            "/dev/cu.usbserial-explicit",
        )

    def test_large_artwork_import_does_not_expand_cut_boundary(self):
        raw = b'<svg xmlns="http://www.w3.org/2000/svg" width="500mm" height="500mm" viewBox="0 0 500 500"><path d="M1 1 L450 450"/></svg>'
        with patch.object(cutter.Path, "open", side_effect=lambda *_: io.BytesIO(raw)):
            with self.assertRaises(ValueError):
                cutter.compile_svg("memory.svg")
            imported = cutter.compile_svg("memory.svg", (10000, 10000))
        self.assertAlmostEqual(imported["width_mm"], 500, delta=0.001)

    def test_packets_match_original_licut(self):
        reference = subprocess.check_output([str(cutter.HERE / "reference_packets")])
        encrypt, keys = cutter.encryption()
        actual = bytearray()
        for subtype in (2, 0, 1):
            words = (ctypes.c_uint32 * 3)(12345, 404, 808)
            encrypt(words, 3, keys[subtype])
            actual.extend(b"\x0d\x40" + bytes(words))
        self.assertEqual(actual, reference[:42])
        self.assertEqual(cutter.command_status(bytes.fromhex("0000ffd7")), 0)
        self.assertEqual(cutter.command_status(bytes.fromhex("01000000")), 1)

    def svg(
        self, body, attributes='width="100mm" height="100mm" viewBox="0 0 100 100"'
    ):
        raw = f'<svg xmlns="http://www.w3.org/2000/svg" {attributes}>{body}</svg>'.encode()
        with patch.object(cutter.Path, "open", side_effect=lambda *_: io.BytesIO(raw)):
            return cutter.compile_svg("memory.svg")

    def test_mm_and_transformed_paths(self):
        job = self.svg(
            '<g transform="translate(10,20)"><path d="M0 0 L25.4 25.4"/></g>'
        )
        self.assertAlmostEqual(job["commands"][0]["points"][0][0], 10, places=3)
        self.assertAlmostEqual(job["commands"][0]["points"][0][1], 20, places=3)
        self.assertAlmostEqual(job["commands"][1]["points"][0][0], 35.4, places=3)

    def test_curves_and_shapes(self):
        job = self.svg(
            '<path d="M10 10 Q20 20 30 10 C40 10 40 20 50 20"/><circle cx="60" cy="60" r="10"/>'
        )
        self.assertGreaterEqual(sum(c["type"] == "C" for c in job["commands"]), 6)

    def test_unsupported_and_unsafe_artwork(self):
        for body in (
            "<text>x</text>",
            '<image href="https://example.com/x.png"/>',
            '<use href="#x"/>',
            '<path d="M0 0 L101 0"/>',
            '<path d="M0 0 L1 1" clip-path="url(#x)"/>',
            "<g/>",
        ):
            with self.subTest(body=body), self.assertRaises(ValueError):
                self.svg(body)

    def test_preflight_stop_sends_no_motion(self):
        port = Mock()
        port.query.side_effect = [
            bytes.fromhex(x) for x in ("001400020022", "00010001", "013c003213621258")
        ]
        with self.assertRaisesRegex(RuntimeError, "stopped before motion"):
            cutter.cut({"commands": []}, port, stop_requested=lambda: True)
        port.send.assert_not_called()

    def test_svg_reads_only_limit_plus_one(self):
        source = Mock(wraps=io.BytesIO(bytes(6_000_000)))
        source.__enter__ = Mock(return_value=source)
        source.__exit__ = Mock(return_value=False)
        with (
            patch.object(cutter.Path, "open", return_value=source),
            self.assertRaisesRegex(ValueError, "5 MB"),
        ):
            cutter.compile_svg("oversize.svg")
        source.read.assert_called_once_with(5_000_001)

    def test_identity_failure_never_starts_transaction(self):
        class Fake:
            def __init__(self):
                self.sent = []

            def query(self, *args):
                raise RuntimeError("Invalid identity")

            def send(self, packet):
                self.sent.append(packet)

        port = Fake()
        with self.assertRaises(RuntimeError):
            cutter.cut({"commands": []}, port)
        self.assertEqual(port.sent, [])

    def test_unloaded_mat_never_starts_transaction(self):
        class Fake:
            def __init__(self):
                self.sent = []

            def query(self, opcode, size):
                return (
                    b"\x00\x14\x00\x02\x00\x22"
                    if opcode == 0x12
                    else b"\x00\x01\x00\x00"
                )

            def send(self, packet):
                self.sent.append(packet)

        port = Fake()
        with self.assertRaisesRegex(RuntimeError, "loaded mat"):
            cutter.cut({"commands": []}, port)
        self.assertEqual(port.sent, [])

    def test_rejected_motion_reports_position_and_ends_transaction(self):
        class Port:
            def __init__(self):
                self.sent = []

            def query(self, opcode, size):
                return {
                    0x12: bytes.fromhex("001400020022"),
                    0x14: bytes.fromhex("00010001"),
                    0x11: bytes.fromhex("013c003213621258"),
                }[opcode]

            def send(self, packet):
                self.sent.append(packet)

            def response(self, size, timeout=3):
                return bytes.fromhex("11223344")

        port = Port()
        with (
            patch.object(cutter, "command_status", return_value=7),
            self.assertRaisesRegex(RuntimeError, r"1/3 .*status 7, reply 11223344"),
        ):
            cutter.cut(
                {
                    "commands": [
                        {"type": "M", "points": [[1, 1]]},
                        {"type": "L", "points": [[2, 2]]},
                    ]
                },
                port,
            )
        self.assertEqual(len(port.sent), 3)
        self.assertEqual(port.sent[-1], bytes.fromhex("0422000000"))

    def test_home_packet_after_completion_stop_and_manual_home(self):
        command = {"type": "L", "points": [[1, 1]]}
        for commands, stop in [([command], False), ([command], True), ([], False)]:
            port = Mock()
            port.query.side_effect = [
                bytes.fromhex(x)
                for x in ("001400020022", "00010001", "013c003213621258")
            ]
            port.response.return_value = bytes(4)
            if stop:
                with self.assertRaisesRegex(RuntimeError, "Step stopped"):
                    cutter.cut(
                        {"commands": commands},
                        port,
                        stop_requested=Mock(side_effect=[False, True, True]),
                    )
            else:
                cutter.cut({"commands": commands}, port)
            packets = [call.args[0] for call in port.send.call_args_list]
            self.assertEqual(
                len(packets), 3 + (len(commands) + bool(commands) if not stop else 0)
            )
            words = (ctypes.c_uint32 * 3).from_buffer_copy(packets[-2][2:])
            encrypt, keys = cutter.encryption()
            encrypt(words, -3, keys[2])
            self.assertEqual(list(words), [12345, 316, 50])
            self.assertEqual(packets[-1], bytes.fromhex("0422000000"))

    def test_oversize_artwork_never_starts_transaction(self):
        class Fake:
            def __init__(self):
                self.sent = []

            def query(self, opcode, size):
                return {
                    0x12: b"\x00\x14\x00\x02\x00\x22",
                    0x14: b"\x00\x01\x00\x01",
                    0x11: b"\x01\x3c\x00\x32\x13\x62\x12\x58",
                }[opcode]

            def send(self, packet):
                self.sent.append(packet)

        port = Fake()
        with self.assertRaisesRegex(ValueError, "actual loaded paper"):
            cutter.cut({"commands": [{"type": "M", "points": [[400, 400]]}]}, port)
        self.assertEqual(port.sent, [])


if __name__ == "__main__":
    unittest.main()
