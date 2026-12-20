import AppKit

func studioColor(_ hex: String) -> NSColor {
    let value = UInt32(hex.dropFirst(), radix: 16) ?? 0x222222
    return NSColor(
        srgbRed: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
        blue: Double(value & 255) / 255, alpha: 1)
}

protocol CanvasHost: AnyObject {
    var document: StudioDocument { get set }
    var selection: Set<UUID> { get set }
    var zoom: Double { get set }
    var proportional: Bool { get }
    var editingEnabled: Bool { get }
    var tool: String { get set }
    func beginEdit(_ name: String)
    func refresh()
    func deleteSelection()
}

func outlinePath(_ commands: [CutCommand], scale: Double = 1, margin: Double = 0) -> NSBezierPath {
    let path = NSBezierPath()
    func point(_ p: [Double]) -> CGPoint { CGPoint(x: p[0] * scale + margin, y: p[1] * scale + margin) }
    for command in commands {
        switch command.type {
        case "M": path.move(to: point(command.points[0]))
        case "L": path.line(to: point(command.points[0]))
        case "C":
            path.curve(
                to: point(command.points[3]), controlPoint1: point(command.points[1]),
                controlPoint2: point(command.points[2]))
        default: break
        }
    }
    return path
}

final class StudioCanvas: NSView {
    weak var host: CanvasHost?
    var scale: Double { 2 * (host?.zoom ?? 1) }
    let margin = 24.0
    var draggedPaper: PaperGuide?
    var dragStart = CGPoint.zero
    var original: [Artwork] = []
    var dragging = false
    var resizing = false
    var panning = false
    var panOrigin = CGPoint.zero
    var marquee: CGRect?
    var edited = false
    var rotating = false
    var resizeHandle: Int?
    var selectedOriginal: [Artwork] { original.filter { host?.selection.contains($0.id) == true && !$0.isLocked } }
    let fractions: [(Double, Double)] = [(0, 0), (0.5, 0), (1, 0), (1, 0.5), (1, 1), (0.5, 1), (0, 1), (0, 0.5)]
    func controls(_ items: [Artwork]) -> [CGPoint] {
        guard let bounds = selectionBounds(items) else { return [] }
        if items.count == 1, let item = items.first {
            let angle = item.rotation * .pi / 180
            let cx = item.x + item.width / 2
            let cy = item.y + item.height / 2
            return fractions.map { x, y in
                let dx = (x - 0.5) * item.width
                let dy = (y - 0.5) * item.height
                return CGPoint(
                    x: cx + dx * cos(angle) - dy * sin(angle), y: cy + dx * sin(angle) + dy * cos(angle))
            }
        }
        return fractions.map {
            CGPoint(x: bounds.minX + $0.0 * bounds.width, y: bounds.minY + $0.1 * bounds.height)
        }
    }
    func rotationPoint(_ items: [Artwork]) -> CGPoint? {
        let points = controls(items)
        guard points.count == 8 else { return nil }
        let angle = (items.count == 1 ? items[0].rotation : 0) * .pi / 180
        return CGPoint(x: points[1].x + sin(angle) * 24 / scale, y: points[1].y - cos(angle) * 24 / scale)
    }
    override func resetCursorRects() {
        addCursorRect(
            bounds, cursor: host?.tool == "Hand" ? .openHand : (host?.tool == "Rotate" ? .crosshair : .arrow))
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func resizeCanvas() {
        guard let host else { return }
        frame.size = NSSize(
            width: host.document.matWidth * scale + margin * 2,
            height: host.document.matHeight * scale + margin * 2)
        needsDisplay = true
    }
    func rect(_ r: CGRect) -> CGRect {
        CGRect(
            x: r.minX * scale + margin, y: r.minY * scale + margin, width: r.width * scale,
            height: r.height * scale)
    }
    func location(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: (p.x - margin) / scale, y: (p.y - margin) / scale)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let host else { return }
        NSColor(calibratedWhite: 0.105, alpha: 1).setFill()
        bounds.fill()
        let doc = host.document
        let page = rect(CGRect(x: 0, y: 0, width: doc.matWidth, height: doc.matHeight))
        (doc.paper == nil ? NSColor.white : NSColor(calibratedWhite: 0.72, alpha: 1)).setFill()
        page.fill()
        if let paper = doc.paper {
            let frame = rect(paper.rect)
            let border = paper.shape == "Oval" ? NSBezierPath(ovalIn: frame) : NSBezierPath(rect: frame)
            NSColor.white.setFill()
            border.fill()
            NSColor.systemBlue.setStroke()
            border.lineWidth = 1.5
            border.stroke()
            let size = String(format: "%.2f × %.2f in", paper.width / 25.4, paper.height / 25.4)
            (size as NSString).draw(
                at: CGPoint(x: frame.minX + 3, y: frame.minY + 2),
                withAttributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.darkGray])
        }
        if doc.showGrid {
            let grid = NSBezierPath()
            let step = doc.grid
            if step * scale >= 4 {
                var x = 0.0
                while x <= doc.matWidth {
                    grid.move(to: CGPoint(x: x * scale + margin, y: margin))
                    grid.line(to: CGPoint(x: x * scale + margin, y: page.maxY))
                    x += step
                }
                var y = 0.0
                while y <= doc.matHeight {
                    grid.move(to: CGPoint(x: margin, y: y * scale + margin))
                    grid.line(to: CGPoint(x: page.maxX, y: y * scale + margin))
                    y += step
                }
                NSColor.lightGray.withAlphaComponent(0.3).setStroke()
                grid.lineWidth = 0.5
                grid.stroke()
            }
        }
        if doc.showGrid {
            let marks = NSBezierPath()
            for axis in 0...1 {
                let length = axis == 0 ? doc.matWidth : doc.matHeight
                for inch in 1...max(1, Int((length + 0.001) / 25.4)) where Double(inch) * 25.4 <= length + 0.001 {
                    let pos = margin + Double(inch) * 25.4 * scale
                    marks.move(to: axis == 0 ? CGPoint(x: pos, y: margin) : CGPoint(x: margin, y: pos))
                    marks.line(to: axis == 0 ? CGPoint(x: pos, y: page.maxY) : CGPoint(x: page.maxX, y: pos))
                    ("\(inch)″" as NSString).draw(
                        at: axis == 0 ? CGPoint(x: pos - 8, y: 2) : CGPoint(x: 1, y: pos - 6),
                        withAttributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.lightGray])
                }
            }
            NSColor.gray.withAlphaComponent(0.55).setStroke()
            marks.stroke()
        }
        if host.tool == "Paper", let paper = doc.paper {
            let r = rect(paper.rect)
            NSColor.systemBlue.setFill()
            CGRect(x: r.maxX - 5, y: r.maxY - 5, width: 10, height: 10).fill()
        }
        NSColor.gray.setStroke()
        NSBezierPath(rect: page).stroke()
        let ruler = NSString(string: doc.units == "in" ? "in" : "mm")
        ruler.draw(
            at: CGPoint(x: 4, y: 3),
            withAttributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])
        for item in doc.artworks where item.enabled {
            let path = outlinePath(doc.drawingCommands(for: item), scale: scale, margin: margin)
            let inside = CGRect(x: 0, y: 0, width: doc.matWidth, height: doc.matHeight).insetBy(
                dx: -0.001, dy: -0.001
            ).contains(item.bounds)
            let included = item.enabled && doc.step(for: item)?.enabled == true
            (!included
                ? NSColor.lightGray
                : (inside ? studioColor(doc.step(for: item)?.color ?? "#222222") : NSColor.systemRed)).setStroke()
            path.lineWidth =
                item.hasPattern ? item.patternStrokeWidth * scale : (host.selection.contains(item.id) ? 1.6 : 1.1)
            if !included { path.setLineDash([4, 4], count: 2, phase: 0) }
            if let fill = item.fillColor {
                studioColor(fill).withAlphaComponent(item.illustratorOpacity ?? 1).setFill()
                path.windingRule = .evenOdd
                path.fill()
            }
            if item.illustratorOpacity == nil || !inside || !included { path.stroke() }
        }
        let selected = doc.artworks.filter { host.selection.contains($0.id) && !$0.isLocked && $0.enabled }
        let handles = controls(selected)
        if handles.count == 8 {
            NSColor.systemCyan.setStroke()
            let border = NSBezierPath()
            for (index, p) in handles.enumerated() {
                let point = CGPoint(x: p.x * scale + margin, y: p.y * scale + margin)
                if index == 0 { border.move(to: point) } else { border.line(to: point) }
            }
            border.close()
            border.lineWidth = 1
            border.stroke()
            for p in handles {
                let r = CGRect(x: p.x * scale + margin - 3, y: p.y * scale + margin - 3, width: 6, height: 6)
                NSColor.white.setFill()
                r.fill()
                NSColor.systemCyan.setStroke()
                NSBezierPath(rect: r).stroke()
            }
            if let p = rotationPoint(selected) {
                let r = CGRect(x: p.x * scale + margin - 4, y: p.y * scale + margin - 4, width: 8, height: 8)
                let line = NSBezierPath()
                line.move(to: CGPoint(x: handles[1].x * scale + margin, y: handles[1].y * scale + margin))
                line.line(to: CGPoint(x: r.midX, y: r.midY))
                line.stroke()
                NSColor.systemCyan.setFill()
                NSBezierPath(ovalIn: r).fill()
            }
        }
        if let marquee {
            let box = rect(marquee)
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.12).setFill()
            box.fill()
            NSColor.selectedContentBackgroundColor.setStroke()
            NSBezierPath(rect: box).stroke()
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard let host, host.editingEnabled else { return }
        window?.makeFirstResponder(self)
        dragStart = location(event)
        original = host.document.artworks
        edited = false
        dragging = false
        resizing = false
        rotating = false
        resizeHandle = nil
        panning = event.modifierFlags.contains(.option) || host.tool == "Hand"
        if panning {
            panOrigin = enclosingScrollView?.contentView.bounds.origin ?? .zero
            return
        }
        draggedPaper = nil
        if host.tool == "Paper" {
            guard let paper = host.document.paper else { return }
            resizing = hypot(paper.rect.maxX - dragStart.x, paper.rect.maxY - dragStart.y) * scale < 12
            if resizing || paper.contains([dragStart.x, dragStart.y]) { draggedPaper = paper }
            return
        }
        if let p = rotationPoint(selectedOriginal), hypot(p.x - dragStart.x, p.y - dragStart.y) * scale < 10 {
            rotating = true
            return
        }
        if let index = controls(selectedOriginal).firstIndex(where: {
            hypot($0.x - dragStart.x, $0.y - dragStart.y) * scale < 8
        }) {
            resizing = true
            resizeHandle = index
            return
        }
        if let hit = original.reversed().first(where: {
            $0.enabled && !$0.isLocked && $0.bounds.insetBy(dx: -3 / scale, dy: -3 / scale).contains(dragStart)
        }) {
            let ids = Set(
                original.filter { $0.id == hit.id || (hit.group != nil && $0.group == hit.group) }.map(\.id))
            if event.modifierFlags.contains(.shift) {
                if host.selection.isSuperset(of: ids) {
                    host.selection.subtract(ids)
                } else {
                    host.selection.formUnion(ids)
                }
            } else if !host.selection.contains(hit.id) {
                host.selection = ids
            }
            if host.tool == "Rotate" { rotating = true } else { dragging = true }
        } else {
            if !event.modifierFlags.contains(.shift) { host.selection = [] }
            marquee = CGRect(origin: dragStart, size: .zero)
        }
        host.refresh()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let host, host.editingEnabled else { return }
        let point = location(event)
        if panning, let scroll = enclosingScrollView {
            scroll.contentView.scroll(
                to: CGPoint(
                    x: panOrigin.x - (point.x - dragStart.x) * scale,
                    y: panOrigin.y - (point.y - dragStart.y) * scale))
            scroll.reflectScrolledClipView(scroll.contentView)
            return
        }
        if host.tool == "Paper" {
            guard var paper = draggedPaper else { return }
            if !edited {
                host.beginEdit("Adjust paper")
                edited = true
            }
            let dx = point.x - dragStart.x
            let dy = point.y - dragStart.y
            if resizing {
                paper.width = max(0.1, min(host.document.matWidth - paper.x, paper.width + dx))
                paper.height = max(0.1, min(host.document.matHeight - paper.y, paper.height + dy))
            } else {
                paper.x = max(0, min(host.document.matWidth - paper.width, paper.x + dx))
                paper.y = max(0, min(host.document.matHeight - paper.height, paper.y + dy))
            }
            host.document.paper = paper
            host.refresh()
            return
        }
        if dragging || resizing || rotating {
            let items = selectedOriginal
            guard let box = selectionBounds(items) else { return }
            if !edited {
                host.beginEdit(rotating ? "Rotate" : (resizing ? "Resize" : "Move"))
                edited = true
            }
            var changes = items
            if rotating {
                let center = CGPoint(x: box.midX, y: box.midY)
                var degrees =
                    (atan2(point.y - center.y, point.x - center.x)
                        - atan2(dragStart.y - center.y, dragStart.x - center.x)) * 180 / .pi
                if event.modifierFlags.contains(.shift) || host.document.snap {
                    degrees = (degrees / 15).rounded() * 15
                }
                changes = rotateArtworks(items, degrees: degrees, around: center)
            } else if resizing, let handle = resizeHandle {
                let frame =
                    items.count == 1
                    ? CGRect(x: items[0].x, y: items[0].y, width: items[0].width, height: items[0].height) : box
                let angle = (items.count == 1 ? items[0].rotation : 0) * .pi / 180
                let dx = point.x - dragStart.x
                let dy = point.y - dragStart.y
                var lx = dx * cos(angle) + dy * sin(angle)
                var ly = -dx * sin(angle) + dy * cos(angle)
                if host.document.snap {
                    lx = (lx / host.document.grid).rounded() * host.document.grid
                    ly = (ly / host.document.grid).rounded() * host.document.grid
                }
                let (hx, hy) = fractions[handle]
                var w = max(0.1, frame.width + (hx == 0 ? -lx : (hx == 1 ? lx : 0)))
                var h = max(0.1, frame.height + (hy == 0 ? -ly : (hy == 1 ? ly : 0)))
                if host.proportional || event.modifierFlags.contains(.shift) || items.count > 1 {
                    if hx == 0.5 { w = h * frame.width / frame.height } else { h = w * frame.height / frame.width }
                }
                w = min(10000, w)
                h = min(10000, h)
                let nx = hx == 0 ? frame.maxX - w : (hx == 0.5 ? frame.midX - w / 2 : frame.minX)
                let ny = hy == 0 ? frame.maxY - h : (hy == 0.5 ? frame.midY - h / 2 : frame.minY)
                if items.count == 1 {
                    var item = items[0]
                    let cx = nx + w / 2 - frame.midX
                    let cy = ny + h / 2 - frame.midY
                    item.x = frame.midX + cx * cos(angle) - cy * sin(angle) - w / 2
                    item.y = frame.midY + cx * sin(angle) + cy * cos(angle) - h / 2
                    item.width = w
                    item.height = h
                    changes = [item]
                } else {
                    changes = resizeArtworks(items, from: box, to: CGRect(x: nx, y: ny, width: w, height: h))
                }
            } else {
                var dx = point.x - dragStart.x
                var dy = point.y - dragStart.y
                if host.document.snap {
                    dx = ((box.minX + dx) / host.document.grid).rounded() * host.document.grid - box.minX
                    dy = ((box.minY + dy) / host.document.grid).rounded() * host.document.grid - box.minY
                }
                changes = items.map { old in
                    var item = old
                    item.x += dx
                    item.y += dy
                    return item
                }
            }
            for item in changes {
                if let index = host.document.artworks.firstIndex(where: { $0.id == item.id }) {
                    host.document.artworks[index] = item
                }
            }
        } else {
            marquee = CGRect(
                x: min(dragStart.x, point.x), y: min(dragStart.y, point.y), width: abs(point.x - dragStart.x),
                height: abs(point.y - dragStart.y))
        }
        host.refresh()
    }
    override func mouseUp(with event: NSEvent) {
        guard let host else { return }
        if let marquee {
            let matches = host.document.artworks.filter {
                !$0.isLocked && $0.enabled && marquee.intersects($0.bounds)
            }
            host.selection.formUnion(matches.map(\.id))
            for item in matches where item.group != nil {
                host.selection.formUnion(host.document.artworks.filter { $0.group == item.group }.map(\.id))
            }
        }
        draggedPaper = nil
        marquee = nil
        dragging = false
        resizing = false
        panning = false
        rotating = false
        resizeHandle = nil
        host.refresh()
    }
    override func keyDown(with event: NSEvent) {
        guard let host, host.editingEnabled else { return }
        if !event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(),
            ["v", "h", "r"].contains(key)
        {
            host.tool = key == "v" ? "Move" : (key == "h" ? "Hand" : "Rotate")
            host.refresh()
            window?.invalidateCursorRects(for: self)
            return
        }
        if event.keyCode == 53 {
            host.selection = []
            host.tool = "Move"
            host.refresh()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            host.deleteSelection()
            return
        }
        let amount = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        let vector: (Double, Double)
        switch event.keyCode {
        case 123: vector = (-amount, 0)
        case 124: vector = (amount, 0)
        case 125: vector = (0, amount)
        case 126: vector = (0, -amount)
        default:
            super.keyDown(with: event)
            return
        }
        if !host.selection.isEmpty {
            host.beginEdit("Nudge")
            for i in host.document.artworks.indices
            where host.selection.contains(host.document.artworks[i].id) && !host.document.artworks[i].isLocked {
                host.document.artworks[i].x += vector.0
                host.document.artworks[i].y += vector.1
            }
            host.refresh()
        }
    }
}
