import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tarfile
import tempfile
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[2]
RELEASE = "0.5.0"
CPYTHON = "3.13.14"
STANDALONE = "20260623"
EXCLUDED = {
    ".git",
    ".DS_Store",
    "__pycache__",
    "build",
    "Build",
    "Runtime",
    "reference_packets",
    "DesignStudio",
    "CricutExpression.swift",
    "Reference",
}


def download(url, target, expected=None):
    with urlopen(url, timeout=60) as remote, target.open("wb") as out:
        shutil.copyfileobj(remote, out)
    with target.open("rb") as file:
        digest = hashlib.file_digest(file, "sha256").hexdigest()
    if expected and digest != expected:
        raise ValueError(f"Checksum mismatch: {target.name}")
    return f"{digest}  {target.name}"


def public_metadata(member):
    member.uid = member.gid = 0
    member.uname = member.gname = ""
    member.mtime = int(member.mtime)
    member.pax_headers = {}
    return member


def source_bundle(output):
    folders = (
        "Acceptance",
        "Examples",
        "Inkscape",
        "LICENSES",
        "Patterns",
        "Resources",
        "Software",
        "Sources",
        "Tests",
    )
    docs = (
        "Build.md",
        "Development.md",
        "Guide.html",
        "Guide.md",
        "Release-0.5.0.md",
        "Third-party.md",
        "Verification.md",
        "project-guide.md",
        "SVGelements-LICENSE.txt",
    )
    files = (
        ".gitignore",
        ".github/workflows/macos.yml",
        ".github/FUNDING.yml",
        "Icon/MatrimStudio.icon/icon.json",
        *(
            str(asset.relative_to(ROOT))
            for asset in sorted((ROOT / "Icon/MatrimStudio.icon/Assets").iterdir())
            if asset.is_file() and not asset.name.startswith(".")
        ),
        "LICENSE",
        "README.md",
        "build-app",
        *(f"docs/{name}" for name in docs),
        *(
            str(image.relative_to(ROOT))
            for image in sorted((ROOT / "docs/images").iterdir())
            if image.is_file()
        ),
    )
    with tarfile.open(
        output / f"Matrim-Studio-{RELEASE}-source.tar.gz", "w:gz"
    ) as archive:
        prefix = f"MatrimStudio-{RELEASE}"
        for file in files:
            archive.add(ROOT / file, f"{prefix}/{file}", filter=public_metadata)
        for folder in folders:
            for file in sorted((ROOT / folder).rglob("*")):
                path = file.relative_to(ROOT)
                if (
                    file.is_file()
                    and not file.is_symlink()
                    and not EXCLUDED.intersection(path.parts)
                    and file.suffix
                    not in {".pyc", ".log", ".enc", ".dmg", ".pkg", ".exe"}
                ):
                    archive.add(file, f"{prefix}/{path}", filter=public_metadata)


