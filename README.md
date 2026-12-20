![Matrim Studio icon](docs/images/matrim-icon.png)

# Matrim Studio 0.5.0

[Documentation](docs/project-guide.md)

Import vector or raster art, assign steps paths to pen colors or blade, and run them over USB on a Cricut in easy steps **(only tested on 2006 Expression)**.

[![Buy a copy on Fourthwall](https://img.shields.io/badge/Support_on_Fourthwall-6A42E8?style=flat-square)](https://okish-shop.fourthwall.com/products/matrim-studio)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-FF6433?style=flat-square&logo=ko-fi&logoColor=white)](https://ko-fi.com/ok_keys)
[![GitHub Sponsors](https://img.shields.io/badge/GitHub_Sponsors-EA4AAA?style=flat-square&logo=githubsponsors&logoColor=white)](https://github.com/sponsors/okkeys)

[![Website](https://img.shields.io/badge/okkeys.net-24292f?style=flat-square)](https://okkeys.net/)
[![Bluesky](https://img.shields.io/badge/Bluesky-0285FF?style=flat-square&logo=bluesky&logoColor=white)](https://bsky.app/profile/okkeys.net)
[![YouTube](https://img.shields.io/badge/YouTube-FF0000?style=flat-square&logo=youtube&logoColor=white)](https://www.youtube.com/@okkeys)
[![Twitch](https://img.shields.io/badge/Twitch-9146FF?style=flat-square&logo=twitch&logoColor=white)](https://www.twitch.tv/ok_keys)
[![GitHub](https://img.shields.io/badge/GitHub-24292f?style=flat-square&logo=github&logoColor=white)](https://github.com/okkeys)

macOS 14 or later · Apple silicon and Intel

![Full Matrim Studio window showing the CheeseBurgon artwork, pen steps, layers, and machine controls](docs/images/cheeseburgon-full-window.webp)

## Download

[![Download for macOS](https://img.shields.io/badge/Download_for_macOS-24292f?style=flat-square&logo=apple&logoColor=white)](https://github.com/okkeys/Matrim/releases/latest)

Download **Universal** from the [latest release](https://github.com/okkeys/Matrim/releases/latest). Separate Apple silicon and Intel ZIPs are also available.

Unzip the download and drag **Matrim Studio** to Applications. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and click **Open Anyway**.

Optional Paid version for those who want to support (no special features)! $9.99 [![Buy a copy on Fourthwall](https://img.shields.io/badge/Support_on_Fourthwall-6A42E8?style=flat-square)](https://okish-shop.fourthwall.com/products/matrim-studio)

<p>
<img src="docs/images/expression-mat.jpg" width="48%" alt="The black outline and shadows finished on the mat">
<img src="docs/images/expression-green-pen.webp" width="48%" alt="A green pen adding a crosshatch behind the lettering">
</p>

## What it works with

- **Cricut Expression** on firmware 2.31, 2.34, 2.35, or 2.43, over its USB cable. Use **Identify** to check yours.
- **Cricut Personal** on firmware 1.31 or 1.34 can run pen steps only, and that support is experimental.
- **Any other cutter or plotter**: export each step as an SVG and open it in that machine’s software.

This [archived Cricut DesignStudio installer](https://archive.org/download/font-update-v-121009/CDS_10404220.exe) from archive.org contains Expression firmware. Using app without cricut, like just for importing and exporting doesnt require this software.
## Examples

### Basic shapes

[Open the Cut and Draw example](Examples/Cut-and-Draw.cutter).

![The triangle, diamond, and cut rectangle in the Matrim workspace](docs/images/workspace.jpg)

| Blue pen | Red pen | Blade |
| --- | --- | --- |
| ![Triangle path](docs/images/shape-blue.png) | ![Diamond path](docs/images/shape-red.png) | ![Rectangle cut path](docs/images/shape-cut.png) |

### From Illustrator to the cutter

Artwork by [@CheeseBurgon](https://bsky.app/profile/cheeseburgon.bsky.social).

![Illustrator artwork separated into red background, black outline, and white cutout](docs/images/cheeseburgon-source-layers.png)

| Red pen layer | Black pen layer | Blade path |
| --- | --- | --- |
| ![Solid red behind the lettering, with no pattern](docs/images/cheeseburgon-red-pen.png) | ![Solid black lettering and shadows after masking](docs/images/cheeseburgon-black-pen.png) | ![Dark rectangular cut path around a faint preview of the logo](docs/images/cheeseburgon-cut.png) |

| Solid color | Herringbone | Crosshatch |
| --- | --- | --- |
| ![The full logo with its solid red background](docs/images/cheeseburgon-no-fill.png) | ![Herringbone clipped to the red background](docs/images/cheeseburgon-herringbone.png) | ![Crosshatch clipped to the red background](docs/images/cheeseburgon-crosshatch.png) |

<p>
<img src="docs/images/expression-crosshatch.webp" width="32%" alt="A Cricut Expression drawing a pink fill and crosshatch with Matrim Studio">
<img src="docs/images/expression-outline.webp" width="32%" alt="The Expression drawing the black outline of the logo">
<img src="docs/images/expression-finished.jpg" width="32%" alt="A finished card with a red spiral fill behind the lettering">
</p>

**(!)** This app is still work in progress and has issues. do not expect frequent updates unless there is alot of interest.

## Features

- Import SVGs, images, layered PDFs, and Illustrator files saved with **Create PDF Compatible File**.
- Group, hide, lock, or split paths.
- Trace images, separate colors, or fill a shape with a built-in pattern or an SVG tile.
- Save the editable project or export individual steps as SVG for another cutter.

[Inkscape](https://inkscape.org/) is optional. The [extension](docs/Guide.md#inkscape) sends an SVG copy to Matrim.

[User guide](docs/Guide.md) · [Build](docs/Build.md) · [Credits and licenses](docs/Third-party.md)

## License

The project code is [GPL-2.0-or-later](LICENSE). Bundled PyMuPDF and MuPDF are [AGPL-3.0](LICENSES/AGPL-3.0.txt). The combined app is distributed under [GPL-3.0](LICENSES/GPL-3.0.txt) and AGPL-3.0.

Each release includes the app source and the source for its bundled dependencies.

The example artwork by [@CheeseBurgon](https://bsky.app/profile/cheeseburgon.bsky.social) is excluded from the project license.

Matrim Studio is an independent project and is not affiliated with or endorsed by Cricut, Inc.
