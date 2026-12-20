import base64
from io import BytesIO
from pathlib import Path

from pypdf import PdfReader, PdfWriter
from pypdf.generic import ContentStream, NameObject

PAINT_PATH = set(b"S s f F f* B B* b b*".split())
OTHER_PAINT = {b"Do", b"sh", b"Tj", b"TJ", b"'", b'"', b"INLINE IMAGE"}


def read_artboards(filename, number=0, selected=None):
    import pymupdf

    source = Path(filename)
    if source.stat().st_size > 100_000_000:
        raise ValueError("Illustrator import supports files up to 100 MB")
    with source.open("rb") as file:
        if b"%PDF-" not in file.read(1024):
            raise ValueError(
                "Save the Illustrator file with Create PDF Compatible File enabled."
            )
    reader = PdfReader(source)
    if reader.is_encrypted or not 1 <= len(reader.pages) <= 256:
        raise ValueError("Choose an unlocked Illustrator file of up to 256 artboards.")
    if not number:
        with pymupdf.open(source) as doc:
            return {"boards": [thumbnail(page, False) for page in doc]}
    if not 1 <= number <= len(reader.pages):
        raise ValueError("Invalid artboard")
    page = reader.pages[number - 1]
    resources = page.get("/Resources", {}).get_object() if "/Resources" in page else {}
    properties = (
        resources.get("/Properties", {}).get_object()
        if "/Properties" in resources
        else {}
    )
    config = reader.root_object.get("/OCProperties", {}).get("/D", {})
    default_on = config.get("/BaseState") != "/OFF"
    on = {x.idnum for x in config.get("/ON", [])}
    off = {x.idnum for x in config.get("/OFF", [])}
    stack, labels, runs, marks = [], {}, [], []
    stream = page.get_contents()
    if stream is None:
        return {"layers": [], "paths": []}
    ops = stream.operations
    if len(ops) > 500000:
        raise ValueError("Artboard exceeds 500,000 drawing operations")
    for args, op in ops:
        if op in (b"BDC", b"BMC"):
            group = None
            if op == b"BDC" and args[0] == "/OC":
                obj = properties[args[1]] if isinstance(args[1], str) else args[1]
                if obj.get("/Type") != "/OCG":
                    raise ValueError(
                        "This artboard uses unsupported conditional layer visibility."
                    )
                ref = obj.indirect_reference.idnum
                labels[ref] = (
                    str(obj.get("/Name", "Layer")),
                    ref in on or (default_on and ref not in off),
                )
                group = ref
            stack.append(group)
        elif op == b"EMC":
            if not stack:
                raise ValueError("This artboard has unbalanced layer markers")
            stack.pop()
        paint = op in PAINT_PATH or op in OTHER_PAINT
        if paint:
            key = tuple(g for g in stack if g is not None)
            if not runs or runs[-1] != key:
                runs.append(key)
        marks.append(len(runs) - 1 if paint else None)
    if stack:
        raise ValueError("This artboard has unbalanced layer markers")
    if len(runs) > 128:
        raise ValueError("Artboard exceeds 128 painted layer runs")
    layers, total, total_segments = [], 0, 0
    paths = []
    for i, key in enumerate(runs):
        layer_id = "/".join(map(str, key)) or "base"
        name = " / ".join(labels[g][0] for g in key) or "Artwork"
        if selected is not None and layer_id not in selected:
            continue
        output = ContentStream(None, reader)
        operations = []
        for (args, op), mark in zip(ops, marks):
            if op in (b"BDC", b"BMC", b"EMC"):
                continue
            if mark is None or mark == i:
                operations.append((args, op))
            elif op in PAINT_PATH:
                operations.append(([], b"n"))
        output.operations = operations
        writer = PdfWriter()
        single = writer.add_page(
            page, excluded_keys=("/PieceInfo", "/Metadata", "/Annots", "/Contents")
        )
        single.replace_contents(output)
        single.compress_content_streams()
        data = BytesIO()
        writer.write(data)
        total += data.tell()
        if total > 60_000_000:
            raise ValueError("Selected artboard exceeds 60 MB of layer data")
        with pymupdf.open(stream=data.getvalue(), filetype="pdf") as doc:
            layer = doc[0]
            if selected is None:
                preview = thumbnail(layer, True)
                layers.append(
                    {
                        "id": layer_id,
                        "name": name,
                        "visible": all(labels[g][1] for g in key),
                        "preview": preview,
                    }
                )
            else:
                try:
                    new_paths = vector_paths(layer, layer_id, name)
                    total_segments += sum(len(path["commands"]) for path in new_paths)
                    if total_segments > 100000 or len(paths) + len(new_paths) > 1000:
                        raise ValueError(
                            "Artboard exceeds 100,000 segments or 1,000 paths"
                        )
                    paths.extend(new_paths)
                except Exception as error:
                    raise ValueError(f"{name} on artboard {number}: {error}") from error
    return {"layers": layers, "paths": paths}


