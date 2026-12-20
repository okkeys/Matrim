# Credits and licenses

My code is GPL-2.0-or-later. The app bundles PyMuPDF and MuPDF under AGPL-3.0, so the app as a whole is GPL-3.0 with AGPL-3.0. These components keep their own licenses. Full license texts are in [LICENSES](../LICENSES/).

| Project | What Matrim Studio uses | License |
| --- | --- | --- |
| [libcutter](https://github.com/vangdfang/libcutter) | Legacy model IDs, behavior reference and the `btea` routine. Vendored at `d7711ed396aac542781fc4c81dbe6d0eb787b3fd`. | LGPL-2.1-or-later for the library. The included `btea.c` routine is public domain. |
| [licut](https://sourceforge.net/projects/licut/) by Henry Groover and contributors | Legacy USB protocol and independent packet tests from the [Fordi mirror](https://github.com/Fordi/licut), revision `033a0363af741c123835a10512cf0a56bda01379`. | GPLv2 |
| [Phosphor Icons](https://phosphoricons.com/) | Toolbar icons. Other icons use SF Symbols. | [MIT](../Resources/Phosphor-LICENSE) |
| [svgelements](https://github.com/meerk40t/svgelements) | SVG paths, shapes and transforms. | [MIT](SVGelements-LICENSE.txt) |
| [pypdf](https://github.com/py-pdf/pypdf) | PDF pages and Illustrator layer data. | BSD-3-Clause |
| [PyMuPDF](https://github.com/pymupdf/PyMuPDF) and [MuPDF](https://mupdf.com/) by Artifex | PDF rendering and vector extraction. | [AGPL-3.0](../LICENSES/AGPL-3.0.txt), with the app as a whole under [GPL-3.0](../LICENSES/GPL-3.0.txt) |
| [picosvg](https://github.com/googlefonts/picosvg) and [skia-pathops](https://github.com/fonttools/skia-pathops) | Stroke expansion, clipping and path operations. | Apache-2.0 and BSD-3-Clause, respectively |
| [lxml](https://lxml.de/), [libxml2 and libxslt](https://download.gnome.org/sources/), and [Abseil Python](https://abseil.io/) | XML and Python helpers used by picosvg. | BSD, MIT-style, and Apache-2.0. See the wheel notices. |
| [CPython](https://www.python.org/) and [python-build-standalone](https://github.com/astral-sh/python-build-standalone) | Python interpreter and standard library. | PSF License. Component notices are in [LICENSES/Python](../LICENSES/Python/). |
| [GNU libiconv](https://www.gnu.org/software/libiconv/) and [zlib](https://zlib.net/) | Built into the lxml wheel. | LGPL-2.1-or-later and zlib |

MuPDF includes FreeType, HarfBuzz, jbig2dec, OpenJPEG, Little CMS, Tesseract, Leptonica, brotli, zxing-cpp and zint. Their notices are in [LICENSES/MuPDF](../LICENSES/MuPDF/). This software is based in part on the work of the Independent JPEG Group. Portions of this software are copyright © The FreeType Project (www.freetype.org). All rights reserved.

Apple's AppKit, Core Graphics, Core Image, Core Text, Image I/O and Vision provide the native UI, drawing and image tools. [Inkscape](https://inkscape.org/) is an optional, separate SVG editor. Neither Inkscape nor Cricut firmware is distributed with Matrim Studio. Cricut is a trademark of Cricut, Inc. Illustrator is a trademark of Adobe. MuPDF is a trademark of Artifex Software, Inc. Python is a trademark of the Python Software Foundation.

Vendor protocol behavior was compared with Cricut DesignStudio. My firmware update script in `Software/Stock-USB` is GPL-2.0-or-later like the rest of Matrim Studio. Vendor files, firmware payloads and installers are not included.

The original vendored sources and notices are under [Software/Sources](../Software/Sources/). That tree also preserves libcutter's [libsvg 0.1.4 source archive](../Software/Sources/libcutter/deps/libsvg-0.1.4.tar.gz). The offline licut reference adapts the variadic command argument to match ARM64 C++ argument promotion.

Python dependency versions are recorded in [requirements.txt](../Software/Native/requirements.txt), and wheel notices are included with their metadata in the app. The release has separate app and dependency source archives. Keep both next to the binary and preserve the original notices.
