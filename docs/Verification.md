# Test Matrim Studio

Run `./build-app` for the automated checks. They cover project save and export, file and geometry limits, pattern and image conversion, Illustrator layer selection, Inkscape handoff, cutter packet handling, and update version comparisons. They do not open USB or establish physical cutter support.

## Check the editor

1. Open [Cut-and-Draw.cutter](../Examples/Cut-and-Draw.cutter). Preview the outline and both pen steps. Export one step and check that the other layers are absent from the SVG.
2. Import [the layered PDF](../Examples/Layered-artboards.pdf). Check that the hidden layer starts unchecked and the selected colors land in separate pen steps.
3. Import [the transparent PNG](images/pattern-source.png). Apply a pattern and check that the center stays empty. Save and reopen the project to check that its layers and steps survive.

## Check a cutter

Start with **Identify** and note the reported model and firmware. Use a pen and scrap for the first attended motion test. Check origin, scale, and step alignment before using a blade. A USB acknowledgement is not proof that the tool or artwork moved as intended. Record firmware and physical results in the release notes.
