# How Matrim Studio works

Matrim Studio is a Swift AppKit editor backed by a local Python process. A `.cutter` file records geometry, placement, layers and ordered tool steps. The selected step becomes an SVG. The Python backend interprets the SVG, enforces mat bounds and prepares a preview or an attended USB job.

| Path in the project | Responsibility |
| --- | --- |
| `Sources/` | App window, editable model, image and Illustrator workflows, and step controls |
| `Software/Native/` | SVG processing, PDF/Illustrator import, USB backend, and release packaging |
| `Examples/` and `Patterns/` | Editable projects, input art and built-in tiles |
| `Tests/` | Model, handoff and import checks |
| `Inkscape/` | Optional extension that opens a copy in Matrim Studio |

On a Mac with Xcode Command Line Tools and Python 3.13, run `./build-app` in the project checkout. It builds an app in `build/` and runs checks for import, editable geometry, export and packet handling. Use the packaging guide for the pinned standalone Python and the matching dependency sources.

For a native smoke test, open an example, preview its passes, export one step, then save and reopen the project. A physical check needs an attended Expression, a pen and scrap paper. Identify the machine and check origin, scale and alignment before fitting a blade.

[Build and packaging reference](Build.md) · [Credits and licenses](Third-party.md) · [Documentation index](project-guide.md)
