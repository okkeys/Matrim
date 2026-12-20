import CoreGraphics
import Foundation

func readStudioFile(_ url: URL, limit: Int, label: String) throws -> Data {
    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
        throw StudioError.message("Choose a file")
    }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard try file.seekToEnd() <= UInt64(limit) else {
        throw StudioError.message("\(label): maximum \(limit / 1_000_000) MB")
    }
    try file.seek(toOffset: 0)
    let data = try file.read(upToCount: limit + 1) ?? Data()
    guard data.count <= limit else { throw StudioError.message("\(label): maximum \(limit / 1_000_000) MB") }
    return data
}

struct CutCommand: Codable, Equatable {
    var type: String
    var points: [[Double]]
}

struct ImportedJob: Decodable {
    var width_mm: Double
    var height_mm: Double
    var commands: [CutCommand]
}

struct ToolStep: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var tool = "Cutter"
    var color = "#222222"
    var enabled = true
}

struct RasterRecipe: Codable, Equatable {
    var source: Data
    var sourceName: String
    var threshold: Float
    var inverted: Bool
    var width: Double
    var detail: Float
    var mask = "Alpha silhouette"
    var pattern = "Outline"
    var spacing = 3.0
    var angle = 45.0
    var includeOutline = false
    var customName: String?
    var customSVG: Data?
    var customCommands: [CutCommand]?
    var palette: [String]?
    var colorTarget: String?
    var valueThresholds: [Double]?
    var colorIndex: Int?
    var silhouetteSVG: Data?
    var placement: String?
    var patternScale: Double?
    var lineWidth: Double?
    var tileSize: Double?
    var offsetX: Double?
    var offsetY: Double?

    func validate() throws {
        guard !source.isEmpty, source.count <= 20_000_000,
            threshold.isFinite, 0.01...0.99 ~= threshold,
            detail.isFinite, 0.0001...0.02 ~= detail,
            width.isFinite, 1...600 ~= width,
            spacing.isFinite, 0.5...100 ~= spacing,
            (lineWidth ?? 0.6).isFinite, 0.6...20 ~= (lineWidth ?? 0.6),
            (tileSize ?? 3).isFinite, 0.5...600 ~= (tileSize ?? 3),
            angle.isFinite, -360...360 ~= angle,
            ["Tile", "Overlay"].contains(placement ?? "Tile"),
            (patternScale ?? 1).isFinite, 0.1...5 ~= (patternScale ?? 1),
            (offsetX ?? 0).isFinite, (offsetY ?? 0).isFinite,
            abs(offsetX ?? 0) <= 1000, abs(offsetY ?? 0) <= 1000,
            ["Alpha silhouette", "Dark pixels", "Color layer"].contains(mask),
            StudioPatterns.names.contains(pattern),
            (silhouetteSVG?.count ?? 0) <= 5_000_000,
            (palette?.count ?? 0) <= 16,
            valueThresholds == nil
                || (valueThresholds!.count < 16
                    && valueThresholds!.allSatisfy { $0.isFinite && (0...255).contains($0) }
                    && valueThresholds! == valueThresholds!.sorted()),
            colorIndex == nil || (0..<16).contains(colorIndex!),
            (palette ?? []).allSatisfy({ $0.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil }),
            mask != "Color layer" || (colorTarget != nil && palette?.contains(colorTarget!) == true),
            (customSVG?.count ?? 0) <= 5_000_000, (customCommands?.count ?? 0) <= 10000
        else {
            throw StudioError.message("Invalid image style or oversized source")
        }
        if let customCommands { _ = try Artwork(name: "Pattern tile", commands: customCommands) }
    }
}

struct RecoveryState: Codable {
    var document: StudioDocument
    var filePath: String?
    var dirty: Bool
}

struct Lettering: Codable, Equatable {
    var text: String, face: String
    var height: Double, tracking: Double, stretch: Double
}

