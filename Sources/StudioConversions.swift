import AppKit

extension StudioApp {
    @objc func conversionMenu(_ sender: NSButton) {
        let menu = NSMenu()
        for (name, selector) in [
            ("PNG to SVG Outline…", #selector(convertOutline)), ("PNG to Color Layers…", #selector(convertColors)),
            ("SVG to Pattern…", #selector(convertSVGPattern)),
            ("Pattern Selected Layer…", #selector(patternSelection)),
        ] {
            let item = NSMenuItem(title: name, action: selector, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: sender.bounds.maxX + 4, y: sender.bounds.maxY), in: sender)
    }
    @objc func convertOutline() { convertImage(mode: "Outline") }
    @objc func convertColors() { convertImage(mode: "Color Layers") }
    func convertImage(mode: String) {
        guard !busy else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = true
        guard picker.runModal() == .OK else { return }
        for url in picker.urls {
            do {
                let data = try readStudioFile(url, limit: 20_000_000, label: "Image")
                showImageStyle(source: data, name: url.lastPathComponent, mode: mode)
            } catch { fail(error) }
        }
    }
    @objc func convertSVGPattern() {
        guard !busy else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.svg]
        guard picker.runModal() == .OK, let url = picker.url else { return }
        runBackend(["import", "--svg", url.path]) { data, error in
            do {
                guard let data else { throw StudioError.message(error ?? "SVG import failed") }
                let job = try JSONDecoder().decode(ImportedJob.self, from: data)
                let image = try StudioColors.svgMask(job.commands)
                self.showImageStyle(
                    source: image, name: url.lastPathComponent, mode: "Pattern",
                    svgSource: try readStudioFile(url, limit: 5_000_000, label: "SVG"))
            } catch { self.fail(error) }
        }
    }
    @objc func patternSelection() {
        guard !busy, editableSelection.count == 1, let item = editableSelection.first else {
            say("Select one layer")
            return
        }
        do { try PatternEffectController(app: self, item: item).show() } catch { fail(error) }
    }

    func addColorLayers(_ items: [Artwork], colors: [String]) {
        guard !busy, items.count == colors.count else { return }
        var next = document
        var selected = Set<UUID>()
        for (index, var item) in items.enumerated() {
            let step = ToolStep(name: colors[index], tool: "Marker", color: colors[index])
            next.steps.append(step)
            item.step = step.id
            next.artworks.append(item)
            selected.insert(item.id)
        }
        do {
            _ = try next.validated()
            beginEdit("Color layers")
            document = next
            selection = selected
            refresh()
        } catch { fail(error) }
    }
}

private final class PatternEffectController: NSObject {
    unowned let app: StudioApp
    let layerID: UUID
    var displayedArtwork: Artwork
    var recipe: RasterRecipe
    let pattern = NSPopUpButton()
    let enabled = NSButton(checkboxWithTitle: "Enabled", target: nil, action: nil)
    let placement = NSPopUpButton()
    let spacing = NSTextField(), size = NSTextField(), scale = NSTextField()
    let width = NSTextField(), angle = NSTextField()
    let rotation = NSSlider(value: 0, minValue: 0, maxValue: 360, target: nil, action: nil)
    let status = NSTextField(labelWithString: "")
    var generation = UUID()
    var presets: [PatternPreset] = []

    init(app: StudioApp, item: Artwork) throws {
        self.app = app
        layerID = item.id
        displayedArtwork = item
        if let saved = item.recipe {
            recipe = saved
        } else {
            let source = try StudioColors.svgMask(item.commands)
            recipe = RasterRecipe(
                source: source, sourceName: item.name, threshold: 0.5, inverted: false, width: item.width,
                detail: 0.002)
        }
        if recipe.pattern == "Outline" { recipe.pattern = "Directional lines" }
        super.init()
        pattern.setAccessibilityLabel("Layer pattern")
        placement.addItems(withTitles: ["Tile", "Overlay"])
        placement.selectItem(withTitle: recipe.placement ?? "Tile")
        placement.setAccessibilityLabel("Pattern placement")
        enabled.state = item.patternEnabled == false ? .off : .on
        spacing.doubleValue = recipe.spacing
        size.doubleValue = recipe.tileSize ?? (recipe.placement == "Overlay" ? recipe.width : recipe.spacing)
        scale.doubleValue = (recipe.patternScale ?? 1) * 100
        width.doubleValue = recipe.lineWidth ?? 0.6
        angle.doubleValue = recipe.angle.truncatingRemainder(dividingBy: 360)
        if angle.doubleValue < 0 { angle.doubleValue += 360 }
        rotation.doubleValue = angle.doubleValue
        rotation.sliderType = .circular
        rotation.isContinuous = false
        rotation.setAccessibilityLabel("Pattern rotation")
        rotation.widthAnchor.constraint(equalToConstant: 30).isActive = true
        rotation.heightAnchor.constraint(equalToConstant: 30).isActive = true
        rotation.target = self
        rotation.action = #selector(rotate)
        for control in [spacing, size, scale, width, angle] {
            control.target = self
            control.action = #selector(apply)
            control.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        }
        enabled.target = self
        enabled.action = #selector(apply)
        placement.target = self
        placement.action = #selector(apply)
        pattern.target = self
        pattern.action = #selector(choose)
        status.font = .systemFont(ofSize: 11)
        status.maximumNumberOfLines = 1
        status.lineBreakMode = .byTruncatingTail
        reloadPatterns()
    }

    func reloadPatterns() {
        presets = PatternLibrary.load()
        pattern.removeAllItems()
        pattern.addItems(withTitles: StudioPatterns.names.filter { $0 != "Outline" })
        pattern.addItems(withTitles: presets.map { "SVG · " + $0.name })
        pattern.selectItem(withTitle: recipe.pattern)
        pattern.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
        updateControls()
    }

    func updateControls() {
        let svg =
            recipe.pattern == "Custom SVG" || StudioPatterns.svgPresets.contains { $0.name == recipe.pattern }
        let lines = ["Directional lines", "Crosshatch", "Grid"].contains(recipe.pattern)
        spacing.isEnabled = !svg
        size.isEnabled = !lines
        placement.isEnabled = !lines
    }

    func show() throws {
        let importButton = iconButton("plus", "Import SVG", target: self, action: #selector(importSVG), text: true)
        let first = app.row([pattern, enabled, placement, importButton, status])
        let second = app.row([
            app.shortField("Spacing · mm", spacing, 48), app.shortField("Size · mm", size, 48),
            app.shortField("Scale · %", scale, 48), app.shortField("Line · mm", width, 42), rotation,
            app.shortField("Angle · °", angle, 42),
        ])
        let body = app.column([first, second])
        let name = app.document.artworks.first { $0.id == layerID }?.name ?? "Layer"
        pattern.toolTip = name
        status.stringValue = ""
        status.widthAnchor.constraint(lessThanOrEqualToConstant: 180).isActive = true
        app.inspect("Pattern", body) { self.apply() }
        app.inspectorModelChanged = { [weak self] in
            guard let self, let item = self.app.document.artworks.first(where: { $0.id == self.layerID }),
                item != self.displayedArtwork
            else { return }
            self.generation = UUID()
            if item.isLocked {
                self.app.closeInspector()
                return
            }
            do { try PatternEffectController(app: self.app, item: item).show() } catch { self.app.fail(error) }
        }
        app.inspectorSelectionChanged = { [unowned app] in
            app.closeInspector()
            if app.editableSelection.count == 1 { app.patternSelection() }
        }
    }

    @objc func rotate() {
        angle.doubleValue = rotation.doubleValue
        apply()
    }

    @objc func choose() {
        let index = pattern.indexOfSelectedItem - (StudioPatterns.names.count - 1)
        if presets.indices.contains(index) {
            let preset = presets[index]
            recipe.pattern = "Custom SVG"
            recipe.customCommands = preset.commands
            recipe.customSVG = preset.source
            recipe.customName = preset.name
        } else {
            recipe.pattern = pattern.titleOfSelectedItem ?? "Directional lines"
            if recipe.pattern != "Custom SVG" {
                recipe.customCommands = nil
                recipe.customSVG = nil
                recipe.customName = nil
            }
        }
        updateControls()
        apply()
    }

    @objc func importSVG() {
        guard !app.busy else { return }
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.svg]
        picker.beginSheetModal(for: app.window) { response in
            guard response == .OK, let url = picker.url else { return }
            do {
                let data = try readStudioFile(url, limit: 5_000_000, label: "SVG")
                self.app.runBackend(["import", "--svg", url.path]) { dataResult, error in
                    do {
                        guard let dataResult else { throw StudioError.message(error ?? "SVG import failed") }
                        let job = try JSONDecoder().decode(ImportedJob.self, from: dataResult)
                        guard job.commands.count <= 10000 else {
                            throw StudioError.message("SVG: maximum 10,000 segments")
                        }
                        let name = url.deletingPathExtension().lastPathComponent
                        try PatternLibrary.save(PatternPreset(name: name, commands: job.commands, source: data))
                        self.recipe.pattern = "Custom SVG"
                        self.recipe.customCommands = job.commands
                        self.recipe.customSVG = data
                        self.recipe.customName = name
                        self.reloadPatterns()
                        self.apply()
                    } catch { self.status.stringValue = error.localizedDescription }
                }
            } catch { self.status.stringValue = error.localizedDescription }
        }
    }

    @objc func apply() {
        guard app.selection == Set([layerID]), !app.busy,
            let original = app.document.artworks.first(where: { $0.id == layerID }), !original.isLocked
        else { return }
        let fields = [spacing, size, scale, width, angle]
        let values = fields.compactMap { Double($0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard values.count == fields.count, values.allSatisfy(\.isFinite) else {
            status.stringValue = "Enter valid measurements"
            return
        }
        recipe.spacing = values[0]
        recipe.tileSize = values[1]
        recipe.patternScale = values[2] / 100
        recipe.lineWidth = values[3]
        recipe.angle = values[4]
        recipe.placement = placement.titleOfSelectedItem
        do { try recipe.validate() } catch {
            status.stringValue =
                "Spacing 0.5–100 mm · size 0.5–600 mm · scale 10–500% · line 0.6–20 mm · angle 0–360°"
            return
        }
        rotation.doubleValue = recipe.angle
        let snapshot = recipe
        let active = enabled.state == .on
        let request = UUID()
        let originalFill = app.document.step(for: original)?.color
        generation = request
        status.stringValue = "Updating pattern…"
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let updated = try original.applyingPattern(snapshot, enabled: active, originalFill: originalFill)
                DispatchQueue.main.async {
                    guard self.generation == request, self.app.selection == Set([self.layerID]), !self.app.busy,
                        let index = self.app.document.artworks.firstIndex(where: { $0.id == self.layerID }),
                        self.app.document.artworks[index] == original
                    else { return }
                    do {
                        var next = self.app.document
                        next.artworks[index] = updated
                        _ = try next.validated()
                        if next != self.app.document {
                            self.app.beginEdit("Pattern effect")
                            self.app.document = next
                            self.displayedArtwork = updated
                            self.app.refresh()
                        }
                        self.status.stringValue =
                            active
                            ? (snapshot.pattern == "Custom SVG"
                                ? (snapshot.customName ?? "Custom SVG") : snapshot.pattern) : "Effect disabled"
                    } catch { self.status.stringValue = error.localizedDescription }
                }
            } catch {
                DispatchQueue.main.async {
                    if self.generation == request { self.status.stringValue = error.localizedDescription }
                }
            }
        }
    }
}
