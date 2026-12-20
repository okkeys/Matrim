import os
import platform
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
original = here.parent / "Sources/licut/src"
adapted = here / "Reference"
adapted.mkdir(exist_ok=True)
for filename in ("licut_io.cpp", "licut_io.h"):
    source = (original / filename).read_text()
    before = "SendCmd( unsigned char cmd"
    assert source.count(before) == 1
    source = source.replace(before, "SendCmd( unsigned int cmd")
    (adapted / filename).write_text(source)
env = dict(os.environ, TMPDIR=tempfile.gettempdir())
if platform.machine() == "x86_64" and Path("/usr/bin/arch").exists():
    command = ["/usr/bin/arch", "-arm64"] if subprocess.run(["/usr/sbin/sysctl", "-in", "sysctl.proc_translated"], capture_output=True, text=True).stdout.strip() == "1" else []
else:
    command = []
subprocess.run(
    [
        *command,
        "xcrun",
        "clang++",
        "-target",
        f"{platform.machine()}-apple-macosx14.0",
        "-std=c++11",
        "-I",
        str(adapted),
        str(here / "reference_packets.cpp"),
        str(adapted / "licut_io.cpp"),
        "-o",
        str(here / "reference_packets"),
    ],
    env=env,
    check=True,
)