def thumbnail(page, alpha):
    import pymupdf

    scale = 180 / max(page.rect.width, page.rect.height)
    pix = page.get_pixmap(matrix=pymupdf.Matrix(scale, scale), alpha=alpha)
    return base64.b64encode(pix.tobytes("png")).decode("ascii")


def vector_paths(page, layer_id, name):
    from picosvg.svg import SVG
    from xml.etree import ElementTree as ET
    from svgelements import (
        Path as VectorPath,
        Move,
        Close,
        Line,
        CubicBezier,
        QuadraticBezier,
    )

    svg = SVG.fromstring(page.get_svg_image())
    svg = svg.topicosvg().clip_to_viewbox()
    import pathops
    from picosvg.svg_pathops import skia_path, svg_commands
    from picosvg.svg_types import SVGPath

    result = []
    count = 0

    def collect(parent):
        output = []
        for element in parent:
            tag = element.tag.rsplit("}", 1)[-1]
            if tag == "defs" and not len(element):
                continue
            opacity = float(element.get("opacity", 1)) * float(
                element.get("fill-opacity", 1)
            )
            if tag == "g" and set(element.attrib) <= {"opacity", "id"}:
                children = collect(element)
                if opacity != 1 and len(children) > 1:
                    raise ValueError(
                        "Outline this multicolor transparency group before importing."
                    )
                output.extend((c, a * opacity, r) for c, a, r in children)
                continue
            if tag != "path" or set(element.attrib) - {
                "d",
                "fill",
                "fill-rule",
                "id",
                "opacity",
                "fill-opacity",
            }:
                raise ValueError(
                    "Convert gradients, images and complex paint effects to solid paths first."
                )
            color = element.get("fill", "#000000")
            color = {"black": "#000000", "white": "#ffffff"}.get(color, color)
            if not color.startswith("#") or len(color) != 7:
                raise ValueError("Unsupported fill: " + color)
            shape = SVGPath(d=element.get("d", ""))
            region = skia_path(shape.as_cmd_seq(), element.get("fill-rule", "nonzero"))
            if opacity == 1 and output and output[-1][:2] == (color, 1):
                try:
                    output[-1] = (
                        color,
                        1,
                        pathops.op(output[-1][2], region, pathops.PathOp.UNION),
                    )
                    continue
                except pathops.PathOpsError:
                    pass
            region.simplify()
            output.append((color, opacity, region))
        return output

    for color, opacity, region in collect(ET.fromstring(svg.tostring())):
        commands = []

        def add(kind, *points):
            commands.append(
                {
                    "type": kind,
                    "points": [[p.x * 25.4 / 72, p.y * 25.4 / 72] for p in points],
                }
            )

        for part in VectorPath(SVGPath.from_commands(svg_commands(region)).d):
            if isinstance(part, Move):
                add("M", part.end)
            elif isinstance(part, (Close, Line)):
                add("L", part.end)
            elif isinstance(part, CubicBezier):
                add("C", part.start, part.control1, part.control2, part.end)
            elif isinstance(part, QuadraticBezier):
                a, b, c = part.start, part.control, part.end
                add("C", a, a + (b - a) * 2 / 3, c + (b - c) * 2 / 3, c)
            else:
                raise ValueError("Unsupported curve in layer")
        if len(commands) > 1:
            count += len(commands)
            if count > 100000:
                raise ValueError("Layer exceeds 100,000 segments")
            result.append(
                {
                    "layer": layer_id,
                    "name": name,
                    "color": color,
                    "opacity": opacity,
                    "commands": commands,
                }
            )
    return result
