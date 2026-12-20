import AppKit
import ImageIO
import Vision

struct RasterMask {
    let columns: Int
    let rows: Int
    let width: Double
    let height: Double
    let pixels: [UInt8]
    let rgba: [UInt8]

    init(recipe: RasterRecipe) throws {
        guard recipe.source.count <= 20_000_000,
            let source = CGImageSourceCreateWithData(recipe.source as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = properties[kCGImagePropertyPixelWidth] as? Int,
            let h = properties[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0, w <= 30000, h <= 30000, Double(w) * Double(h) <= 100_000_000,
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2048,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ] as CFDictionary)
        else {
            throw StudioError.message("Choose an image up to 20 MB and 100 megapixels")
        }
        let columns = image.width
        let rows = image.height
        self.columns = columns
        self.rows = rows
        width = recipe.width
        height = width * Double(rows) / Double(columns)
        var rgba = [UInt8](repeating: 0, count: columns * rows * 4)
        let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: columns, height: rows, bitsPerComponent: 8,
                    bytesPerRow: columns * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        guard rendered else { throw StudioError.message("Could not read the image pixels") }
        self.rgba = rgba
        let palette = (recipe.palette ?? []).map(rgbComponents)
        pixels = stride(from: 0, to: rgba.count, by: 4).map { index in
            let alpha = Double(rgba[index + 3]) / 255
            guard alpha > 0.01 else { return 0 }
            if recipe.mask == "Color layer" {
                guard alpha >= Double(recipe.threshold), !palette.isEmpty else { return 0 }
                let r = Double(rgba[index]) / alpha
                let g = Double(rgba[index + 1]) / alpha
                let b = Double(rgba[index + 2]) / alpha
                if let thresholds = recipe.valueThresholds, let target = recipe.colorIndex {
                    let value = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    let band = thresholds.firstIndex(where: { value < $0 }) ?? thresholds.count
                    return band == target ? 1 : 0
                }
                var match = 0
                var distance = Double.infinity
                for (candidate, color) in palette.enumerated() {
                    let dr = r - color[0]
                    let dg = g - color[1]
                    let db = b - color[2]
                    let value = dr * dr + dg * dg + db * db
                    if value < distance {
                        match = candidate
                        distance = value
                    }
                }
                return recipe.palette![match] == recipe.colorTarget ? 1 : 0
            }
            if recipe.mask == "Alpha silhouette" { return alpha >= Double(recipe.threshold) ? 1 : 0 }
            let brightness =
                (0.2126 * Double(rgba[index]) + 0.7152 * Double(rgba[index + 1]) + 0.0722 * Double(rgba[index + 2]))
                / (255 * alpha)
            return
                (recipe.inverted ? brightness >= Double(recipe.threshold) : brightness < Double(recipe.threshold))
                ? 1 : 0
        }
    }

    func contains(_ p: CGPoint) -> Bool {
        let x = Int(floor(p.x / width * Double(columns)))
        let y = Int(floor(p.y / height * Double(rows)))
        return x >= 0 && x < columns && y >= 0 && y < rows && pixels[y * columns + x] != 0
    }