def dependency_bundle(output):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        manifests = []
        requirements = (
            (ROOT / "Software/Native/requirements.txt").read_text().splitlines()
        )
        for pair in requirements:
            name, version = pair.split("==")
            with urlopen(
                f"https://pypi.org/pypi/{name}/{version}/json", timeout=30
            ) as remote:
                record = next(
                    url
                    for url in json.load(remote)["urls"]
                    if url["packagetype"] == "sdist"
                )
            manifests.append(
                download(
                    record["url"],
                    root / record["filename"],
                    record["digests"]["sha256"],
                )
            )
        python = f"Python-{CPYTHON}.tar.xz"
        manifests.append(
            download(
                f"https://www.python.org/ftp/python/{CPYTHON}/{python}", root / python
            )
        )
        filename = f"python-build-standalone-{STANDALONE}.tar.gz"
        manifests.append(
            download(
                f"https://codeload.github.com/astral-sh/python-build-standalone/tar.gz/refs/tags/{STANDALONE}",
                root / filename,
            )
        )
        # Match the components pinned by python-build-standalone 20260623.
        for url, digest in (
            ("https://astral-sh.github.io/mirror/files/bzip2-1.0.8.tar.gz",
             "ab5a03176ee106d3f0fa90e381da478ddae405918153cca248e682cd0c4a2269"),
            ("https://github.com/libexpat/libexpat/releases/download/R_2_8_1/expat-2.8.1.tar.xz",
             "10b195ee78160a908388180a8fe3603d4e9a12f4755fbf5f3816b23a9d750da0"),
            ("https://thrysoee.dk/editline/libedit-20240808-3.1.tar.gz",
             "5f0573349d77c4a48967191cdd6634dd7aa5f6398c6a57fe037cc02696d6099f"),
            ("https://github.com/libffi/libffi/releases/download/v3.4.6/libffi-3.4.6.tar.gz",
             "b0dea9df23c863a7a50e825440f3ebffabd65df1497108e5d437747843895a4e"),
            ("https://astral-sh.github.io/mirror/files/mpdecimal-4.0.0.tar.gz",
             "942445c3245b22730fd41a67a7c5c231d11cb1b9936b9c0f76334fb7d0b4468c"),
            ("https://astral-sh.github.io/mirror/files/ncurses-6.5.tar.gz",
             "136d91bc269a9a5785e5f9e980bc76ab57428f604ce3e5a5a90cebc767971cc6"),
            ("https://github.com/openssl/openssl/releases/download/openssl-3.5.7/openssl-3.5.7.tar.gz",
             "a8c0d28a529ca480f9f36cf5792e2cd21984552a3c8e4aa11a24aa31aeac98e8"),
            ("https://www.sqlite.org/2026/sqlite-autoconf-3530100.tar.gz",
             "83e6b2020a034e9a7ad4a72feea59e1ad52f162e09cbd26735a3ffb98359fc4f"),
            ("https://prdownloads.sourceforge.net/tcl/tcl9.0.3-src.tar.gz",
             "2537ba0c86112c8c953f7c09d33f134dd45c0fb3a71f2d7f7691fd301d2c33a6"),
            ("https://github.com/python/cpython-source-deps/archive/tix-8.4.3.6.tar.gz",
             "f7b21d115867a41ae5fd7c635a4c234d3ca25126c3661eb36028c6e25601f85e"),
            ("https://prdownloads.sourceforge.net/tcl/tk9.0.3-src.tar.gz",
             "bf344efadb618babb7933f69275620f72454d1c8220130da93e3f7feb0efbf9b"),
            ("https://github.com/tukaani-project/xz/releases/download/v5.8.3/xz-5.8.3.tar.gz",
             "3d3a1b973af218114f4f889bbaa2f4c037deaae0c8e815eec381c3d546b974a0"),
        ):
            manifests.append(download(url, root / url.rsplit("/", 1)[1], digest))
        for name, url in (
            (
                "mupdf-1.28.2-source.tar.gz",
                "https://mupdf.com/downloads/archive/mupdf-1.28.2-source.tar.gz",
            ),
            (
                "libxml2-2.14.6.tar.xz",
                "https://download.gnome.org/sources/libxml2/2.14/libxml2-2.14.6.tar.xz",
            ),
            (
                "libxslt-1.1.43.tar.xz",
                "https://download.gnome.org/sources/libxslt/1.1/libxslt-1.1.43.tar.xz",
            ),
            (
                "libiconv-1.18.tar.gz",
                "https://ftp.gnu.org/pub/gnu/libiconv/libiconv-1.18.tar.gz",
            ),
            ("zlib-1.3.2.tar.gz", "https://zlib.net/zlib-1.3.2.tar.gz"),
        ):
            manifests.append(download(url, root / name))
        (root / "SHA256SUMS").write_text("\n".join(manifests) + "\n")
        with tarfile.open(
            output / f"Matrim-Studio-{RELEASE}-dependency-source.tar", "w"
        ) as archive:
            for file in sorted(root.iterdir()):
                archive.add(
                    file, f"dependency-source/{file.name}", filter=public_metadata
                )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    parser.add_argument("--dependencies", action="store_true")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    if args.dependencies:
        dependency_bundle(args.output)
    else:
        source_bundle(args.output)
