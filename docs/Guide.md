# Matrim Studio user guide

Matrim Studio lets you lay out artwork on a mat and run one pen or blade step at a time on a Cricut Expression.

## Install

Download the **Universal** ZIP from the [latest release](https://github.com/okkeys/Matrim/releases/latest) unless you know you want the Apple silicon (`arm64`) or Intel (`x86_64`) one. Unzip it and drag **Matrim Studio** to Applications. The app is ad hoc signed. If macOS blocks the first launch after download, verify the archive before opening it. Go to **System Settings → Privacy & Security** and click **Open Anyway**.

## Supported hardware

- **Cricut Expression** over USB. Firmware 2.31, 2.34, 2.35, and 2.43 are recognized. Use **Identify** to check your machine.
- **Cricut Personal** with firmware 1.31 or 1.34. Pen steps are experimental.
- **Other cutters** can use step SVGs exported from Matrim Studio.

The app supports macOS 14 or later on Apple silicon and Intel.

## Import artwork

Choose **File → Import Artwork**.

- For **SVG**, convert text and effects to plain paths first. Linked images and filters are not imported.
- For **Adobe Illustrator**, turn on **Create PDF Compatible File** when saving. In Matrim Studio, choose an artboard and select its layers from an Illustrator file or layered PDF. Visible layers start checked. Paths stay editable and grouped by source layer. Colors are assigned to pen steps.
- Import a **PNG** or another image macOS can open. You can trace an outline, separate colors, or fill a shape with a pattern.

## Arrange the mat

1. Set the mat size in **Mat & Machine**. Use **Paper** to mark where a smaller sheet sits on the mat. This is a placement guide, not a sensor or cut line.
2. Select artwork on the mat or in **Layers**. Move it on the canvas or enter its position, size, and angle. Use the grid and snapping to align it.
3. Use the eye and lock controls to hide layers or prevent edits. **New Part** groups related layers. **Raise** and **Lower** change their stacking order. **Split Paths** separates subpaths so you can edit or assign them individually.
4. Save as a `.cutter` project to keep the layout, steps, layers, and image settings.

## Draw or cut

1. In **Steps**, add a **Marker** step for pen lines or a **Cutter** step for blade paths. Assign each layer to its step and put the steps in the order you want them to run.
2. Select a step and choose **Preview**. Only the selected step's toolpaths are shown. To use a different cutter's software, choose **File → Export Step SVG**.
3. For a USB job, connect the Cricut Expression and use **Identify** under **Mat & Machine**. If several serial devices are connected, select the cutter's port.
4. Load the mat, fit the tool for the current step, and check placement, pressure, and speed. Use **Run Step** and confirm. Leave the sheet in place between steps if the passes need to line up.

Start with a pen and scrap to check scale and origin before cutting. **Default Position** returns to a reference point on the loaded mat. It does not recalibrate sensors.

## Trace and fill

Use **Convert** to make an outline, split an image into colors, or fill a shape with a pattern. Check the preview as you adjust the mask, spacing, or angle. For a custom tile, use a plain SVG. Select the patterned layer and choose **Edit Image Style** to change its saved settings without replacing the original shape.

## Inkscape

[Inkscape](https://inkscape.org/) is optional. Matrim Studio opens SVGs without it. To send artwork directly from Inkscape, download `Matrim-Studio-0.5.0-source.tar.gz` from the [latest release](https://github.com/okkeys/Matrim/releases/latest), open it, and in Terminal run `./Inkscape/install` from its folder. Then reopen Inkscape. Choose **Extensions → Matrim Studio → Send to Matrim Studio** to open a copy of the artwork without starting a job.

## Shortcuts

- **V**, **H**, and **R** select Move, Hand, and Rotate.
- **Esc** clears the selection. Arrow keys nudge by 1 mm. Hold **Shift** to nudge by 10 mm.
- **Command–P** previews the selected step.

## Updates and troubleshooting

- **Matrim Studio → Check for Updates** checks GitHub only when you choose it. It opens the release page if there's a newer version. It does not install updates. The GitHub and Fourthwall copies use the same check.
- If the cutter isn't detected, reconnect it, turn it on, close any other app using its USB port, and try **Identify** again.
- If a job won't run, check that the mat is loaded and the selected paths fit on the mat and inside any paper guide.

## Example project

Open [Cut and Draw](../Examples/Cut-and-Draw.cutter) and preview each of its two pen passes and the blade pass. Export one step as an SVG to inspect the paths without connecting a cutter.

[Documentation index](project-guide.md)
