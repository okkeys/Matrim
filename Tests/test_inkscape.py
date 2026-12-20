import importlib.util
import pathlib
import sys
import tempfile
import types
import unittest
import xml.etree.ElementTree as ET
from unittest.mock import patch

sys.modules["inkex"] = types.SimpleNamespace(
    EffectExtension=object, AbortExtension=RuntimeError
)
spec = importlib.util.spec_from_file_location(
    "matrim_extension",
    pathlib.Path(__file__).parents[1] / "Inkscape/send_to_matrim.py",
)
extension = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extension)


class HandoffTests(unittest.TestCase):
    def test_copy_is_independent_and_only_opens_app(self):
        with tempfile.TemporaryDirectory() as folder:
            home = pathlib.Path(folder)
            app = home / "Applications/Matrim Studio.app"
            app.mkdir(parents=True)
            original = home / "Original.svg"
            original.write_text(
                '<svg xmlns="http://www.w3.org/2000/svg"><path d="M0,0L10,10"/></svg>'
            )
            before = original.read_bytes()
            copy_dir = home / "handoff"
            copy_dir.mkdir()
            instance = extension.SendToMatrim()
            instance.document = ET.parse(original)
            with (
                patch.object(pathlib.Path, "home", return_value=home),
                patch.object(extension.tempfile, "mkdtemp", return_value=str(copy_dir)),
                patch.object(extension.subprocess, "run") as opened,
            ):
                instance.effect()
            copy = copy_dir / "Inkscape Artwork.svg"
            assert original.read_bytes() == before
            assert (
                ET.parse(copy)
                .getroot()
                .find("{http://www.w3.org/2000/svg}path")
                .get("d")
                == "M0,0L10,10"
            )
            assert opened.call_args.args[0] == [
                "/usr/bin/open",
                "-a",
                str(app),
                str(copy),
            ]

    def test_missing_app_refuses_handoff(self):
        with tempfile.TemporaryDirectory() as folder:
            instance = extension.SendToMatrim()
            with (
                patch.object(pathlib.Path, "home", return_value=pathlib.Path(folder)),
                patch.object(pathlib.Path, "exists", return_value=False),
                patch.object(extension.subprocess, "run") as opened,
            ):
                with self.assertRaises(RuntimeError):
                    instance.effect()
                opened.assert_not_called()


unittest.main()
