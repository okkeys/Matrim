import sys
import tempfile
from pathlib import Path

import pymupdf

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Software/Native"))
from illustrator import read_artboards


def compare(filename, number):
    with pymupdf.open(filename) as doc:
        page = doc[number - 1]
        width, height = page.rect.width, page.rect.height
        original = page.get_pixmap()
    layers = read_artboards(filename, number)["layers"]
    drawing = read_artboards(
        filename, number, [x["id"] for x in layers if x["visible"]]
    )["paths"]
    paths = []
    for shape in drawing:
        d = []
        for cmd in shape["commands"]:
            points = cmd["points"][1:] if cmd["type"] == "C" else cmd["points"]
            d.append(
                cmd["type"]
                + " ".join(f"{x * 72 / 25.4},{y * 72 / 25.4}" for x, y in points)
            )
        paths.append(
            f'<path fill="{shape["color"]}" fill-rule="evenodd" opacity="{shape["opacity"]}" d="{" ".join(d)}"/>'
        )
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}">{"".join(paths)}</svg>'
    with pymupdf.open(stream=svg.encode(), filetype="svg") as doc:
        rendered = doc[0].get_pixmap()
    assert (original.width, original.height) == (rendered.width, rendered.height)
    a, b = original.samples, rendered.samples
    error = sum(abs(x - y) for x, y in zip(a, b)) / (255 * len(a))
    print(
        f"Artboard {number}: {len(drawing)} vector objects, mean RGB difference {error:.3%}",
        flush=True,
    )
    assert error < 0.018


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as folder:
        file = Path(folder) / "layers.ai.ps"
        with pymupdf.open() as doc:
            back = doc.add_ocg("Background")
            front = doc.add_ocg("Foreground")
            hidden = doc.add_ocg("Alternate", on=False)
            page = doc.new_page(width=80, height=90)
            for group, bounds, color in [
                (back, (10, 20, 70, 80), (1, 0, 0)),
                (front, (25, 40, 60, 60), (0, 0, 1)),
                (hidden, (0, 0, 35, 35), (0, 1, 0)),
            ]:
                page.draw_rect(bounds, color=None, fill=color, oc=group)
            doc.new_page(width=60, height=50).draw_circle(
                (28, 20), 10, color=None, fill=(0, 0, 0)
            )
            doc.save(file)
        assert len(read_artboards(file)["boards"]) == 2
        layers = read_artboards(file, 1)["layers"]
        assert [x["visible"] for x in layers] == [True, True, False]
        alternate = read_artboards(file, 1, [layers[2]["id"]])["paths"]
        assert [x["color"] for x in alternate] == ["#00ff00"]
        compare(file, 1)
        compare(file, 2)
    if len(sys.argv) == 2:
        for number in range(1, len(read_artboards(sys.argv[1])["boards"]) + 1):
            compare(sys.argv[1], number)
