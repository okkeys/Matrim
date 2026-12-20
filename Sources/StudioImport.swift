import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import ImageIO
import Vision

enum StudioImport {
    static func trace(_ url: URL, threshold: Float, inverted: Bool, width: Double, detail: Float) throws -> Artwork
    {
        guard let input = CIImage(contentsOf: url), !input.extent.isEmpty,
            input.extent.width <= 30000, input.extent.height <= 30000,
            input.extent.width * input.extent.height <= 100_000_000
        else {
            throw StudioError.message("Choose an image up to 100 megapixels")
        }
        let gray = CIFilter.colorControls()
        gray.inputImage = input
        gray.saturation = 0
        let binary = CIFilter.colorThreshold()
        binary.inputImage = gray.outputImage
        binary.threshold = threshold
        guard let output = binary.outputImage,
            let image = CIContext().createCGImage(output, from: input.extent)
        else {
            throw StudioError.message("Could not prepare the image for tracing")
        }
        let request = VNDetectContoursRequest()
        request.detectsDarkOnLight = !inverted
        request.contrastAdjustment = 1
        request.maximumImageDimension = 2048
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let observation = request.results?.first, observation.contourCount > 0 else {
            throw StudioError.message("No outlines found. Adjust the threshold or invert the image.")
        }
        let combined = CGMutablePath()
        func add(_ contour: VNContour) throws {
            let simplified = try contour.polygonApproximation(epsilon: detail)
            combined.addPath(simplified.normalizedPath)
            for child in contour.childContours { try add(child) }
        }
        for contour in observation.topLevelContours { try add(contour) }
        let height = width * input.extent.height / input.extent.width
        let transform = CGAffineTransform(a: width, b: 0, c: 0, d: -height, tx: 0, ty: height)
        var item = try Artwork(
            name: url.deletingPathExtension().lastPathComponent + " (trace)",
            commands: commands(from: combined, transform: transform))
        item.x = 10
        item.y = 10
        return item
    }

    static func text(_ text: String, family: String, height: Double, tracking: Double = 0) throws -> Artwork {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StudioError.message("Enter text first")
        }
        let font = CTFontCreateWithName(family as CFString, 100, nil)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font, .kern: tracking * 100]))
        let path = CGMutablePath()
        for value in CTLineGetGlyphRuns(line) as NSArray {
            let run = value as! CTRun
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let runFont = (attributes[kCTFontAttributeName] as! CTFont)
            for (glyph, position) in zip(glyphs, positions) {
                if let outline = CTFontCreatePathForGlyph(runFont, glyph, nil) {
                    path.addPath(outline, transform: CGAffineTransform(translationX: position.x, y: position.y))
                }
            }
        }
        let bounds = path.boundingBoxOfPath
        guard !bounds.isEmpty else {
            throw StudioError.message("This font provides no cuttable outlines for that text")
        }
        let scale = height / bounds.height
        var item = try Artwork(
            name: text,
            commands: commands(
                from: path,
                transform: CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: 0, ty: bounds.maxY * scale)))
        item.x = 10
        item.y = 10
        return item
    }

    static func shape(ellipse: Bool) throws -> Artwork {
        let rect = CGRect(x: 10, y: 10, width: 25.4, height: 25.4)
        let path: CGPath = ellipse ? CGPath(ellipseIn: rect, transform: nil) : CGPath(rect: rect, transform: nil)
        return try Artwork(name: ellipse ? "Ellipse" : "Rectangle", commands: commands(from: path))
    }
}

