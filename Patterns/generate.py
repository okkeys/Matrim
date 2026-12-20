import json, math, pathlib

root = pathlib.Path(__file__).parent
presets = []


def add(name, paths):
    commands = []
    for path in paths:
        commands += [
            {"type": "M" if i == 0 else "L", "points": [[round(x, 5), round(y, 5)]]}
            for i, (x, y) in enumerate(path)
        ]
    data = " ".join(c["type"] + ",".join(map(str, c["points"][0])) for c in commands)
    (root / (name + ".svg")).write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" width="10mm" height="10mm" viewBox="0 0 10 10"><path d="{data}" fill="none" stroke="black" stroke-width="0.1"/></svg>\n'
    )
    presets.append({"name": name, "commands": commands})


def ring(cx, cy, r, n=32):
    return [
        (cx + r * math.cos(i * 2 * math.pi / n), cy + r * math.sin(i * 2 * math.pi / n))
        for i in range(n + 1)
    ]


def polygon(n, r=4):
    return ring(5, 5, r, n)


for n, name in [(3, "Triangles"), (4, "Diamonds"), (6, "Hexagons"), (8, "Octagons")]:
    add(name, [polygon(n)])
add("Squares", [[(1, 1), (9, 1), (9, 9), (1, 9), (1, 1)]])
add("Rings", [ring(5, 5, 4)])
add("Bullseye", [ring(5, 5, r) for r in (1, 2.5, 4)])
add(
    "Sunburst",
    [
        [
            (5 + 1.5 * math.cos(i * math.pi / 8), 5 + 1.5 * math.sin(i * math.pi / 8)),
            (5 + 4.5 * math.cos(i * math.pi / 8), 5 + 4.5 * math.sin(i * math.pi / 8)),
        ]
        for i in range(16)
    ],
)
add(
    "Snowflakes",
    [
        [(5, 5), (5 + 4 * math.cos(i * math.pi / 3), 5 + 4 * math.sin(i * math.pi / 3))]
        for i in range(6)
    ]
    + [
        [
            (
                5 + 3 * math.cos(t) + math.cos(t + q),
                5 + 3 * math.sin(t) + math.sin(t + q),
            ),
            (5 + 3 * math.cos(t), 5 + 3 * math.sin(t)),
        ]
        for t in [i * math.pi / 3 for i in range(6)]
        for q in [-math.pi * 3 / 4, math.pi * 3 / 4]
    ],
)
add(
    "Hearts",
    [
        [
            (
                5 + math.sin(t) ** 3 * 4,
                4.5
                - (
                    13 * math.cos(t)
                    - 5 * math.cos(2 * t)
                    - 2 * math.cos(3 * t)
                    - math.cos(4 * t)
                )
                / 4,
            )
            for t in [i * 2 * math.pi / 64 for i in range(65)]
        ]
    ],
)
for petals, name in [(4, "Clovers"), (5, "Flowers"), (6, "Rosettes"), (8, "Daisies")]:
    add(
        name,
        [
            [
                (
                    5 + (2.7 + 1.4 * math.cos(petals * t)) * math.cos(t),
                    5 + (2.7 + 1.4 * math.cos(petals * t)) * math.sin(t),
                )
                for t in [i * math.pi / 64 for i in range(129)]
            ]
        ],
    )
add(
    "Leaves",
    [
        [
            (1 + 8 * t, 5 - 3 * math.sin(t * math.pi))
            for t in [i / 20 for i in range(21)]
        ]
        + [
            (1 + 8 * t, 5 + 3 * math.sin(t * math.pi))
            for t in [1 - i / 20 for i in range(21)]
        ],
        [(1, 5), (9, 5)],
    ],
)
add(
    "Pinwheels",
    [
        [
            (5, 5),
            (5 + 4 * math.cos(t), 5 + 4 * math.sin(t)),
            (5 + 2 * math.cos(t + math.pi / 2), 5 + 2 * math.sin(t + math.pi / 2)),
            (5, 5),
        ]
        for t in [i * math.pi / 2 for i in range(4)]
    ],
)
add(
    "Weave",
    [
        [(0, 1), (4, 1)],
        [(0, 3), (4, 3)],
        [(6, 0), (6, 4)],
        [(8, 0), (8, 4)],
        [(1, 6), (1, 10)],
        [(3, 6), (3, 10)],
        [(6, 7), (10, 7)],
        [(6, 9), (10, 9)],
    ],
)
add("Herringbone", [[(0, 0), (5, 5), (10, 0)], [(0, 5), (5, 10), (10, 5)]])
add("Arrows", [[(1, 5), (9, 5)], [(6, 2), (9, 5), (6, 8)]])
add("Dashes", [[(2, 5), (8, 5)]])
add("Stitches", [[(1, 1), (4, 4)], [(6, 6), (9, 9)]])
add(
    "Spirals",
    [
        [
            (
                5 + (0.2 + 3.8 * i / 160) * math.cos(i * math.pi / 24),
                5 + (0.2 + 3.8 * i / 160) * math.sin(i * math.pi / 24),
            )
            for i in range(161)
        ]
    ],
)
add("Greek key", [[(0, 0), (8, 0), (8, 8), (2, 8), (2, 3), (5, 3), (5, 5)]])
add(
    "Quarter arcs",
    [
        [
            (4 * math.cos(t), 4 * math.sin(t))
            for t in [i * math.pi / 40 for i in range(21)]
        ],
        [
            (10 - 4 * math.cos(t), 10 - 4 * math.sin(t))
            for t in [i * math.pi / 40 for i in range(21)]
        ],
    ],
)
add(
    "Lozenges",
    [[(1, 5), (5, 2), (9, 5), (5, 8), (1, 5)], [(5, 0), (5, 2)], [(5, 8), (5, 10)]],
)
add(
    "Petals",
    [
        [
            (
                5 + 4 * math.sin(2 * t) * math.cos(t),
                5 + 4 * math.sin(2 * t) * math.sin(t),
            )
            for t in [i * math.pi / 64 for i in range(129)]
        ]
    ],
)
add(
    "Loops",
    [
        [
            (5 + 4 * math.sin(t), 5 + 2 * math.sin(2 * t))
            for t in [i * math.pi / 32 for i in range(65)]
        ]
    ],
)
add(
    "Chain links",
    [
        [
            (5 + 4 * math.cos(t), 5 + 2 * math.sin(t))
            for t in [i * math.pi / 16 for i in range(33)]
        ]
    ],
)
add(
    "Double waves",
    [
        [(i / 4, 3 + math.sin(i * math.pi / 20)) for i in range(41)],
        [(i / 4, 7 + math.sin(i * math.pi / 20)) for i in range(41)],
    ],
)
add(
    "Terrazzo",
    [
        [(1, 1), (3, 2), (2, 4), (1, 1)],
        [(7, 1), (9, 1), (8, 4), (7, 1)],
        [(4, 5), (7, 6), (6, 9), (3, 8), (4, 5)],
    ],
)
add(
    "Fan",
    [
        [
            (5 + 4 * math.cos(t), 9 - 7 * math.sin(t))
            for t in [i * math.pi / 40 for i in range(41)]
        ]
    ]
    + [
        [(5, 9), (5 + 4 * math.cos(t), 9 - 7 * math.sin(t))]
        for t in [i * math.pi / 8 for i in range(9)]
    ],
)
(root / "Presets.json").write_text(json.dumps(presets, separators=(",", ":")) + "\n")
print(f"{len(presets)} SVG pattern tiles")