struct PatternBase: Codable, Equatable {
    var commands: [CutCommand]
    var width: Double
    var height: Double
    var fillColor: String?
    var opacity: Double?
}

struct Artwork: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var commands: [CutCommand]
    var intrinsicWidth: Double
    var intrinsicHeight: Double
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var rotation = 0.0
    var flipX = false
    var flipY = false
    var enabled = true
    var group: UUID?
    var step: UUID?
    var recipe: RasterRecipe?
    var patternBase: PatternBase?
    var patternEnabled: Bool?
    var part: String?
    var lettering: Lettering?
    var illustratorOpacity: Double?
    var fillColor: String?
    var explicitMarkerAssignment: Bool?
    var locked: Bool?
    var isLocked: Bool { locked == true }

    static func coordinateBounds(_ commands: [CutCommand]) throws -> CGRect {
        guard commands.first?.type == "M" else { throw StudioError.message("Vector path must start with a move") }
        var minX = Double.infinity
        var minY = Double.infinity
        var maxX = -Double.infinity
        var maxY = -Double.infinity
        for command in commands {
            let count = command.type == "C" ? 4 : (command.type == "M" || command.type == "L" ? 1 : 0)
            guard count > 0, command.points.count == count else {
                throw StudioError.message("Invalid vector command")
            }
            for point in command.points {
                guard point.count == 2, point.allSatisfy({ $0.isFinite && abs($0) <= 10000 }) else {
                    throw StudioError.message("Invalid vector coordinates")
                }
                minX = min(minX, point[0])
                maxX = max(maxX, point[0])
                minY = min(minY, point[1])
                maxY = max(maxY, point[1])
            }
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    init(name: String, commands: [CutCommand]) throws {
        let box = try Self.coordinateBounds(commands)
        self.name = name
        self.commands = commands.map {
            CutCommand(type: $0.type, points: $0.points.map { [$0[0] - box.minX, $0[1] - box.minY] })
        }
        intrinsicWidth = max(0.01, box.width)
        intrinsicHeight = max(0.01, box.height)
        width = intrinsicWidth
        height = intrinsicHeight
        x = box.minX
        y = box.minY
    }

    func point(_ p: [Double]) -> [Double] {
        let px = (p[0] / intrinsicWidth - 0.5) * width * (flipX ? -1 : 1)
        let py = (p[1] / intrinsicHeight - 0.5) * height * (flipY ? -1 : 1)
        let radians = rotation * .pi / 180
        return [
            x + width / 2 + px * cos(radians) - py * sin(radians),
            y + height / 2 + px * sin(radians) + py * cos(radians),
        ]
    }

    var transformed: [CutCommand] { commands.map { CutCommand(type: $0.type, points: $0.points.map(point)) } }
    var hasPattern: Bool { recipe?.pattern != nil && recipe?.pattern != "Outline" && patternEnabled != false }
    var patternStrokeWidth: Double { hasPattern ? (recipe?.lineWidth ?? 0.6) : 0.6 }
    var coveringPath: CGPath? {
        if let base = patternBase {
            let mapped = base.commands.map { command in
                CutCommand(
                    type: command.type,
                    points: command.points.map {
                        point([$0[0] * intrinsicWidth / base.width, $0[1] * intrinsicHeight / base.height])
                    })
            }
            return outlinePath(mapped).cgPath
        }
        return fillColor == nil ? nil : outlinePath(transformed).cgPath
    }

    var bounds: CGRect {
        let corners = [
            [0.0, 0.0], [intrinsicWidth, 0], [0, intrinsicHeight], [intrinsicWidth, intrinsicHeight],
        ].map(point)
        let xs = corners.map { $0[0] }
        let ys = corners.map { $0[1] }
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
}

struct PaperGuide: Codable, Equatable {
    var shape: String
    var x: Double, y: Double, width: Double, height: Double
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    func contains(_ p: [Double]) -> Bool {
        let dx = abs(p[0] - rect.midX) / (width / 2)
        let dy = abs(p[1] - rect.midY) / (height / 2)
        return shape == "Oval" ? dx * dx + dy * dy <= 1.000001 : max(dx, dy) <= 1.000001
    }
}

struct StudioDocument: Codable, Equatable {
    var version = 1
    var cutPasses: Int?
    var paper: PaperGuide?
    var matTemplate: String?
    var matWidth = 304.8
    var matHeight = 304.8
    var units = "mm"
    var grid = 25.4
    var snap = false
    var showGrid = true
    var steps = [ToolStep(name: "Step 1")]
    var artworks: [Artwork] = []

    func step(for item: Artwork) -> ToolStep? { steps.first { $0.id == item.step } ?? steps.first }

    func visibleCommands(for item: Artwork) -> [CutCommand] {
        guard item.hasPattern,
            let index = artworks.firstIndex(where: { $0.id == item.id })
        else { return item.commands }
        let itemBounds = item.bounds
        let foreground = artworks.dropFirst(index + 1).compactMap { cover -> CGPath? in
            guard cover.enabled, (cover.illustratorOpacity ?? 1) == 1,
                cover.fillColor != nil || cover.patternBase != nil, cover.bounds.intersects(itemBounds)
            else { return nil }
            return cover.coveringPath
        }
        guard !foreground.isEmpty else { return item.commands }
        let origin = item.point([0, 0])
        let right = item.point([1, 0])
        let down = item.point([0, 1])
        var inverse = CGAffineTransform(
            a: right[0] - origin[0], b: right[1] - origin[1],
            c: down[0] - origin[0], d: down[1] - origin[1],
            tx: origin[0], ty: origin[1]
        ).inverted()
        var lines = outlinePath(item.commands).cgPath
        for cover in foreground {
            if let mask = cover.copy(using: &inverse) {
                lines = lines.lineSubtracting(mask, using: .evenOdd)
            }
        }
        return commands(from: lines)
    }

    func drawingCommands(for item: Artwork) -> [CutCommand] {
        visibleCommands(for: item).map { CutCommand(type: $0.type, points: $0.points.map(item.point)) }
    }

    func isPaperMask(_ item: Artwork) -> Bool {
        item.explicitMarkerAssignment != true && item.fillColor?.lowercased() == "#ffffff"
            && step(for: item)?.tool == "Marker" && step(for: item)?.color.lowercased() != "#ffffff"
    }

    func markerCommands(for item: Artwork) throws -> [CutCommand] {
        if item.hasPattern, step(for: item)?.tool == "Marker", item.patternStrokeWidth > 0.6 {
            var area = outlinePath(drawingCommands(for: item)).cgPath.copy(
                strokingWithWidth: item.patternStrokeWidth, lineCap: .round, lineJoin: .round, miterLimit: 2
            ).normalized(using: .winding)
            if let mask = item.coveringPath { area = area.intersection(mask, using: .evenOdd) }
            if let index = artworks.firstIndex(where: { $0.id == item.id }) {
                for cover in artworks.dropFirst(index + 1)
                where cover.enabled && (cover.illustratorOpacity ?? 1) == 1 {
                    if let mask = cover.coveringPath { area = area.subtracting(mask, using: .evenOdd) }
                }
            }
            return try markerFill(area)
        }
        guard step(for: item)?.tool == "Marker", item.fillColor != nil else { return drawingCommands(for: item) }
        guard !isPaperMask(item), (item.illustratorOpacity ?? 1) > 0,
            let index = artworks.firstIndex(where: { $0.id == item.id })
        else { return [] }
        var area = outlinePath(item.transformed).cgPath.normalized(using: .evenOdd)
        let itemBounds = item.bounds
        for cover in artworks.dropFirst(index + 1)
        where cover.enabled && (cover.illustratorOpacity ?? 1) == 1
            && (cover.fillColor != nil || cover.patternBase != nil) && cover.bounds.intersects(itemBounds)
        {
            if let mask = cover.coveringPath { area = area.subtracting(mask, using: .evenOdd) }
        }
        return try markerFill(area)
    }

    func validated() throws -> StudioDocument {
        guard version == 1, 1...5 ~= (cutPasses ?? 1), [matWidth, matHeight, grid].allSatisfy(\.isFinite),
            10...304.8 ~= matWidth, 10...609.6 ~= matHeight, 0.1...100 ~= grid,
            ["mm", "in"].contains(units), artworks.count <= 1000,
            Set(artworks.map(\.id)).count == artworks.count,
            !steps.isEmpty, steps.count <= 100, Set(steps.map(\.id)).count == steps.count,
            steps.allSatisfy({
                ["Cutter", "Marker"].contains($0.tool)
                    && $0.color.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
            })
        else {
            throw StudioError.message("Unsupported project version or invalid mat settings")
        }
        if let paper {
            guard ["Rectangle", "Oval"].contains(paper.shape),
                [paper.x, paper.y, paper.width, paper.height].allSatisfy(\.isFinite),
                paper.width > 0, paper.height > 0, paper.x >= 0, paper.y >= 0,
                paper.rect.maxX <= matWidth + 0.001, paper.rect.maxY <= matHeight + 0.001
            else {
                throw StudioError.message("Paper dimensions and position must fit on the mat.")
            }
        }
        var totalCommands = 0
        var sourceBytes = 0
        for item in artworks {
            guard
                [
                    item.x, item.y, item.width, item.height, item.rotation, item.intrinsicWidth,
                    item.intrinsicHeight,
                ].allSatisfy(\.isFinite),
                item.step == nil || steps.contains(where: { $0.id == item.step }),
                (item.part?.count ?? 0) <= 100,
                0...1 ~= (item.illustratorOpacity ?? 1),
                item.fillColor == nil
                    || item.fillColor!.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil,
                item.recipe == nil || item.recipe!.source.count <= 20_000_000,
                item.width > 0, item.height > 0,
                0.01...10000 ~= item.intrinsicWidth, 0.01...10000 ~= item.intrinsicHeight,
                abs(item.rotation) <= 360,
                item.width <= 10000, item.height <= 10000, abs(item.x) <= 10000, abs(item.y) <= 10000
            else {
                throw StudioError.message("Invalid object dimensions")
            }
            if let recipe = item.recipe {
                try recipe.validate()
                sourceBytes +=
                    recipe.source.count + (recipe.customSVG?.count ?? 0) + (recipe.silhouetteSVG?.count ?? 0)
            }
            if let base = item.patternBase {
                guard base.width.isFinite, base.height.isFinite, base.width > 0, base.height > 0,
                    0.01...10000 ~= base.width, 0.01...10000 ~= base.height,
                    base.commands.count <= 100000
                else { throw StudioError.message("Invalid pattern source") }
                _ = try Artwork.coordinateBounds(base.commands)
                totalCommands += base.commands.count
            }
            _ = try Artwork.coordinateBounds(item.commands)
            totalCommands += item.commands.count
        }
        guard totalCommands <= 100000, sourceBytes <= 60_000_000 else {
            throw StudioError.message("Project exceeds 100,000 segments or 60 MB of source images")
        }
        return self
    }

    func svg(cutting: Bool = false, stepID: UUID? = nil, passes: Int = 1) throws -> String {
        _ = try validated()
        guard 1...5 ~= passes else { throw StudioError.message("Choose 1–5 cut passes") }
        let items =
            cutting
            ? steps.filter { $0.enabled && (stepID == nil || $0.id == stepID) }.flatMap { step in
                Array(
                    repeating: artworks.filter { $0.enabled && self.step(for: $0)?.id == step.id }, count: passes
                ).flatMap { $0 }
            }
            : artworks.filter {
                $0.enabled && step(for: $0)?.enabled == true && (stepID == nil || step(for: $0)?.id == stepID)
            }
        guard !items.isEmpty else { throw StudioError.message("Add some artwork first") }
        var paths: [String] = []
        var segmentCount = 0
        func number(_ value: Double) -> String {
            String(format: "%.5f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        for (index, item) in items.enumerated() {
            let commands = cutting ? try markerCommands(for: item) : drawingCommands(for: item)
            guard commands.contains(where: { $0.type != "M" }) else { continue }
            if cutting, let paper, commands.contains(where: { $0.points.contains(where: { !paper.contains($0) }) })
            {
                throw StudioError.message(
                    "\(item.name) extends outside the paper guide. Check paper placement or move the artwork.")
            }
            segmentCount += commands.count
            guard segmentCount <= 100000 else { throw StudioError.message("Job exceeds 100,000 segments") }
            if cutting
                && commands.flatMap(\.points).contains(where: {
                    $0[0] < -0.001 || $0[1] < -0.001 || $0[0] > matWidth + 0.001 || $0[1] > matHeight + 0.001
                })
            {
                throw StudioError.message(
                    "\(item.name) extends outside the mat. Move or resize it before cutting.")
            }
            let path = commands.map { command -> String in
                let points = command.type == "C" ? Array(command.points.dropFirst()) : command.points
                return command.type + points.map { number($0[0]) + "," + number($0[1]) }.joined(separator: " ")
            }.joined(separator: " ")
            let color = !cutting && item.illustratorOpacity != nil ? "none" : (step(for: item)?.color ?? "#222222")
            let fill = cutting ? "none" : (item.fillColor ?? "none")
            let title = item.name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(
                of: "\"", with: "&quot;"
            ).replacingOccurrences(of: "<", with: "&lt;")
            let opacity =
                !cutting ? item.illustratorOpacity.map { " fill-opacity=\"" + number($0) + "\"" } ?? "" : ""
            let passSuffix = passes > 1 ? "-" + String(index) : ""
            paths.append(
                "<g id=\"layer_\(item.id.uuidString)\(passSuffix)\" inkscape:groupmode=\"layer\" inkscape:label=\"\(title)\"><path d=\"\(path)\" fill=\"\(fill)\" fill-rule=\"evenodd\"\(opacity) stroke=\"\(color)\" stroke-width=\"\(number(item.patternStrokeWidth))\"/></g>"
            )
        }
        guard !paths.isEmpty else { throw StudioError.message("No exposed toolpaths in this step") }
        return
            "<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:inkscape=\"http://www.inkscape.org/namespaces/inkscape\" width=\"\(number(matWidth))mm\" height=\"\(number(matHeight))mm\" viewBox=\"0 0 \(number(matWidth)) \(number(matHeight))\">\n"
            + paths.joined(separator: "\n") + "\n</svg>\n"
    }
}

extension Artwork {
    func splitPaths(using visible: [CutCommand]? = nil) throws -> [Artwork] {
        var paths: [[CutCommand]] = []
        for command in visible ?? transformed {
            if command.type == "M" {
                paths.append([command])
            } else if !paths.isEmpty {
                paths[paths.count - 1].append(command)
            }
        }
        return try paths.filter { $0.count > 1 }.enumerated().map { index, path in
            var item = try Artwork(name: "\(name) \(index+1)", commands: path)
            item.part = part ?? name
            item.step = step
            item.enabled = enabled
            item.locked = locked
            return item
        }
    }
}

func selectionBounds(_ items: [Artwork]) -> CGRect? {
    guard let first = items.first else { return nil }
    return items.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
}

func rotateArtworks(_ items: [Artwork], degrees: Double, around center: CGPoint) -> [Artwork] {
    let radians = degrees * .pi / 180
    return items.map { old in
        var item = old
        let dx = old.x + old.width / 2 - center.x
        let dy = old.y + old.height / 2 - center.y
        item.x = center.x + dx * cos(radians) - dy * sin(radians) - old.width / 2
        item.y = center.y + dx * sin(radians) + dy * cos(radians) - old.height / 2
        item.rotation = (old.rotation + degrees).truncatingRemainder(dividingBy: 360)
        return item
    }
}

func resizeArtworks(_ items: [Artwork], from old: CGRect, to new: CGRect) -> [Artwork] {
    let sx = new.width / max(0.01, old.width)
    let sy = new.height / max(0.01, old.height)
    return items.map { original in
        var item = original
        let cx = new.minX + (original.x + original.width / 2 - old.minX) * sx
        let cy = new.minY + (original.y + original.height / 2 - old.minY) * sy
        item.width *= sx
        item.height *= sy
        item.x = cx - item.width / 2
        item.y = cy - item.height / 2
        return item
    }
}

enum StudioError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        if case .message(let text) = self { return text }
        return nil
    }
}

func commands(from path: CGPath, transform: CGAffineTransform = .identity) -> [CutCommand] {
    var result: [CutCommand] = []
    var start = CGPoint.zero
    var current = CGPoint.zero
    func pair(_ p: CGPoint) -> [Double] {
        let t = p.applying(transform)
        return [t.x, t.y]
    }
    path.applyWithBlock { pointer in
        let element = pointer.pointee
        switch element.type {
        case .moveToPoint:
            start = element.points[0]
            current = start
            result.append(CutCommand(type: "M", points: [pair(current)]))
        case .addLineToPoint:
            current = element.points[0]
            result.append(CutCommand(type: "L", points: [pair(current)]))
        case .addQuadCurveToPoint:
            let control = element.points[0]
            let end = element.points[1]
            let c1 = CGPoint(
                x: current.x + (control.x - current.x) * 2 / 3, y: current.y + (control.y - current.y) * 2 / 3)
            let c2 = CGPoint(x: end.x + (control.x - end.x) * 2 / 3, y: end.y + (control.y - end.y) * 2 / 3)
            result.append(CutCommand(type: "C", points: [pair(current), pair(c1), pair(c2), pair(end)]))
            current = end
        case .addCurveToPoint:
            result.append(
                CutCommand(
                    type: "C",
                    points: [
                        pair(current), pair(element.points[0]), pair(element.points[1]), pair(element.points[2]),
                    ]))
            current = element.points[2]
        case .closeSubpath:
            result.append(CutCommand(type: "L", points: [pair(start)]))
            current = start
        @unknown default: break
        }
    }
    return result
}

func modelSelfTest() throws {
    var item = try Artwork(
        name: "Square",
        commands: [
            CutCommand(type: "M", points: [[25.4, 25.4]]), CutCommand(type: "L", points: [[50.8, 25.4]]),
            CutCommand(type: "L", points: [[50.8, 50.8]]), CutCommand(type: "L", points: [[25.4, 50.8]]),
            CutCommand(type: "L", points: [[25.4, 25.4]]),
        ])
    assert(abs(item.width - 25.4) < 0.00001)
    assert(item.transformed[0].points[0].allSatisfy { abs($0 - 25.4) < 0.00001 })
    item.rotation = 90
    assert(abs(item.point([0, 0])[0] - 50.8) < 0.00001)
    item.flipX = true
    assert(abs(item.point([0, 0])[1] - 50.8) < 0.00001)
    var doc = StudioDocument()
    doc.artworks = [item]
    let encoded = try JSONEncoder().encode(doc)
    let decoded = try JSONDecoder().decode(StudioDocument.self, from: encoded).validated()
    assert(decoded == doc)
    let svg = try doc.svg(cutting: true)
    assert(svg.contains("<path"))
    let marker = ToolStep(name: "Blue pen", tool: "Marker", color: "#2255CC")
    doc.steps.append(marker)
    var pen = item
    pen.id = UUID()
    pen.step = marker.id
    doc.artworks.append(pen)
    let penSVG = try doc.svg(cutting: true, stepID: marker.id)
    assert(penSVG.components(separatedBy: "<path").count == 2 && penSVG.contains("#2255CC"))
    let cutterSVG = try doc.svg(cutting: true, stepID: doc.steps[0].id)
    assert(cutterSVG.components(separatedBy: "<path").count == 2 && !cutterSVG.contains("#2255CC"))
    doc.artworks[0].x = -100
    do {
        _ = try doc.svg(cutting: true)
        assertionFailure("Off-mat artwork accepted")
    } catch {}
    doc.matWidth = .nan
    do {
        _ = try doc.validated()
        assertionFailure("Non-finite mat accepted")
    } catch {}
    print(
        "PASS: object normalization, rotation, mirror, project roundtrip, SVG export, off-mat and non-finite rejection"
    )
}

struct MatTemplate: Codable {
    var name: String
    var width: Double
    var height: Double
    var grid: Double?
    static let standard = MatTemplate(name: "Cricut Expression · 12 × 12 in", width: 304.8, height: 304.8)
    static let builtins = [
        standard,
        MatTemplate(name: "Cricut Expression · 12 × 24 in", width: 304.8, height: 609.6),
        MatTemplate(name: "6 × 12 in", width: 152.4, height: 304.8),
    ]
    static var file: URL { PatternLibrary.url.deletingLastPathComponent().appendingPathComponent("Mats.json") }
    static func all() -> [MatTemplate] {
        guard let data = try? Data(contentsOf: file), data.count <= 100000,
            let templates = try? JSONDecoder().decode([MatTemplate].self, from: data)
        else { return builtins }
        return builtins + templates.filter { t in t.valid && !builtins.contains(where: { $0.name == t.name }) }
    }
    var valid: Bool {
        !name.isEmpty && name.count <= 100 && width.isFinite && height.isFinite && 10...304.8 ~= width
            && 10...609.6 ~= height && (0.1...100).contains(grid ?? 25.4)
    }
    static func save(_ template: MatTemplate) throws {
        guard template.valid, !builtins.contains(where: { $0.name == template.name }) else {
            throw StudioError.message("Mat: up to 304.8 × 609.6 mm")
        }
        var templates = all().filter { t in
            !builtins.contains(where: { $0.name == t.name }) && t.name != template.name
        }
        templates.append(template)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(templates).write(to: file, options: .atomic)
    }
}

private func markerFill(_ area: CGPath) throws -> [CutCommand] {
    let box = area.boundingBoxOfPath
    guard !box.isNull, box.width > 0, box.height > 0 else { return [] }
    let pitch = 0.15
    guard box.width <= 10000, box.height <= 10000 else {
        throw StudioError.message("Marker fill exceeds the working area")
    }
    let width = Int(ceil(box.width / pitch)) + 4
    let height = Int(ceil(box.height / pitch)) + 4
    guard width * height <= 10_000_000 else { throw StudioError.message("Marker fill exceeds the working area") }
    let ox = box.minX - 2 * pitch
    let oy = box.minY - 2 * pitch
    var pixels = [UInt8](repeating: 0, count: width * height)
    try pixels.withUnsafeMutableBytes { buffer in
        guard
            let ctx = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { throw StudioError.message("Cannot prepare marker fill") }
        ctx.setShouldAntialias(false)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1 / pitch, y: -1 / pitch)
        ctx.translateBy(x: -ox, y: -oy)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.addPath(area)
        ctx.fillPath(using: .evenOdd)
    }
    var paths = [CutCommand]()
    func point(_ i: Int) -> [Double] {
        [ox + (Double(i % width) + 0.5) * pitch, oy + (Double(i / width) + 0.5) * pitch]
    }
    var region = outlinePath(simplifyLines(commands(from: area), tolerance: 0.05)).cgPath.normalized(
        using: .evenOdd)
    let contours = CGMutablePath()
    for pass in 0..<700 {
        let inset = pass == 0 ? 0.225 : 0.45
        let edge = region.copy(strokingWithWidth: inset * 2, lineCap: .butt, lineJoin: .miter, miterLimit: 2)
        let next = region.subtracting(edge.normalized(using: .winding), using: .evenOdd)
        if next.isEmpty || next.boundingBoxOfPath.isNull { break }
        let broad = CGMutablePath()
        for component in next.componentsSeparated(using: .evenOdd) {
            let rim = component.copy(strokingWithWidth: 0.3, lineCap: .round, lineJoin: .round, miterLimit: 2)
                .normalized(using: .winding)
            if !component.subtracting(rim, using: .evenOdd).isEmpty { broad.addPath(component) }
        }
        let outline = simplifyLines(commands(from: broad), tolerance: 0.05)
        if !outline.contains(where: { $0.type != "M" }) { break }
        paths += outline
        guard paths.count <= 100000 else { throw StudioError.message("Fill is too complex") }
        contours.addPath(outlinePath(outline).cgPath)
        region = outlinePath(outline).cgPath.normalized(using: .evenOdd)
    }
    pixels.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(
            data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        ctx.setShouldAntialias(false)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1 / pitch, y: -1 / pitch)
        ctx.translateBy(x: -ox, y: -oy)

        ctx.setStrokeColor(gray: 0, alpha: 1)
        ctx.setLineWidth(0.6)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(contours)
        ctx.strokePath()
    }
    let around = [-width, -width + 1, 1, width + 1, width, width - 1, -1, -width - 1]
    var active = pixels.indices.filter { pixels[$0] != 0 }

    var changed = true
    while changed {
        changed = false
        for phase in 0...1 {
            var remove = [Int]()
            for i in active {
                let n = around.map { pixels[i + $0] != 0 }
                let count = n.filter { $0 }.count
                guard (2...6).contains(count), (0..<8).filter({ !n[$0] && n[($0 + 1) % 8] }).count == 1 else {
                    continue
                }
                let removable =
                    phase == 0
                    ? !(n[0] && n[2] && n[4]) && !(n[2] && n[4] && n[6])
                    : !(n[0] && n[2] && n[6]) && !(n[0] && n[4] && n[6])
                if removable { remove.append(i) }
            }
            if !remove.isEmpty {
                changed = true
                for i in remove { pixels[i] = 0 }
                active.removeAll { pixels[$0] == 0 }
            }
        }
    }
    for start in active where pixels[start] != 0 {
        var i = start
        paths.append(CutCommand(type: "M", points: [point(i)]))
        repeat {
            pixels[i] = 0
            guard let next = around.map({ i + $0 }).first(where: { pixels[$0] != 0 }) else {
                if i == start { paths.append(CutCommand(type: "L", points: [point(i)])) }
                break
            }
            i = next
            paths.append(CutCommand(type: "L", points: [point(i)]))
        } while true
    }
    return paths
}
func simplifyLines(_ commands: [CutCommand], tolerance: Double = 0.1) -> [CutCommand] {
    var output = [CutCommand]()
    var index = 0
    while index < commands.count {
        let command = commands[index]
        guard command.type == "L", let previous = output.last?.points.last else {
            output.append(command)
            index += 1
            continue
        }
        var points = [previous]
        while index < commands.count && commands[index].type == "L" {
            points.append(commands[index].points[0])
            index += 1
        }
        var keep: Set<Int> = [points.count - 1]
        var pending = [(0, points.count - 1)]
        while let (start, end) = pending.popLast() {
            if end - start <= 1 { continue }
            let a = points[start]
            let b = points[end]
            let dx = b[0] - a[0]
            let dy = b[1] - a[1]
            let length = dx * dx + dy * dy
            var largest = tolerance * tolerance
            var split: Int?
            for i in start + 1..<end {
                let p = points[i]
                let t = length == 0 ? 0 : max(0, min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / length))
                let distance = pow(p[0] - a[0] - t * dx, 2) + pow(p[1] - a[1] - t * dy, 2)
                if distance > largest {
                    largest = distance
                    split = i
                }
            }
            if let split {
                keep.insert(split)
                pending += [(start, split), (split, end)]
            }
        }
        output += keep.sorted().map { CutCommand(type: "L", points: [points[$0]]) }
    }
    return output
}