final class TracePreview: NSView {
    var toolpaths: [(String, [CutCommand])]?
    var item: Artwork? { didSet { needsDisplay = true } }
    var document: StudioDocument? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        if let document {
            let scale = min((bounds.width - 24) / document.matWidth, (bounds.height - 24) / document.matHeight)
            NSColor.lightGray.setStroke()
            NSBezierPath(
                rect: CGRect(x: 12, y: 12, width: document.matWidth * scale, height: document.matHeight * scale)
            ).stroke()
            if let toolpaths {
                for (color, commands) in toolpaths {
                    studioColor(color).setStroke()
                    let path = outlinePath(commands, scale: scale, margin: 12)
                    path.lineWidth = 0.6 * scale
                    path.lineCapStyle = .round
                    path.stroke()
                }
                return
            }
            for item in document.artworks where item.enabled && document.step(for: item)?.enabled == true {
                studioColor(document.step(for: item)?.color ?? "#222222").setStroke()
                let path = outlinePath(document.drawingCommands(for: item), scale: scale, margin: 12)
                path.lineWidth = 1.2
                if let color = item.fillColor {
                    studioColor(color).withAlphaComponent(item.illustratorOpacity ?? 1).setFill()
                    path.windingRule = .evenOdd
                    path.fill()
                }
                if item.illustratorOpacity == nil { path.stroke() }
            }
            return
        }
        guard let item else { return }
        let scale = min((bounds.width - 24) / item.width, (bounds.height - 24) / item.height)
        let path = NSBezierPath()
        func point(_ p: [Double]) -> CGPoint { CGPoint(x: 12 + p[0] * scale, y: 12 + p[1] * scale) }
        for command in item.commands {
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
        NSColor.black.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

final class BandColorWell: NSColorWell { var band = 0 }
final class TraceStepper: NSStepper { weak var field: NSTextField? }
final class PatternTile: NSButton {
    var patternName = ""
    var preset: PatternPreset?
}
final class TraceController: NSObject, NSWindowDelegate {
    let source: Data
    let sourceName: String
    let panel = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1080, height: 740), styleMask: [.titled, .closable, .resizable],
        backing: .buffered, defer: false)
    let threshold = NSSlider(value: 0.5, minValue: 0.02, maxValue: 0.98, target: nil, action: nil)
    let detail = NSSlider(value: 0.002, minValue: 0.0002, maxValue: 0.02, target: nil, action: nil)
    let bandSwatches = NSStackView()
    var bandColors: [Int: String] = [:]
    var renderedCount = 6
    let colorsSlider = NSSlider(value: 6, minValue: 2, maxValue: 16, target: nil, action: nil)
    let invert = NSButton(checkboxWithTitle: "Invert", target: nil, action: nil)
    let boundary = NSButton(checkboxWithTitle: "Outline", target: nil, action: nil)
    let width = NSTextField(string: "100"), spacing = NSTextField(string: "3"), angle = NSTextField(string: "45")
    let scale = NSTextField(string: "100"), offsetX = NSTextField(string: "0"), offsetY = NSTextField(string: "0"),
        colorCount = NSTextField(string: "6")
    let mode = NSPopUpButton(), placement = NSPopUpButton(), mask = NSPopUpButton(), pattern = NSPopUpButton()
    let search = NSSearchField()
    let gallery = StudioStack()
    let customName = NSTextField(labelWithString: "")
    let result = TracePreview()
    let message = NSTextField(labelWithString: "")
    let applyButton = NSButton(title: "Add Layers", target: nil, action: nil)
    let original = NSImageView()
    let previewMode = NSSegmentedControl(
        labels: ["Result", "Original"], trackingMode: .selectOne, target: nil, action: nil)
    var customSVG: Data?
    var customCommands: [CutCommand]?
    var item: Artwork?
    var items: [Artwork] = []
    var colors: [String] = []
    var baseRecipe: RasterRecipe?
    var renderID = UUID()
    var steppers: [TraceStepper] = []
    var patternPreview: ((Artwork) -> Artwork)?
    var accepted: ((Artwork) -> Void)?
    var onClose: (() -> Void)?
    var acceptedLayers: (([Artwork], [String]) -> Void)?
    var importTile: ((URL, @escaping ([CutCommand]?, String?) -> Void) -> Void)?
    static var thumbnails: [String: NSImage] = [:]