    func outline(detail: Float) throws -> [CutCommand] {

        let stride = columns + 2
        var data = [UInt8](repeating: 255, count: stride * (rows + 2))
        for y in 0..<rows {
            for x in 0..<columns { data[(y + 1) * stride + x + 1] = pixels[y * columns + x] == 0 ? 255 : 0 }
        }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        let image = CGImage(
            width: stride, height: rows + 2, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: stride,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let request = VNDetectContoursRequest()
        request.detectsDarkOnLight = true
        request.contrastAdjustment = 1
        request.maximumImageDimension = 4096
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let observation = request.results?.first, observation.contourCount > 0 else {
            throw StudioError.message("The selected mask is empty. Adjust its threshold or mask mode.")
        }
        let path = CGMutablePath()
        func add(_ contour: VNContour) throws {
            path.addPath(try contour.polygonApproximation(epsilon: detail).normalizedPath)
            for child in contour.childContours { try add(child) }
        }
        for contour in observation.topLevelContours { try add(contour) }
        let sx = width / Double(columns)
        let sy = height / Double(rows)
        return commands(
            from: path,
            transform: CGAffineTransform(
                a: Double(stride) * sx, b: 0, c: 0, d: -Double(rows + 2) * sy, tx: -sx, ty: Double(rows + 1) * sy)
        ).map {
            CutCommand(
                type: $0.type, points: $0.points.map { [min(width, max(0, $0[0])), min(height, max(0, $0[1]))] })
        }
    }
}

enum StudioPatterns {
    static let baseNames = [
        "Outline", "Directional lines", "Crosshatch", "Grid", "Dots", "Honeycomb", "Brick", "Chevron", "Waves",
        "Crosses", "Stars", "Scales", "Custom SVG",
    ]
    static let svgPresets: [PatternPreset] = {
        let url = Bundle.main.resourceURL?.appendingPathComponent("Patterns/Presets.json")
        let source =
            url.flatMap { try? Data(contentsOf: $0) }
            ?? (try? Data(contentsOf: URL(fileURLWithPath: "Patterns/Presets.json")))
        return source.flatMap { try? JSONDecoder().decode([PatternPreset].self, from: $0) } ?? []
    }()
    static var names: [String] { Array(baseNames.dropLast()) + svgPresets.map(\.name) + ["Custom SVG"] }
    static func bake(_ recipe: RasterRecipe) throws -> Artwork {
        try recipe.validate()
        let mask = try RasterMask(recipe: recipe)
        guard mask.pixels.contains(1) else { throw StudioError.message("The selected mask is empty") }
        var output: [CutCommand] = []
        var work = 0
        func line(_ a: CGPoint, _ b: CGPoint) throws {
            work += 1
            guard work <= 250000 else {
                throw StudioError.message("Pattern is too dense. Increase spacing or simplify the custom SVG.")
            }
            let dx = b.x - a.x
            let dy = b.y - a.y
            if abs(dx) + abs(dy) < 0.000001 { return }

            var low = 0.0
            var high = 1.0
            for (origin, delta, limit) in [(a.x, dx, mask.width), (a.y, dy, mask.height)] {
                if abs(delta) < 1e-10 {
                    if origin < 0 || origin > limit { return }
                } else {
                    let t1 = -origin / delta
                    let t2 = (limit - origin) / delta
                    low = max(low, min(t1, t2))
                    high = min(high, max(t1, t2))
                }
            }
            guard high > low else { return }
            var breaks = [low, high]
            let axes: [(Double, Double, Double, Int)] = [
                (Double(a.x), Double(dx), mask.width, mask.columns),
                (Double(a.y), Double(dy), mask.height, mask.rows),
            ]
            for (origin, delta, extent, count) in axes where abs(delta) > 1e-10 {
                let start = origin + delta * low
                let end = origin + delta * high
                let firstCell = floor(min(start, end) / extent * Double(count))
                let lastCell = ceil(max(start, end) / extent * Double(count))
                let first = max(1, Int(firstCell) + 1)
                let last = min(count - 1, Int(lastCell) - 1)
                if first <= last {
                    for cell in first...last {
                        let t = (Double(cell) * extent / Double(count) - origin) / delta
                        if t > low && t < high { breaks.append(t) }
                    }
                }
            }
            breaks.sort()
            work += breaks.count
            guard work <= 8_000_000 else {
                throw StudioError.message(
                    "Pattern needs too much geometry. Increase spacing or reduce image resolution.")
            }
            func point(_ t: Double) -> CGPoint { CGPoint(x: a.x + dx * t, y: a.y + dy * t) }
            var start: Double?
            for i in 0..<breaks.count - 1 {
                let t = breaks[i]
                let next = breaks[i + 1]
                if next - t < 1e-10 { continue }
                let inside = mask.contains(point((t + next) / 2))
                if inside && start == nil { start = t }
                if !inside, let began = start {
                    let p = point(began)
                    let q = point(t)
                    output += [
                        CutCommand(type: "M", points: [[p.x, p.y]]), CutCommand(type: "L", points: [[q.x, q.y]]),
                    ]
                    start = nil
                }
            }
            if let began = start {
                let p = point(began)
                let q = point(high)
                output += [
                    CutCommand(type: "M", points: [[p.x, p.y]]), CutCommand(type: "L", points: [[q.x, q.y]]),
                ]
            }
            guard output.count <= 100000 else {
                throw StudioError.message("Pattern exceeds 100,000 segments. Increase spacing.")
            }
        }
        if recipe.pattern == "Outline" || recipe.includeOutline {
            output = try mask.outline(detail: recipe.detail)
        }
        if recipe.pattern != "Outline" {
            let isSVG = recipe.pattern == "Custom SVG" || svgPresets.contains(where: { $0.name == recipe.pattern })
            let spacing =
                isSVG && recipe.tileSize != nil ? recipe.tileSize! * (recipe.patternScale ?? 1) : recipe.spacing
            let radius = hypot(mask.width, mask.height) / 2 + spacing * 2
            let angle = recipe.angle * .pi / 180
            let offsetX = recipe.offsetX ?? 0
            let offsetY = recipe.offsetY ?? 0
            func rotate(_ p: CGPoint) -> CGPoint {
                CGPoint(
                    x: mask.width / 2 + offsetX + p.x * cos(angle) - p.y * sin(angle),
                    y: mask.height / 2 + offsetY + p.x * sin(angle) + p.y * cos(angle))
            }
            func segment(_ a: CGPoint, _ b: CGPoint) throws { try line(rotate(a), rotate(b)) }
            func polyline(_ points: [CGPoint]) throws {
                for i in 1..<points.count { try segment(points[i - 1], points[i]) }
            }
            func polygon(_ center: CGPoint, _ radius: Double, _ sides: Int, _ star: Bool = false) throws {
                let count = star ? sides * 2 : sides
                let points = (0...count).map { i -> CGPoint in
                    let theta = Double(i) * 2 * .pi / Double(count) - .pi / 2
                    let r = star && i % 2 == 1 ? radius * 0.4 : radius
                    return CGPoint(x: center.x + r * cos(theta), y: center.y + r * sin(theta))
                }
                try polyline(points)
            }
            if ["Directional lines", "Crosshatch", "Grid"].contains(recipe.pattern) {
                for value in stride(from: -radius, through: radius, by: spacing * (recipe.patternScale ?? 1)) {
                    try segment(CGPoint(x: -radius, y: value), CGPoint(x: radius, y: value))
                    if recipe.pattern != "Directional lines" {
                        try segment(CGPoint(x: value, y: -radius), CGPoint(x: value, y: radius))
                    }
                }
            } else {
                let cells = recipe.placement == "Overlay" ? 1 : Int(ceil(2 * radius / spacing)) + 1
                guard cells * cells <= 100000 else {
                    throw StudioError.message("Pattern is too dense. Increase spacing.")
                }
                var tile: [CutCommand] = []
                if recipe.pattern == "Custom SVG" || svgPresets.contains(where: { $0.name == recipe.pattern }) {
                    guard
                        let custom = recipe.customCommands
                            ?? svgPresets.first(where: { $0.name == recipe.pattern })?.commands
                    else { throw StudioError.message("Choose a custom SVG tile first") }
                    let item = try Artwork(name: "Pattern", commands: custom)
                    let scale =
                        (recipe.placement == "Overlay"
                            ? (recipe.tileSize ?? mask.width) * (recipe.patternScale ?? 1)
                            : (recipe.tileSize == nil ? spacing * (recipe.patternScale ?? 1) : spacing))
                        / max(item.intrinsicWidth, item.intrinsicHeight)
                    tile = try flattened(item.commands, scale: scale)
                }
                if recipe.placement == "Overlay", !tile.isEmpty {
                    let points = tile.flatMap(\.points)
                    let cx = ((points.map { $0[0] }.min() ?? 0) + (points.map { $0[0] }.max() ?? 0)) / 2
                    let cy = ((points.map { $0[1] }.min() ?? 0) + (points.map { $0[1] }.max() ?? 0)) / 2
                    var previous: CGPoint?
                    for command in tile {
                        let p = CGPoint(x: command.points[0][0] - cx, y: command.points[0][1] - cy)
                        if command.type == "L", let previous { try segment(previous, p) }
                        previous = p
                    }
                } else {
                    for row in 0..<cells {
                        for col in 0..<cells {
                            let overlay = recipe.placement == "Overlay"
                            let x = overlay ? 0 : -radius + Double(col) * spacing
                            let y = overlay ? 0 : -radius + Double(row) * spacing
                            let p = CGPoint(x: x, y: y)
                            let size = (recipe.patternScale ?? 1) * (recipe.tileSize.map { $0 / spacing } ?? 1)
                            func cellPoint(_ q: CGPoint) -> CGPoint {
                                CGPoint(x: x + (q.x - x) * size, y: y + (q.y - y) * size)
                            }
                            func cellSegment(_ a: CGPoint, _ b: CGPoint) throws {
                                try segment(cellPoint(a), cellPoint(b))
                            }
                            func cellPolyline(_ points: [CGPoint]) throws { try polyline(points.map(cellPoint)) }
                            switch recipe.pattern {
                            case "Dots": try polygon(p, spacing * 0.12 * size, 12)
                            case "Crosses":
                                try cellSegment(
                                    CGPoint(x: x - spacing * 0.25, y: y), CGPoint(x: x + spacing * 0.25, y: y))
                                try cellSegment(
                                    CGPoint(x: x, y: y - spacing * 0.25), CGPoint(x: x, y: y + spacing * 0.25))
                            case "Stars": try polygon(p, spacing * 0.4 * size, 5, true)
                            case "Honeycomb":

                                let cx = overlay ? 0 : -radius + Double(col) * spacing * 1.5
                                let cy =
                                    overlay
                                    ? 0
                                    : -radius + Double(row) * spacing * sqrt(3)
                                        + (col % 2 == 0 ? 0 : spacing * sqrt(3) / 2)
                                for side in 0..<3 {
                                    let t = Double(side) * .pi / 3
                                    try cellSegment(
                                        CGPoint(x: cx + spacing * cos(t), y: cy + spacing * sin(t)),
                                        CGPoint(
                                            x: cx + spacing * cos(t + .pi / 3), y: cy + spacing * sin(t + .pi / 3))
                                    )
                                }
                            case "Brick":
                                let offset = row % 2 == 0 ? 0.0 : spacing / 2
                                try cellSegment(CGPoint(x: x, y: y), CGPoint(x: x + spacing, y: y))
                                try cellSegment(
                                    CGPoint(x: x + offset, y: y), CGPoint(x: x + offset, y: y + spacing))
                            case "Chevron":
                                try cellPolyline([
                                    p, CGPoint(x: x + spacing / 2, y: y + spacing / 2),
                                    CGPoint(x: x + spacing, y: y),
                                ])
                            case "Waves":
                                try cellPolyline(
                                    (0...16).map { i in
                                        let t = Double(i) / 16
                                        return CGPoint(x: x + t * spacing, y: y + sin(t * 2 * .pi) * spacing * 0.2)
                                    })
                            case "Scales":
                                try cellPolyline(
                                    (0...16).map { i in
                                        let t = Double(i) * .pi / 16
                                        return CGPoint(
                                            x: x + spacing / 2 + cos(t) * spacing / 2, y: y + sin(t) * spacing / 2)
                                    })
                            default:
                                var previous: CGPoint?
                                for command in tile {
                                    let point = CGPoint(x: x + command.points[0][0], y: y + command.points[0][1])
                                    if command.type == "L", let previous { try segment(previous, point) }
                                    previous = point
                                }
                            }
                        }
                    }
                }
            }
        }
        guard output.count <= 100000 else {
            throw StudioError.message("Pattern exceeds 100,000 segments. Increase spacing or simplification.")
        }
        guard output.contains(where: { $0.type != "M" }) else {
            throw StudioError.message("This pattern misses the silhouette. Reduce spacing or change angle.")
        }
        var item = try Artwork(
            name: URL(fileURLWithPath: recipe.sourceName).deletingPathExtension().lastPathComponent + ", "
                + recipe.pattern, commands: output)

        item.commands = output
        item.intrinsicWidth = mask.width
        item.intrinsicHeight = mask.height
        item.width = mask.width
        item.height = mask.height
        item.x = 10
        item.y = 10
        item.recipe = recipe
        return item
    }

