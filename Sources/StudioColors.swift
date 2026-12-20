import AppKit
import ImageIO
import UniformTypeIdentifiers

func rgbComponents(_ hex: String) -> [Double] {
    let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
    return [Double((value >> 16) & 255), Double((value >> 8) & 255), Double(value & 255)]
}
enum StudioColors {
    static func palette(_ recipe: RasterRecipe, count: Int) throws -> [String] {
        guard 2...16 ~= count else { throw StudioError.message("Choose 2–16 colors") }
        let mask = try RasterMask(recipe: recipe)
        var histogram: [Int: (Double, Double, Double, Int)] = [:]
        for index in stride(from: 0, to: mask.rgba.count, by: 4) {
            let alpha = Double(mask.rgba[index + 3]) / 255
            guard alpha >= Double(recipe.threshold) else { continue }
            let r = Double(mask.rgba[index]) / alpha
            let g = Double(mask.rgba[index + 1]) / alpha
            let b = Double(mask.rgba[index + 2]) / alpha
            let key = (min(31, Int(r) / 8) << 10) | (min(31, Int(g) / 8) << 5) | min(31, Int(b) / 8)
            let old = histogram[key] ?? (0, 0, 0, 0)
            histogram[key] = (old.0 + r, old.1 + g, old.2 + b, old.3 + 1)
        }
        guard !histogram.isEmpty else { throw StudioError.message("No opaque colors found") }
        let samples = histogram.keys.sorted().map { key -> ([Double], Int) in
            let value = histogram[key]!
            let count = Double(value.3)
            return ([value.0 / count, value.1 / count, value.2 / count], value.3)
        }
        func distance(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).reduce(0) { $0 + pow($1.0 - $1.1, 2) } }
        var centers = [samples.max { $0.1 < $1.1 }!.0]
        while centers.count < min(count, samples.count) {
            let candidate = samples.max { a, b in
                let da = centers.map { distance(a.0, $0) }.min()!
                let db = centers.map { distance(b.0, $0) }.min()!
                return da * Double(a.1) < db * Double(b.1)
            }!.0
            if centers.contains(candidate) { break }
            centers.append(candidate)
        }
        for _ in 0..<8 {
            var sums = centers.map { _ in [0.0, 0, 0] }
            var weights = centers.map { _ in 0.0 }
            for (point, weight) in samples {
                let index = centers.indices.min { distance(point, centers[$0]) < distance(point, centers[$1]) }!
                for component in 0..<3 { sums[index][component] += point[component] * Double(weight) }
                weights[index] += Double(weight)
            }
            for index in centers.indices where weights[index] > 0 {
                centers[index] = sums[index].map { $0 / weights[index] }
            }
        }
        return centers.map {
            String(
                format: "#%02X%02X%02X", Int(min(255, $0[0]).rounded()), Int(min(255, $0[1]).rounded()),
                Int(min(255, $0[2]).rounded()))
        }
    }
    static func valueMapping(_ recipe: RasterRecipe, count: Int) throws -> (colors: [String], thresholds: [Double])
    {
        guard 2...16 ~= count else { throw StudioError.message("Choose 2–16 value bands") }
        let mask = try RasterMask(recipe: recipe)
        var low = 255.0
        var high = 0.0
        func rgb(_ index: Int) -> [Double]? {
            let alpha = Double(mask.rgba[index + 3]) / 255
            guard alpha >= Double(recipe.threshold) else { return nil }
            return (0..<3).map { min(255, Double(mask.rgba[index + $0]) / alpha) }
        }
        func brightness(_ color: [Double]) -> Double { 0.2126 * color[0] + 0.7152 * color[1] + 0.0722 * color[2] }
        for index in stride(from: 0, to: mask.rgba.count, by: 4) {
            if let color = rgb(index) {
                let value = brightness(color)
                low = min(low, value)
                high = max(high, value)
            }
        }
        guard high >= low else { throw StudioError.message("No opaque colors found") }
        let thresholds =
            high - low < 0.001 ? [] : (1..<count).map { low + (high - low) * Double($0) / Double(count) }
        var sums = Array(repeating: [0.0, 0, 0], count: thresholds.count + 1)
        var weights = Array(repeating: 0, count: sums.count)
        for index in stride(from: 0, to: mask.rgba.count, by: 4) {
            guard let color = rgb(index) else { continue }
            let value = brightness(color)
            let band = thresholds.firstIndex(where: { value < $0 }) ?? thresholds.count
            for component in 0..<3 { sums[band][component] += color[component] }
            weights[band] += 1
        }
        let colors = sums.indices.map { band -> String in
            let fallback = low + (high - low) * (Double(band) + 0.5) / Double(sums.count)
            let color = sums[band].map { weights[band] == 0 ? fallback : $0 / Double(weights[band]) }
            return String(
                format: "#%02X%02X%02X", Int(color[0].rounded()), Int(color[1].rounded()), Int(color[2].rounded()))
        }
        return (colors, thresholds)
    }

    static func separate(_ recipe: RasterRecipe, count: Int, valueBands: Bool = false) throws -> (
        [Artwork], [String]
    ) {
        let mapping = valueBands ? try valueMapping(recipe, count: count) : nil
        let palette = try mapping?.colors ?? self.palette(recipe, count: count)
        var items: [Artwork] = []
        var colors: [String] = []
        for (index, color) in palette.enumerated() {
            var layer = recipe
            layer.mask = "Color layer"
            layer.pattern = "Outline"
            layer.palette = palette
            layer.colorTarget = color
            layer.valueThresholds = mapping?.thresholds
            layer.colorIndex = mapping == nil ? nil : index
            do {
                var item = try StudioPatterns.bake(layer)
                item.name = color
                item.fillColor = color
                item.part = URL(fileURLWithPath: recipe.sourceName).deletingPathExtension().lastPathComponent
                items.append(item)
                colors.append(color)
            } catch StudioError.message(let message)
                where message.contains("empty") || message.contains("No outlines")
            { continue }
        }
        guard !items.isEmpty else { throw StudioError.message("No color outlines found") }
        return (items, colors)
    }
    static func svgMask(_ commands: [CutCommand], evenOdd: Bool = true) throws -> Data {
        let item = try Artwork(name: "SVG silhouette", commands: commands)
        let scale = 1024 / max(item.intrinsicWidth, item.intrinsicHeight)
        let width = max(1, Int(ceil(item.intrinsicWidth * scale)))
        let height = max(1, Int(ceil(item.intrinsicHeight * scale)))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw StudioError.message("Could not prepare SVG silhouette") }
        let path = CGMutablePath()
        for command in item.commands {
            func point(_ index: Int) -> CGPoint {
                CGPoint(x: command.points[index][0] * scale, y: command.points[index][1] * scale)
            }
            switch command.type {
            case "M": path.move(to: point(0))
            case "L": path.addLine(to: point(0))
            case "C": path.addCurve(to: point(3), control1: point(1), control2: point(2))
            default: break
            }
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.drawPath(using: evenOdd ? .eoFill : .fill)
        let data = NSMutableData()
        guard let image = context.makeImage(),
            let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw StudioError.message("Could not rasterize SVG silhouette") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw StudioError.message("Could not encode SVG silhouette")
        }
        return data as Data
    }
}