    init(
        source: Data, name: String, recipe: RasterRecipe? = nil, mode requestedMode: String = "Pattern",
        svgSource: Data? = nil
    ) {
        self.source = source
        sourceName = name
        baseRecipe = recipe
        super.init()
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.title = "Import Image (" + name + ")"
        panel.minSize = NSSize(width: 1000, height: 690)
        panel.appearance = NSAppearance(named: .darkAqua)
        original.image = NSImage(data: source)
        original.imageScaling = .scaleProportionallyUpOrDown
        original.setAccessibilityLabel("Original artwork")
        result.setAccessibilityElement(true)
        result.setAccessibilityRole(.image)
        result.setAccessibilityLabel("Converted SVG preview")
        mode.addItems(withTitles: ["Outline", "Color Layers", "Value Layers", "Pattern"])
        mode.selectItem(withTitle: requestedMode)
        mode.setAccessibilityLabel("Conversion mode")
        placement.addItems(withTitles: ["Tile", "Overlay"])
        placement.setAccessibilityLabel("Pattern placement")
        mask.addItems(withTitles: ["Alpha silhouette", "Dark pixels"])
        pattern.addItems(withTitles: StudioPatterns.names)
        if let recipe {
            threshold.floatValue = recipe.threshold
            detail.floatValue = recipe.detail
            invert.state = recipe.inverted ? .on : .off
            width.stringValue = String(recipe.width)
            pattern.selectItem(withTitle: recipe.pattern)
            if recipe.mask == "Color layer" { mask.addItem(withTitle: "Color layer") }
            mask.selectItem(withTitle: recipe.mask)
            spacing.stringValue = String(recipe.spacing)
            angle.stringValue = String(recipe.angle)
            boundary.state = recipe.includeOutline ? .on : .off
            customSVG = recipe.customSVG
            customCommands = recipe.customCommands
            customName.stringValue = recipe.customName ?? "Custom SVG"
            placement.selectItem(withTitle: recipe.placement ?? "Tile")
            scale.stringValue = String((recipe.patternScale ?? 1) * 100)
            offsetX.stringValue = String(recipe.offsetX ?? 0)
            offsetY.stringValue = String(recipe.offsetY ?? 0)
        } else {
            pattern.selectItem(withTitle: "Directional lines")
            baseRecipe = RasterRecipe(
                source: source, sourceName: name, threshold: 0.5, inverted: false, width: 100, detail: 0.002)
            baseRecipe?.silhouetteSVG = svgSource
        }
        search.placeholderString = "Find pattern"
        search.target = self
        search.action = #selector(filterPatterns)
        search.sendsSearchStringImmediately = true
        let importButton = iconButton(
            "plus", "Import SVG Pattern", target: self, action: #selector(chooseTile), text: true)
        let galleryScroll = NSScrollView()
        galleryScroll.documentView = gallery
        galleryScroll.hasVerticalScroller = true
        galleryScroll.drawsBackground = false
        gallery.orientation = .vertical
        gallery.alignment = .leading
        gallery.spacing = 8
        gallery.translatesAutoresizingMaskIntoConstraints = false
        gallery.widthAnchor.constraint(equalTo: galleryScroll.contentView.widthAnchor).isActive = true
        let library = studioStack([search, importButton, galleryScroll], vertical: true, spacing: 10)
        library.widthAnchor.constraint(equalToConstant: 222).isActive = true
        for v in [search, importButton, galleryScroll] {
            v.widthAnchor.constraint(equalTo: library.widthAnchor).isActive = true
        }
        let preview = NSView()
        pin(result, in: preview)
        pin(original, in: preview)
        original.isHidden = true
        previewMode.selectedSegment = 0
        previewMode.target = self
        previewMode.action = #selector(showOriginal)
        let middle = studioStack([previewMode, preview], vertical: true, spacing: 10)
        middle.setContentHuggingPriority(.defaultLow, for: .horizontal)
        preview.setContentHuggingPriority(.defaultLow, for: .horizontal)
        preview.widthAnchor.constraint(equalTo: middle.widthAnchor).isActive = true
        previewMode.heightAnchor.constraint(equalToConstant: 24).isActive = true
        preview.heightAnchor.constraint(equalTo: middle.heightAnchor, constant: -34).isActive = true
        func field(_ title: String, _ control: NSView) -> NSView {
            let name = NSTextField(labelWithString: title)
            name.font = .systemFont(ofSize: 11)
            name.textColor = .secondaryLabelColor
            var input: NSView = control
            if let text = control as? NSTextField {
                let step = TraceStepper()
                step.field = text
                step.target = self
                step.action = #selector(adjust(_:))
                step.valueWraps = false
                if text === width {
                    step.minValue = 1
                    step.maxValue = 600
                    step.increment = 1
                } else if text === colorCount {
                    step.minValue = 2
                    step.maxValue = 16
                    step.increment = 1
                } else if text === scale {
                    step.minValue = 10
                    step.maxValue = 500
                    step.increment = 1
                } else if text === spacing {
                    step.minValue = 0.5
                    step.maxValue = 100
                    step.increment = 0.25
                } else {
                    step.minValue = text === angle ? -360 : -1000
                    step.maxValue = text === angle ? 360 : 1000
                    step.increment = text === angle ? 1 : 0.25
                }
                steppers.append(step)
                step.doubleValue = Double(text.stringValue) ?? 0
                step.setAccessibilityLabel(title + " adjustment")
                input = studioStack([text, step], spacing: 4)
            }
            let stack = studioStack([name, input], vertical: true, spacing: 4)
            input.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            control.setAccessibilityLabel(title)
            return stack
        }
        func pair(_ first: NSView, _ second: NSView) -> NSView {
            let row = studioStack([first, second])
            row.distribution = .fillEqually
            return row
        }
        let controls = studioStack(
            [
                field("Convert", mode), field("Mask", mask), field("Threshold", threshold), invert,
                field("Simplify paths", detail), field("Width · mm", width),
                field("Layers · 2–16", studioStack([colorsSlider, colorCount], spacing: 4)), bandSwatches,
                field("Placement", placement), pair(field("Spacing · mm", spacing), field("Size · %", scale)),
                field("Angle · °", angle), pair(field("Offset X · mm", offsetX), field("Offset Y · mm", offsetY)),
                boundary, customName,
            ], vertical: true, spacing: 8)
        controls.widthAnchor.constraint(equalToConstant: 210).isActive = true
        for view in controls.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: controls.widthAnchor).isActive = true
        }
        customName.font = .systemFont(ofSize: 10)
        customName.textColor = .secondaryLabelColor
        customName.lineBreakMode = .byTruncatingMiddle
        let controlsScroll = NSScrollView()
        controlsScroll.documentView = controls
        controlsScroll.hasVerticalScroller = true
        controlsScroll.drawsBackground = false
        controlsScroll.widthAnchor.constraint(equalToConstant: 226).isActive = true
        let center = studioStack([library, middle, controlsScroll], spacing: 16)
        center.alignment = .top
        middle.widthAnchor.constraint(equalTo: center.widthAnchor, constant: -480).isActive = true
        controlsScroll.heightAnchor.constraint(equalTo: center.heightAnchor).isActive = true
        galleryScroll.heightAnchor.constraint(equalTo: center.heightAnchor, constant: -80).isActive = true
        middle.heightAnchor.constraint(equalTo: center.heightAnchor).isActive = true
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        applyButton.target = self
        applyButton.action = #selector(addOutlines)
        applyButton.keyEquivalent = "\r"
        message.font = .systemFont(ofSize: 11)
        message.textColor = .secondaryLabelColor
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let footer = studioStack([message, spacer, cancel, applyButton])
        footer.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let stack = studioStack([center, footer], vertical: true, spacing: 16)
        pin(stack, in: panel.contentView!, inset: 18)
        center.heightAnchor.constraint(equalTo: stack.heightAnchor, constant: -48).isActive = true
        center.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        footer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        bandSwatches.orientation = .vertical
        bandSwatches.alignment = .leading
        bandSwatches.spacing = 4
        colorsSlider.numberOfTickMarks = 15
        colorsSlider.allowsTickMarkValuesOnly = true
        colorsSlider.setAccessibilityLabel("Number of color layers")
        colorsSlider.target = self
        colorsSlider.action = #selector(changeColors)
        colorsSlider.isContinuous = false
        colorCount.widthAnchor.constraint(equalToConstant: 32).isActive = true
        for control in [threshold, detail] {
            control.target = self
            control.action = #selector(refresh)
            control.isContinuous = false
        }
        for control in [mode, placement, mask] {
            control.target = self
            control.action = #selector(refresh)
        }
        for control in [width, spacing, angle, scale, offsetX, offsetY, colorCount] {
            control.target = self
            control.action = #selector(refresh)
            control.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        }
        for control in [invert, boundary] {
            control.target = self
            control.action = #selector(refresh)
        }
        filterPatterns()
    }
    func show() {
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        refresh()
    }
    @objc func showOriginal() {
        original.isHidden = previewMode.selectedSegment == 0
        result.isHidden = !original.isHidden
    }
    static func thumbnail(_ name: String, _ custom: PatternPreset?) -> NSImage? {
        let key = custom == nil ? name : "custom:" + name
        if let image = thumbnails[key] { return image }
        let context = CGContext(
            data: nil, width: 48, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 48))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        var recipe = RasterRecipe(
            source: data as Data, sourceName: "Preview", threshold: 0.5, inverted: false, width: 24, detail: 0.002)
        recipe.pattern = custom == nil ? name : "Custom SVG"
        recipe.spacing = 8
        recipe.angle = 0
        recipe.customCommands = custom?.commands
        guard let item = try? StudioPatterns.bake(recipe) else { return nil }
        let image = NSImage(size: NSSize(width: 80, height: 55), flipped: true) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            NSColor.black.setStroke()
            let path = outlinePath(item.commands, scale: 1.9, margin: 5)
            path.lineWidth = 0.6
            path.stroke()
            return true
        }
        thumbnails[key] = image
        return image
    }
    @objc func filterPatterns() {
        gallery.arrangedSubviews.forEach {
            gallery.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let all =
            Array(StudioPatterns.names.dropLast()).map { ($0, Optional<PatternPreset>.none) }
            + PatternLibrary.load().map { ($0.name, Optional($0)) }
        let filtered = all.filter {
            search.stringValue.isEmpty || $0.0.localizedCaseInsensitiveContains(search.stringValue)
        }
        for index in stride(from: 0, to: filtered.count, by: 2) {
            let row = studioStack([], spacing: 8)
            for entry in filtered[index..<min(index + 2, filtered.count)] {
                let button = PatternTile(title: entry.0, target: self, action: #selector(selectPattern(_:)))
                button.patternName = entry.0
                button.preset = entry.1
                button.image = Self.thumbnail(entry.0, entry.1)
                button.imagePosition = .imageAbove
                button.font = .systemFont(ofSize: 10)
                button.bezelStyle = .regularSquare
                button.setButtonType(.toggle)
                button.state =
                    (pattern.titleOfSelectedItem == entry.0
                        || (entry.1 != nil && customName.stringValue == entry.0)) ? .on : .off
                button.widthAnchor.constraint(equalToConstant: 100).isActive = true
                button.heightAnchor.constraint(equalToConstant: 82).isActive = true
                button.toolTip = entry.0
                button.setAccessibilityLabel(entry.0)
                row.addArrangedSubview(button)
            }
            gallery.addArrangedSubview(row)
        }
    }
    @objc func selectPattern(_ sender: PatternTile) {
        if let custom = sender.preset {
            customSVG = custom.source
            customCommands = custom.commands
            customName.stringValue = custom.name
            pattern.selectItem(withTitle: "Custom SVG")
        } else {
            pattern.selectItem(withTitle: sender.patternName)
            customSVG = nil
            customCommands = nil
            customName.stringValue = sender.patternName
        }
        mode.selectItem(withTitle: "Pattern")
        filterPatterns()
        refresh()
    }
    @objc func chooseTile() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.svg]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let data = try readStudioFile(url, limit: 5_000_000, label: "SVG")
            importTile?(url) { [weak self] commands, error in
                guard let self else { return }
                self.panel.makeKeyAndOrderFront(nil)
                guard let commands, commands.count <= 10000 else {
                    self.message.stringValue = error ?? "SVG: maximum 10,000 segments"
                    return
                }
                do {
                    let name = url.deletingPathExtension().lastPathComponent
                    try PatternLibrary.save(PatternPreset(name: name, commands: commands, source: data))
                    Self.thumbnails.removeValue(forKey: "custom:" + name)
                    self.customSVG = data
                    self.customCommands = commands
                    self.customName.stringValue = name
                    self.pattern.selectItem(withTitle: "Custom SVG")
                    self.mode.selectItem(withTitle: "Pattern")
                    self.filterPatterns()
                    self.refresh()
                } catch { self.message.stringValue = error.localizedDescription }
            }
        } catch { message.stringValue = error.localizedDescription }
    }
    @objc func changeColors() {
        colorCount.integerValue = Int(colorsSlider.doubleValue.rounded())
        refresh()
    }
    @objc func adjust(_ sender: TraceStepper) {
        sender.field?.stringValue = String(sender.doubleValue)
        refresh()
    }
    @objc func refresh() { render(commit: false) }
    func render(commit: Bool) {
        guard let size = Double(width.stringValue), let pitch = Double(spacing.stringValue),
            let degrees = Double(angle.stringValue), let percent = Double(scale.stringValue),
            let ox = Double(offsetX.stringValue), let oy = Double(offsetY.stringValue),
            let count = Int(colorCount.stringValue)
        else {
            message.stringValue = "Enter valid numbers"
            return
        }
        var recipe =
            baseRecipe
            ?? RasterRecipe(
                source: source, sourceName: sourceName, threshold: 0.5, inverted: false, width: size, detail: 0.002
            )
        recipe.source = source
        recipe.sourceName = sourceName
        recipe.width = size
        recipe.threshold = threshold.floatValue
        recipe.detail = detail.floatValue
        recipe.inverted = invert.state == .on
        recipe.mask = mask.titleOfSelectedItem ?? "Alpha silhouette"
        recipe.pattern =
            mode.titleOfSelectedItem == "Pattern"
            ? (pattern.titleOfSelectedItem ?? "Directional lines") : "Outline"
        recipe.spacing = pitch
        recipe.angle = degrees
        recipe.patternScale = percent / 100
        recipe.offsetX = ox
        recipe.offsetY = oy
        recipe.placement = placement.titleOfSelectedItem
        recipe.includeOutline = boundary.state == .on
        recipe.customSVG = customSVG
        recipe.customCommands = customCommands
        recipe.customName = customName.stringValue
        let colorsMode = ["Color Layers", "Value Layers"].contains(mode.titleOfSelectedItem ?? "")
        let patternMode = mode.titleOfSelectedItem == "Pattern"
        for control in [placement, spacing, scale, angle, offsetX, offsetY, boundary] as [NSControl] {
            control.isEnabled = patternMode
        }
        if count != renderedCount {
            bandColors = [:]
            renderedCount = count
        }
        bandSwatches.isHidden = !colorsMode
        colorsSlider.doubleValue = Double(count)
        colorsSlider.isEnabled = colorsMode
        colorCount.isEnabled = colorsMode
        mask.isEnabled = !colorsMode
        invert.isEnabled = !colorsMode && recipe.mask == "Dark pixels"
        scale.isEnabled = patternMode && !["Directional lines", "Crosshatch", "Grid"].contains(recipe.pattern)
        placement.isEnabled = scale.isEnabled
        for step in steppers {
            step.doubleValue = Double(step.field?.stringValue ?? "") ?? 0
            step.isEnabled = step.field?.isEnabled == true
        }
        let id = UUID()
        renderID = id
        applyButton.isEnabled = false
        message.stringValue = "Rendering…"
        let snapshot = recipe
        let valueBands = mode.titleOfSelectedItem == "Value Layers"
        let overrides = bandColors
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                var rendered =
                    colorsMode
                    ? try StudioColors.separate(snapshot, count: count, valueBands: valueBands)
                    : ([try StudioPatterns.bake(snapshot)], [])
                if colorsMode {
                    for index in rendered.0.indices {
                        let band = rendered.0[index].recipe?.colorIndex ?? index
                        if let color = overrides[band] {
                            rendered.0[index].fillColor = color
                            rendered.0[index].name = color
                            rendered.1[index] = color
                        }
                    }
                }
                let completed = rendered
                DispatchQueue.main.async {
                    guard self.renderID == id else { return }
                    let rendered = completed
                    self.items = rendered.0
                    self.colors = rendered.1
                    self.item = rendered.0.first
                    self.result.document = nil
                    self.result.item = nil
                    if colorsMode {
                        self.updateSwatches(rendered.0, colors: rendered.1)
                        var doc = StudioDocument()
                        doc.matWidth = max(10, min(304.8, size + 20))
                        doc.matHeight = max(10, min(609.6, rendered.0[0].height + 20))
                        doc.steps = []
                        for (index, var item) in rendered.0.enumerated() {
                            let step = ToolStep(name: rendered.1[index], tool: "Marker", color: rendered.1[index])
                            item.step = step.id
                            doc.steps.append(step)
                            doc.artworks.append(item)
                        }
                        self.result.document = doc
                    } else if let first = rendered.0.first {
                        self.result.item = self.patternPreview?(first) ?? first
                    }
                    self.applyButton.isEnabled = true
                    let count = rendered.0.count
                    self.applyButton.title = colorsMode ? (count == 1 ? "Add Layer" : "Add Layers") : "Apply"
                    self.message.stringValue =
                        colorsMode
                        ? "\(count) color \(count == 1 ? "layer" : "layers")"
                        : "\(rendered.0[0].commands.count) commands"
                    if commit {
                        if colorsMode {
                            self.acceptedLayers?(rendered.0, rendered.1)
                        } else if let first = rendered.0.first {
                            self.accepted?(first)
                        }
                        self.panel.close()
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.renderID == id else { return }
                    self.applyButton.isEnabled = false
                    self.result.document = nil
                    self.result.item = nil
                    self.message.stringValue = error.localizedDescription
                }
            }
        }
    }
    func updateSwatches(_ layers: [Artwork], colors: [String]) {
        for view in bandSwatches.arrangedSubviews {
            bandSwatches.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for offset in stride(from: 0, to: colors.count, by: 2) {
            let row = studioStack([], spacing: 6)
            for index in offset..<min(offset + 2, colors.count) {
                let well = BandColorWell()
                well.band = layers[index].recipe?.colorIndex ?? index
                well.color = studioColor(colors[index])
                well.target = self
                well.action = #selector(recolor(_:))
                well.setAccessibilityLabel("Band " + String(well.band + 1) + " color")
                well.widthAnchor.constraint(equalToConstant: 26).isActive = true
                let label = NSTextField(labelWithString: colors[index])
                label.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
                row.addArrangedSubview(studioStack([well, label], spacing: 3))
            }
            bandSwatches.addArrangedSubview(row)
        }
    }
    @objc func recolor(_ well: BandColorWell) {
        guard let rgb = well.color.usingColorSpace(.sRGB) else { return }
        bandColors[well.band] = String(
            format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
            Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
        refresh()
    }
    @objc func addOutlines() { render(commit: true) }
    func windowWillClose(_ notification: Notification) {
        renderID = UUID()
        onClose?()
    }
    @objc func close() {
        renderID = UUID()
        panel.close()
    }
}