    static func flattened(_ input: [CutCommand], scale: Double) throws -> [CutCommand] {
        _ = try Artwork(name: "Tile", commands: input)
        var result: [CutCommand] = []
        func point(_ p: [Double]) -> CGPoint { CGPoint(x: p[0] * scale, y: p[1] * scale) }
        func append(_ p: CGPoint, _ type: String = "L") {
            result.append(CutCommand(type: type, points: [[p.x, p.y]]))
        }
        func midpoint(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        func curve(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ depth: Int) {
            let error = max(
                hypot(b.x - (a.x * 2 + d.x) / 3, b.y - (a.y * 2 + d.y) / 3),
                hypot(c.x - (a.x + d.x * 2) / 3, c.y - (a.y + d.y * 2) / 3))
            if error < 0.05 || depth == 12 {
                append(d)
                return
            }
            let ab = midpoint(a, b)
            let bc = midpoint(b, c)
            let cd = midpoint(c, d)
            let abc = midpoint(ab, bc)
            let bcd = midpoint(bc, cd)
            let mid = midpoint(abc, bcd)
            curve(a, ab, abc, mid, depth + 1)
            curve(mid, bcd, cd, d, depth + 1)
        }
        for command in input {
            if command.type == "C" {
                curve(
                    point(command.points[0]), point(command.points[1]), point(command.points[2]),
                    point(command.points[3]), 0)
            } else {
                append(point(command.points[0]), command.type)
            }
            guard result.count <= 100000 else { throw StudioError.message("Custom SVG has too many segments") }
        }
        return result
    }
}

extension Artwork {
    func applyingPattern(_ recipe: RasterRecipe, enabled: Bool = true, originalFill: String? = nil) throws
        -> Artwork
    {
        var result = self
        if result.patternBase == nil {
            if hasPattern {
                var outline = self.recipe!
                outline.pattern = "Outline"
                let restored = try StudioPatterns.bake(outline)
                result.patternBase = PatternBase(
                    commands: restored.commands, width: restored.intrinsicWidth, height: restored.intrinsicHeight,
                    fillColor: self.recipe?.colorTarget ?? originalFill, opacity: nil)
            } else {
                result.patternBase = PatternBase(
                    commands: commands, width: intrinsicWidth, height: intrinsicHeight, fillColor: fillColor,
                    opacity: illustratorOpacity)
            }
        }
        result.recipe = recipe
        result.patternEnabled = enabled
        if enabled {
            let baked = try StudioPatterns.bake(recipe)
            result.commands = baked.commands
            result.intrinsicWidth = baked.intrinsicWidth
            result.intrinsicHeight = baked.intrinsicHeight
            result.fillColor = nil
            result.illustratorOpacity = nil
        } else if let base = result.patternBase {
            result.commands = base.commands
            result.intrinsicWidth = base.width
            result.intrinsicHeight = base.height
            result.fillColor = base.fillColor
            result.illustratorOpacity = base.opacity
        }
        return result
    }
}
