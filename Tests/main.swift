import AppKit
import ImageIO
import UniformTypeIdentifiers

try modelSelfTest()
let update = StudioRelease(tag_name: "v1.10.0", draft: false, prerelease: false)
let updateURL = try update.updateURL(installed: "1.9.0")
let sameVersion = try update.updateURL(installed: "1.10.0")
let newerInstalled = try update.updateURL(installed: "2.0.0")
assert(updateURL?.absoluteString == "https://github.com/okkeys/Matrim/releases/tag/v1.10.0")
assert(sameVersion == nil && newerInstalled == nil)
assert(
    (try? StudioRelease(tag_name: "v1.10.0/other", draft: false, prerelease: false)
        .updateURL(installed: "1.0.0")) == nil)
assert(
    (try? StudioRelease(tag_name: "v1.10.0", draft: false, prerelease: true)
        .updateURL(installed: "1.0.0")) == nil)
assert(
    (try? StudioRelease(tag_name: "v1.10.0", draft: true, prerelease: false)
        .updateURL(installed: "1.0.0")) == nil)
print("PASS: update version ordering, stable release filtering and official release URLs")
let rectangle = try StudioImport.shape(ellipse: false)
do {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data(repeating: 0, count: 17).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    let accepted = try readStudioFile(url, limit: 17, label: "Fixture")
    assert(accepted.count == 17)
    assert((try? readStudioFile(url, limit: 16, label: "Fixture")) == nil)
    var invalid = StudioDocument()
    var item = rectangle
    item.intrinsicWidth = .leastNonzeroMagnitude
    invalid.artworks = [item]
    assert((try? invalid.validated()) == nil)
    let line = CutCommand(type: "L", points: [[1, 1]])
    assert((try? Artwork(name: "Missing move", commands: [line])) == nil)
}
let ellipse = try StudioImport.shape(ellipse: true)
assert(rectangle.commands.count == 5)
assert(ellipse.commands.contains { $0.type == "C" })
let text = try StudioImport.text("Ab", family: "Helvetica", height: 25.4)
assert(abs(text.height - 25.4) < 0.001)
assert(text.commands.count > 10)
let context = CGContext(
    data: nil, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(gray: 1, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
context.setFillColor(CGColor(gray: 0, alpha: 1))
context.fillEllipse(in: CGRect(x: 48, y: 48, width: 160, height: 160))
let location = FileManager.default.temporaryDirectory.appendingPathComponent(
    "matrim-trace-test-\(UUID().uuidString).png")
defer { try? FileManager.default.removeItem(at: location) }
let destination = CGImageDestinationCreateWithURL(location as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
assert(CGImageDestinationFinalize(destination))
let traced = try StudioImport.trace(location, threshold: 0.5, inverted: false, width: 100, detail: 0.001)
assert(traced.commands.count >= 8)
assert(traced.width > 50 && traced.width < 75)
assert(abs(traced.width - traced.height) < 2)
print("PASS: native rectangle/ellipse, real font outlines, bitmap-to-vector contour tracing")

let alphaContext = CGContext(
    data: nil, width: 128, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
alphaContext.setFillColor(CGColor(gray: 1, alpha: 1))
alphaContext.fill(CGRect(x: 8, y: 8, width: 112, height: 80))
alphaContext.clear(CGRect(x: 44, y: 32, width: 40, height: 32))
let alphaData = NSMutableData()
let alphaDestination = CGImageDestinationCreateWithData(alphaData, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(alphaDestination, alphaContext.makeImage()!, nil)
assert(CGImageDestinationFinalize(alphaDestination))
var recipe = RasterRecipe(
    source: alphaData as Data, sourceName: "Transparent Ring.png", threshold: 0.5, inverted: false, width: 80,
    detail: 0.001)
recipe.pattern = "Directional lines"
recipe.spacing = 5
recipe.angle = 0
let alphaMask = try RasterMask(recipe: recipe)
assert(!alphaMask.contains(CGPoint(x: 40, y: 30)))
assert(alphaMask.contains(CGPoint(x: 10, y: 10)))
assert(!alphaMask.contains(CGPoint(x: 1, y: 1)))
let patterned = try StudioPatterns.bake(recipe)
assert(patterned.intrinsicWidth == 80 && patterned.intrinsicHeight == 60)
assert(patterned.commands.count > 10)
func checkMask(_ item: Artwork, _ mask: RasterMask) {
    var previous: [Double]?
    for command in item.commands {
        let p = command.points[0]
        if command.type == "L", let a = previous {
            for i in 1..<20 {
                let t = Double(i) / 20
                assert(
                    mask.contains(CGPoint(x: a[0] + (p[0] - a[0]) * t, y: a[1] + (p[1] - a[1]) * t)),
                    "Pattern crosses a transparent pixel")
            }
        }
        previous = p
    }
}
checkMask(patterned, alphaMask)
for name in StudioPatterns.names where name != "Outline" && name != "Custom SVG" {
    recipe.pattern = name
    recipe.spacing = 8
    recipe.angle = 27
    let baked = try StudioPatterns.bake(recipe)
    checkMask(baked, alphaMask)
}
recipe.pattern = "Directional lines"
recipe.angle = 90
let vertical = try StudioPatterns.bake(recipe)
for i in stride(from: 0, to: vertical.commands.count, by: 2) {
    assert(abs(vertical.commands[i].points[0][0] - vertical.commands[i + 1].points[0][0]) < 1e-8)
}
recipe.pattern = "Custom SVG"
recipe.customSVG = Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M0,0L10,10\"/></svg>".utf8)
recipe.customCommands = [
    CutCommand(type: "M", points: [[0, 0]]),
    CutCommand(type: "C", points: [[0, 0], [2, 0], [8, 10], [10, 10]]),
]
let custom = try StudioPatterns.bake(recipe)
checkMask(custom, alphaMask)
var patternDocument = StudioDocument()
patternDocument.artworks = [custom]
patternDocument.cutPasses = 2
let saved = try JSONEncoder().encode(patternDocument)
let reloaded = try JSONDecoder().decode(StudioDocument.self, from: saved).validated()
assert(reloaded == patternDocument)
let rebaked = try StudioPatterns.bake(reloaded.artworks[0].recipe!)
assert(rebaked.commands == custom.commands)
recipe.pattern = "Outline"
recipe.customSVG = nil
recipe.customCommands = nil
let alphaOutline = try StudioPatterns.bake(recipe)
assert(alphaOutline.commands.filter { $0.type == "M" }.count >= 2)
recipe.mask = "Dark pixels"
do {
    _ = try StudioPatterns.bake(recipe)
    assertionFailure("White silhouette accepted as dark")
} catch {}
recipe.spacing = .nan
do {
    try recipe.validate()
    assertionFailure("Invalid pattern spacing accepted")
} catch {}
let recovery = RecoveryState(document: patternDocument, filePath: "/example/Artwork.cutter", dirty: false)
let restored = try JSONDecoder().decode(RecoveryState.self, from: JSONEncoder().encode(recovery))
assert(restored.document == patternDocument && restored.filePath == recovery.filePath && !restored.dirty)
let demoEncoder = JSONEncoder()
demoEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try demoEncoder.encode(patternDocument).write(to: URL(fileURLWithPath: "build/Pattern-Demo.cutter"))
try (alphaData as Data).write(to: URL(fileURLWithPath: "build/Transparent-Ring.png"))
print(
    "PASS: all pattern presets, exact alpha-hole clipping, angle, custom cubic tile, editable embedded-image .cutter roundtrip and recovery state"
)

var asymmetricBytes = [UInt8](repeating: 0, count: 32 * 32 * 4)
for y in 0..<8 { for x in 0..<16 { for c in 0..<4 { asymmetricBytes[(y * 32 + x) * 4 + c] = 255 } } }
let asymmetricProvider = CGDataProvider(data: Data(asymmetricBytes) as CFData)!
let asymmetricImage = CGImage(
    width: 32, height: 32, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 128,
    space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: asymmetricProvider,
    decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
let asymmetricData = NSMutableData()
let asymmetricDestination = CGImageDestinationCreateWithData(
    asymmetricData, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(asymmetricDestination, asymmetricImage, nil)
assert(CGImageDestinationFinalize(asymmetricDestination))
var asymmetricRecipe = RasterRecipe(
    source: asymmetricData as Data, sourceName: "Asymmetric.png", threshold: 0.5, inverted: false, width: 32,
    detail: 0.001)
let asymmetricMask = try RasterMask(recipe: asymmetricRecipe)
assert(asymmetricMask.contains(CGPoint(x: 4, y: 4)) && !asymmetricMask.contains(CGPoint(x: 4, y: 28)))
var invalidPasses = patternDocument
invalidPasses.cutPasses = 6
do {
    _ = try invalidPasses.validated()
    assertionFailure("Six passes accepted")
} catch {}
print("PASS: raster orientation and saved cut-pass bounds")

var compound = rectangle
compound.commands += rectangle.commands.map {
    CutCommand(type: $0.type, points: $0.points.map { [$0[0] + 40, $0[1]] })
}
compound.rotation = 27
compound.flipX = true
let parts = try compound.splitPaths()
assert(parts.count == 2 && parts.allSatisfy { $0.part == compound.name })
let splitPoints = parts.flatMap { $0.transformed }.flatMap(\.points)
let originalPoints = compound.transformed.flatMap(\.points)
assert(
    zip(splitPoints, originalPoints).allSatisfy { abs($0[0] - $1[0]) < 0.00001 && abs($0[1] - $1[1]) < 0.00001 })
let frame = selectionBounds([rectangle])!
let rotated = rotateArtworks([rectangle], degrees: 90, around: CGPoint(x: frame.midX, y: frame.midY))[0]
assert(abs(rotated.rotation - 90) < 1e-8 && abs(rotated.x - rectangle.x) < 1e-8)
let resized = resizeArtworks(
    [rectangle], from: frame, to: CGRect(x: 50, y: 60, width: frame.width * 2, height: frame.height * 2))[0]
assert(abs(resized.width - rectangle.width * 2) < 1e-8 && abs(resized.x - 50) < 1e-8)
var partDoc = StudioDocument()
var named = rectangle
named.part = "Front"
named.locked = true
partDoc.artworks = [named]
partDoc.matTemplate = MatTemplate.standard.name
let loadedParts = try JSONDecoder().decode(StudioDocument.self, from: JSONEncoder().encode(partDoc)).validated()
assert(loadedParts == partDoc && loadedParts.artworks[0].isLocked)
assert(MatTemplate.standard.valid && !MatTemplate(name: "Too wide", width: 350, height: 400).valid)
recipe = patterned.recipe!
recipe.pattern = "Custom SVG"
recipe.customCommands = [CutCommand(type: "M", points: [[0, 0]]), CutCommand(type: "L", points: [[10, 10]])]
recipe.placement = "Overlay"
recipe.patternScale = 0.75
recipe.offsetX = 3
let overlay = try StudioPatterns.bake(recipe)
checkMask(overlay, alphaMask)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let colorContext = CGContext(
    data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
colorContext.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 0, 0, 1])!)
colorContext.fill(CGRect(x: 4, y: 4, width: 28, height: 56))
colorContext.setFillColor(CGColor(colorSpace: colorSpace, components: [0, 0, 1, 1])!)
colorContext.fill(CGRect(x: 32, y: 4, width: 28, height: 56))
colorContext.clear(CGRect(x: 24, y: 24, width: 16, height: 16))
let colorData = NSMutableData()
let colorDestination = CGImageDestinationCreateWithData(colorData, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(colorDestination, colorContext.makeImage()!, nil)
assert(CGImageDestinationFinalize(colorDestination))
let colorRecipe = RasterRecipe(
    source: colorData as Data, sourceName: "Two Colors.png", threshold: 0.5, inverted: false, width: 64,
    detail: 0.001)
let separated = try StudioColors.separate(colorRecipe, count: 4)
assert(
    separated.0.count == 2 && Set(separated.1) == Set(["#FF0000", "#0000FF"]), "Unexpected palette: \(separated.1)"
)
for item in separated.0 {
    assert(item.fillColor != nil && item.recipe?.palette?.count == 2)
    assert(item.commands.filter { $0.type == "M" }.count >= 1)
}
var colorDoc = StudioDocument()
colorDoc.artworks = separated.0
let layeredSVG = try colorDoc.svg()
assert(layeredSVG.contains("inkscape:groupmode=\"layer\"") && layeredSVG.contains("fill=\"#FF0000\""))
let silhouette = try StudioColors.svgMask(rectangle.commands)
var silhouetteRecipe = colorRecipe
silhouetteRecipe.source = silhouette
silhouetteRecipe.pattern = "Stars"
let svgPattern = try StudioPatterns.bake(silhouetteRecipe)
assert(svgPattern.commands.count > 10)
try (colorData as Data).write(to: URL(fileURLWithPath: "build/Two-Colors.png"))
print(
    "PASS: parts/locks, split-path placement, shared resize/rotation, mat templates, custom overlay, exact flat-color layers and SVG-to-pattern"
)

for item in separated.0 {
    let path = outlinePath(item.commands)
    path.windingRule = .evenOdd
    assert(!path.contains(CGPoint(x: 32, y: 32)), "Color layer filled a transparent hole")
    let x = item.fillColor == "#FF0000" ? 12.0 : 48.0
    assert(path.contains(CGPoint(x: x, y: 12)), "Color layer lost its own region")
    assert(!path.contains(CGPoint(x: 64 - x, y: 12)), "Color regions overlap")
}
let legacy = try JSONDecoder().decode(
    StudioDocument.self, from: Data(contentsOf: URL(fileURLWithPath: "Examples/Cut-and-Draw.cutter"))
).validated()
assert(legacy.artworks.count == 3 && legacy.artworks.allSatisfy { !$0.isLocked && $0.part == nil })
let corner = [
    CutCommand(type: "M", points: [[0, 0]]), CutCommand(type: "L", points: [[32, 0]]),
    CutCommand(type: "L", points: [[0, 64]]), CutCommand(type: "L", points: [[0, 0]]),
]
var cornerRecipe = colorRecipe
cornerRecipe.source = try StudioColors.svgMask(corner)
cornerRecipe.width = 32
let cornerMask = try RasterMask(recipe: cornerRecipe)
assert(
    cornerMask.contains(CGPoint(x: 4, y: 4)) && !cornerMask.contains(CGPoint(x: 28, y: 60)),
    "SVG silhouette was flipped")
var scaledRecipe = patterned.recipe!
scaledRecipe.pattern = "Stars"
scaledRecipe.spacing = 10
scaledRecipe.patternScale = 0.5
let smallStars = try StudioPatterns.bake(scaledRecipe)
scaledRecipe.patternScale = 1.5
let largeStars = try StudioPatterns.bake(scaledRecipe)
assert(largeStars.commands != smallStars.commands)
print(
    "PASS: color layer holes/non-overlap, legacy project compatibility, SVG silhouette orientation and pattern size adjustment"
)

do {
    func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [CutCommand] {
        commands(from: CGPath(rect: CGRect(x: x, y: y, width: w, height: h), transform: nil))
    }
    var background = try Artwork(
        name: "Etch",
        commands: [
            CutCommand(type: "M", points: [[0, 5]]), CutCommand(type: "L", points: [[20, 5]]),
        ])
    background.recipe = RasterRecipe(
        source: Data([0]), sourceName: "mask", threshold: 0.5, inverted: false, width: 20, detail: 0.002)
    background.recipe?.pattern = "Directional lines"
    var cover = try Artwork(name: "Letters", commands: rect(4, 0, 12, 10) + rect(8, 2, 4, 6))
    cover.fillColor = "#ffffff"
    var doc = StudioDocument()
    cover.step = UUID()
    var other = ToolStep(name: "Foreground")
    other.id = cover.step!
    doc.steps.append(other)
    doc.artworks = [background, cover]
    let result = doc.drawingCommands(for: background)
    let xs = result.flatMap(\.points).map { Int($0[0].rounded()) }.sorted()
    precondition(xs == [0, 4, 8, 12, 16, 20], "Etch should resume in the letter hole: " + String(describing: xs))
    let single = try doc.svg(cutting: true, stepID: doc.steps[0].id, passes: 2)
    precondition(single.components(separatedBy: "M8.00000,5.00000").count == 3)
    doc.artworks.reverse()
    precondition(doc.drawingCommands(for: background) == background.transformed)
}

do {
    var doc = StudioDocument()
    doc.paper = PaperGuide(shape: "Oval", x: 0, y: 0, width: 100, height: 100)
    assert(doc.paper!.contains([50, 50]) && !doc.paper!.contains([1, 1]))
    doc.artworks = [
        try Artwork(
            name: "Outside oval",
            commands: [CutCommand(type: "M", points: [[1, 1]]), CutCommand(type: "L", points: [[50, 50]])])
    ]
    assert((try? doc.svg(cutting: true)) == nil)
    doc.paper!.shape = "Rectangle"
    let svg = try doc.svg(cutting: true)
    assert(svg.components(separatedBy: "<path ").count == 2)
    let restored = try JSONDecoder().decode(StudioDocument.self, from: JSONEncoder().encode(doc))
    assert(restored.paper == doc.paper)
    print("PASS: paper shape bounds, non-printing guide and saved placement")
}

do {
    let normal = try StudioImport.text("TRACK", family: "Helvetica", height: 25)
    let spaced = try StudioImport.text("TRACK", family: "Helvetica", height: 25, tracking: 0.2)
    assert(spaced.width > normal.width && abs(spaced.height - normal.height) < 0.001)
    assert(StudioDocument().grid == 25.4 && MatTemplate.builtins.allSatisfy(\.valid))
    print("PASS: font tracking, inch grid and Expression mat presets")
}

do {
    var doc = StudioDocument()
    doc.steps[0].tool = "Marker"
    func shape(_ rect: CGRect, _ color: String) throws -> Artwork {
        var item = try Artwork(name: color, commands: commands(from: CGPath(rect: rect, transform: nil)))
        item.fillColor = color
        return item
    }
    let thin = try shape(CGRect(x: 10, y: 12, width: 20, height: 0.45), "#222222")
    let narrow = try shape(CGRect(x: 10, y: 30, width: 20, height: 0.6), "#222222")
    doc.artworks = [narrow]
    let centerline = try doc.markerCommands(for: narrow)
    precondition(
        centerline.filter { $0.type == "M" }.count == 1, "Thin fill must use one centerline, not two outlines")
    let ys = centerline.flatMap(\.points).map { $0[1] }
    precondition(ys.max()! - ys.min()! <= 0.16, "Thin fill retraces both edges")
    let cover = try shape(CGRect(x: 18, y: 10, width: 4, height: 5), "#ffffff")
    doc.artworks = [thin, cover]
    let ink = try doc.markerCommands(for: thin)
    precondition(ink.filter { $0.type == "M" }.count == 2)
    precondition(ink.flatMap(\.points).allSatisfy { $0[0] < 18 || $0[0] > 22 })
    let white = try doc.markerCommands(for: cover)
    precondition(white.isEmpty)
    if let file = CommandLine.arguments.dropFirst().first {
        doc = try JSONDecoder().decode(StudioDocument.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
        for step in doc.steps {
            let svg = try doc.svg(cutting: true, stepID: step.id)
            print("Logo step", step.name, svg.utf8.count, "SVG bytes")
        }
    }
}

do {
    var base = try StudioImport.shape(ellipse: false)
    base.fillColor = "#123456"
    base.x = 17
    base.y = 23
    base.rotation = 25
    var recipe = RasterRecipe(
        source: try StudioColors.svgMask(base.commands), sourceName: "Effect", threshold: 0.5, inverted: false,
        width: base.width, detail: 0.002)
    recipe.pattern = "Directional lines"
    recipe.spacing = 3
    recipe.angle = 0
    let first = try base.applyingPattern(recipe)
    recipe.angle = 360
    let rotated = try first.applyingPattern(recipe)
    assert(first.patternBase == rotated.patternBase && first.recipe!.source == rotated.recipe!.source)
    assert(first.id == base.id && first.x == base.x && first.rotation == base.rotation)
    recipe.spacing = 1.5
    let dense = try rotated.applyingPattern(recipe)
    assert(dense.commands.count > first.commands.count)
    let disabled = try dense.applyingPattern(recipe, enabled: false)
    assert(disabled.commands == base.commands && disabled.fillColor == base.fillColor && !disabled.hasPattern)
    let encoded = try JSONEncoder().encode(dense)
    let restored = try JSONDecoder().decode(Artwork.self, from: encoded)
    assert(restored == dense)
    var document = StudioDocument()
    document.steps[0].tool = "Marker"
    var cover = try StudioImport.shape(ellipse: false)
    cover.width = 10
    cover.height = 100
    cover.x = 25
    cover.y = 0
    cover.fillColor = "#ffffff"
    document.artworks = [dense, cover]
    let exposed = document.drawingCommands(for: dense)
    assert(exposed != dense.transformed)
    recipe.lineWidth = 1.2
    let thick = try base.applyingPattern(recipe)
    document.artworks = [thick, cover]
    let strokes = try document.markerCommands(for: thick)
    assert(!strokes.isEmpty && strokes != document.drawingCommands(for: thick))
    recipe.pattern = "Custom SVG"
    recipe.customCommands = [CutCommand(type: "M", points: [[0, 0]]), CutCommand(type: "L", points: [[2, 2]])]
    recipe.tileSize = 8
    let tile = try base.applyingPattern(recipe)
    recipe.spacing = 50
    let sameTile = try base.applyingPattern(recipe)
    assert(tile.commands == sameTile.commands)
    recipe.tileSize = 16
    let largerTile = try base.applyingPattern(recipe)
    assert(largerTile.commands != tile.commands)
    print(
        "PASS: editable pattern source, density, rotation, disabled effect, roundtrip, occlusion, line width and SVG sizing"
    )
}

do {
    let mapped = try StudioColors.separate(colorRecipe, count: 4, valueBands: true)
    assert(mapped.0.count == 2)
    assert(mapped.0.allSatisfy { $0.recipe?.valueThresholds?.count == 3 && $0.recipe?.colorIndex != nil })
    for item in mapped.0 {
        assert(!outlinePath(item.commands).contains(CGPoint(x: 32, y: 32)))
    }
    let mapping = try StudioColors.valueMapping(colorRecipe, count: 2)
    assert(mapping.colors.count == 2 && mapping.thresholds.count == 1)
    assert(Set(mapping.colors) == Set(["#FF0000", "#0000FF"]))
    print("PASS: value bands average source colors and preserve transparency")
}

do {
    let width = 256
    let height = 32
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            for channel in 0..<3 { pixels[(y * width + x) * 4 + channel] = UInt8(x) }
        }
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    assert(CGImageDestinationFinalize(destination))
    var recipe = colorRecipe
    recipe.source = data as Data
    recipe.width = 100
    let four = try StudioColors.separate(recipe, count: 4, valueBands: true)
    assert(four.0.count == 4)
    let means = four.1.map { rgbComponents($0)[0] }
    assert(zip(means, [32.0, 96, 160, 224]).allSatisfy { abs($0 - $1) <= 2 })
    let eight = try StudioColors.separate(recipe, count: 8, valueBands: true)
    assert(eight.0.count == 8 && eight.1 != four.1)
    print("PASS: continuous-tone image becomes four or eight averaged value layers")
}
