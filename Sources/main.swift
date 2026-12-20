import AppKit
import UniformTypeIdentifiers

struct CutterIdentity: Decodable {
    let model: String
    let firmware: String
    let port: String
    let device_id: String
    let support: String

    var title: String { "\(model) · \(firmware)" }
}

final class StudioApp: NSObject, NSApplicationDelegate, NSWindowDelegate, CanvasHost {
    var document = StudioDocument()
    var selection = Set<UUID>()
    var zoom = 1.0
    var proportional: Bool { lockAspect.state == .on }
    var editingEnabled: Bool { !busy }
    var window: NSWindow!
    let canvas = StudioCanvas()
    let scroll = NSScrollView()
    lazy var layerPanel = LayerPanel(app: self)
    let partMenu = NSPopUpButton()
    let angleSlider = NSSlider(value: 0, minValue: -180, maxValue: 180, target: nil, action: nil)
    let angleStepper = NSStepper()
    let scaleField = NSTextField(string: "100")
    let selectionInfo = NSTextField(labelWithString: "")
    let zoomLabel = NSTextField(labelWithString: "100%")
    let stepRows = StudioStack()
    var toolButtons: [NSButton] = []
    var tool = "Move"
    var machine: MachineController?
    var editableSelection: [Artwork] { document.artworks.filter { selection.contains($0.id) && !$0.isLocked } }
    let history = UndoManager()
    var file: URL?
    var dirty = false
    var busy = false
    var refreshing = false
    var ready = false
    var pendingFiles: [String] = []
    var traceWindows: [TraceController] = []
    let status = NSTextField(wrappingLabelWithString: "Ready")
    let machineSummary = NSTextField(labelWithString: "")
    let stopButton = NSButton(title: "Stop Job", target: nil, action: nil)
    let inspector = NSStackView()
    var inspectorApply: (() -> Void)?
    var inspectorSelectionChanged: (() -> Void)?
    var inspectorModelChanged: (() -> Void)?
    var inspectorSelection = Set<UUID>()
    var inspectorHeight: NSLayoutConstraint?
    @objc func closeInspector() {
        inspectorHeight?.isActive = false
        inspectorHeight = nil
        inspectorApply = nil
        inspectorSelectionChanged = nil
        inspectorModelChanged = nil
        for child in inspector.arrangedSubviews {
            inspector.removeArrangedSubview(child)
            child.removeFromSuperview()
        }
        inspector.isHidden = true
    }
    @objc func applyInspector() {
        guard !busy else { return }
        inspectorApply?()
    }
    func inspect(_ title: String, _ body: NSView, apply: (() -> Void)? = nil) {
        closeInspector()
        inspectorApply = apply
        inspectorSelection = selection
        let heading = section(title)
        let controls = row([heading, body])
        if apply != nil { controls.addArrangedSubview(button("Apply", #selector(applyInspector))) }
        controls.addArrangedSubview(button("Close", #selector(closeInspector)))
        func compact(_ view: NSView) {
            if let control = view as? NSControl {
                control.controlSize = .small
                control.font = .systemFont(ofSize: 11)
            }
            for child in view.subviews { compact(child) }
        }
        compact(controls)
        inspector.addArrangedSubview(controls)
        inspector.addArrangedSubview(NSView())
        inspector.isHidden = false
        inspectorHeight = inspector.heightAnchor.constraint(equalToConstant: max(36, body.fittingSize.height + 12))
        inspectorHeight?.isActive = true
    }
    func shortField(_ title: String, _ field: NSTextField, _ width: CGFloat = 62) -> NSView {
        field.setAccessibilityLabel(title)
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row([label(title), field])
    }
    let selectionInk = NSImageView()
    var drawProcess: Process?
    var deviceSummary = "USB unidentified"
    let info = NSTextField(wrappingLabelWithString: "")
    let objectName = NSTextField(string: "")
    let x = NSTextField(string: "0"), y = NSTextField(string: "0"), width = NSTextField(string: "25.4"),
        height = NSTextField(string: "25.4"), rotation = NSTextField(string: "0")
    let lockAspect = NSButton(checkboxWithTitle: "Keep proportions", target: nil, action: nil)
    let enabled = NSButton(checkboxWithTitle: "Include in cut", target: nil, action: nil)
    let matWidth = NSTextField(string: "304.8"), matHeight = NSTextField(string: "304.8"),
        grid = NSTextField(string: "5")
    let units = NSPopUpButton(), snap = NSButton(checkboxWithTitle: "Snap to grid", target: nil, action: nil),
        showGrid = NSButton(checkboxWithTitle: "Show grid", target: nil, action: nil)
    let port = NSTextField(
        string: UserDefaults.standard.string(forKey: "MatrimStudio.port")
            ?? UserDefaults.standard.persistentDomain(forName: "studio.clipper.mac")?["ClipperStudio.port"]
            as? String
            ?? "")
    let passes = NSTextField(string: "1")
    let cutButton = NSButton(title: "Cut…", target: nil, action: nil)
    let identifyButton = NSButton(title: "Identify", target: nil, action: nil)
    var identifiedPort: String?
    var cutterIdentity: CutterIdentity?
    var recoveryTimer: Timer?
    var currentStepID: UUID?
    var lastSelection = Set<UUID>()
    var lastSelectionSteps = Set<UUID>()
    var completedSteps = Set<UUID>()
    var workflow: WorkflowController?
    let objectStep = NSPopUpButton()
    let workflowInfo = NSTextField(wrappingLabelWithString: "")
    var recovery: URL {
        let base = matrimDataDirectory
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("Recovery.cutter")
    }
    var software: URL { Bundle.main.resourceURL!.appendingPathComponent("Software") }
    var native: URL { software.appendingPathComponent("Native") }
    var factor: Double { document.units == "in" ? 25.4 : 1 }

    func button(_ title: String, _ action: Selector, help: String? = nil) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.toolTip = help
        return button
    }
    func row(_ views: [NSView]) -> NSStackView {
        let stack = StudioStack(views: views)
        stack.spacing = 7
        stack.alignment = .centerY
        return stack
    }
    func column(_ views: [NSView]) -> NSStackView {
        let stack = StudioStack(views: views)
        stack.orientation = .vertical
        stack.spacing = 9
        stack.alignment = .leading
        return stack
    }
    func label(_ text: String) -> NSTextField { NSTextField(labelWithString: text) }
    func section(_ title: String) -> NSTextField {
        let view = label(title)
        view.font = .boldSystemFont(ofSize: 12)
        return view
    }
    func fieldRow(_ title: String, _ field: NSTextField) -> NSStackView {
        let name = label(title)
        name.widthAnchor.constraint(equalToConstant: 75).isActive = true
        field.widthAnchor.constraint(equalToConstant: 145).isActive = true
        field.setAccessibilityLabel(title)
        return row([name, field])
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenus()
        buildWorkspace()
        stepRows.orientation = .vertical
        stepRows.alignment = .leading
        stepRows.spacing = 4
        if let data = try? Data(contentsOf: recovery),
            let saved = try? JSONDecoder().decode(RecoveryState.self, from: data),
            let recovered = try? saved.document.validated()
        {
            document = recovered
            file = saved.filePath.map { URL(fileURLWithPath: $0) }
            dirty = saved.dirty
            status.stringValue = "Ready"
        } else if let data = try? Data(
            contentsOf: recovery.deletingLastPathComponent().appendingPathComponent("Recovery.clipper")),
            let recovered = try? JSONDecoder().decode(StudioDocument.self, from: data).validated()
        {
            document = recovered
            dirty = !document.artworks.isEmpty
            status.stringValue = "Recovered canvas"
        }
        ready = true
        closeInspector()
        refresh()
        window.center()
        window.makeKeyAndOrderFront(nil)
        fit()
        if !pendingFiles.isEmpty {
            let files = pendingFiles
            pendingFiles = []
            openFiles(files)
        }
    }

    private var checkingForUpdates = false

    func setupMenus() {
        let menu = NSMenu()
        NSApp.mainMenu = menu
        func add(_ title: String, _ items: [(String, Selector, String, NSEvent.ModifierFlags)]) {
            let root = NSMenuItem()
            root.title = title
            root.submenu = NSMenu(title: title)
            menu.addItem(root)
            for (name, action, key, flags) in items {
                let item = NSMenuItem(title: name, action: action, keyEquivalent: key)
                item.target =
                    ["undo:", "redo:", "copy:", "paste:", "selectAll:"].contains(NSStringFromSelector(action))
                    ? nil : self
                item.keyEquivalentModifierMask = flags
                root.submenu!.addItem(item)
            }
        }
        add(
            "Matrim Studio",
            [
                ("About Matrim Studio", #selector(about), "", []),
                ("Check for Updates…", #selector(checkForUpdates), "", []),
                ("Quit Matrim Studio", #selector(quit), "q", .command),
            ])
        add(
            "File",
            [
                ("New Project", #selector(newProject), "n", .command),
                ("Open Project…", #selector(openProject), "o", .command),
                ("Import Artwork…", #selector(importArtwork), "i", .command),
                ("Save", #selector(saveProject), "s", .command),
                ("Save As…", #selector(saveAs), "s", [.command, .shift]),
                ("Export SVG…", #selector(exportSVG), "e", .command),
                ("Export Step SVG…", #selector(exportStepSVG), "", []),
                ("Preview Step", #selector(previewCut), "p", .command),
            ])
        add(
            "Edit",
            [
                ("Undo", #selector(undo(_:)), "z", .command),
                ("Redo", #selector(redo(_:)), "z", [.command, .shift]),
                ("Copy", #selector(copy(_:)), "c", .command), ("Paste", #selector(paste(_:)), "v", .command),
                ("Select All", #selector(selectAll(_:)), "a", .command),
                ("Duplicate", #selector(duplicate), "d", .command), ("Delete", #selector(remove), "", []),
                ("Group", #selector(group), "g", .command),
                ("Ungroup", #selector(ungroup), "g", [.command, .shift]),
            ])
        add(
            "View",
            [
                ("Fit Mat", #selector(fit), "0", .command), ("Actual Size", #selector(actualSize), "1", .command),
                ("Zoom In", #selector(zoomIn), "+", .command), ("Zoom Out", #selector(zoomOut), "-", .command),
            ])
        add(
            "Layer",
            [
                ("New Part from Selection…", #selector(createPart), "", []),
                ("Split Paths into Layers", #selector(splitPaths), "", []),
                ("Move Up", #selector(layerUp), "]", .command), ("Move Down", #selector(layerDown), "[", .command),
            ])
        add(
            "Convert",
            [
                ("PNG to SVG Outline…", #selector(convertOutline), "", []),
                ("PNG to Color Layers…", #selector(convertColors), "", []),
                ("SVG to Pattern…", #selector(convertSVGPattern), "", []),
                ("Pattern Selected Layer…", #selector(patternSelection), "", []),
            ])
        add("Help", [("Matrim Studio Help", #selector(help), "", [])])
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if ready { openFiles(filenames) } else { pendingFiles += filenames }
        sender.reply(toOpenOrPrint: .success)
    }
    func openFiles(_ paths: [String]) {
        let projects = paths.filter {
            ["cutter", "clipper"].contains(URL(fileURLWithPath: $0).pathExtension.lowercased())
        }
        if let project = projects.first, !loadProject(URL(fileURLWithPath: project)) { return }
        let artwork = paths.filter { !projects.contains($0) }.map { URL(fileURLWithPath: $0) }
        importURLs(artwork)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if busy {
            say("Wait for the current operation. Use the physical STOP button if a cut must be stopped.")
            return .terminateCancel
        }
        guard confirmDiscard() else { return .terminateCancel }
        persistRecovery()
        return .terminateNow
    }
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { busy ? nil : history }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !busy, confirmDiscard() else { return false }
        persistRecovery()
        return true
    }
    func say(_ text: String) {
        status.attributedStringValue = inkText(text)
        NSAccessibility.post(element: status, notification: .valueChanged)
    }
    func fail(_ error: Error) { say(error.localizedDescription) }

    func beginEdit(_ name: String) {
        guard !busy else { return }
        let previous = document
        history.registerUndo(withTarget: self) { $0.restore(previous) }
        history.setActionName(name)
        dirty = true
        completedSteps = []
        say(name)
    }
    func restore(_ previous: StudioDocument) {
        guard !busy else { return }
        let next = document
        history.registerUndo(withTarget: self) { $0.restore(next) }
        document = previous
        completedSteps = []
        selection.formIntersection(document.artworks.map(\.id))
        dirty = true
        refresh()
    }
    func refresh() {
        guard ready else { return }
        refreshing = true
        defer { refreshing = false }
        canvas.resizeCanvas()
        canvas.setAccessibilityValue(
            "\(document.artworks.count) objects, \(selection.count) selected; mat \(document.matWidth) by \(document.matHeight) millimeters"
        )
        let selected = editableSelection
        let selectionSteps = Set(selected.compactMap { document.step(for: $0)?.id })
        if selection != lastSelection || selectionSteps != lastSelectionSteps {
            if selectionSteps.count == 1 { currentStepID = selectionSteps.first }
            lastSelection = selection
            lastSelectionSteps = selectionSteps
        }
        let one = selected.count == 1 ? selected[0] : nil
        let selectedInk = one.flatMap { $0.fillColor ?? document.step(for: $0)?.color }
        selectionInk.image = selectedInk.map(inkChip)
        selectionInk.isHidden = selectedInk == nil
        objectName.stringValue = one?.name ?? (selected.isEmpty ? "" : "\(selected.count) layers")
        func number(_ value: Double) -> String { String(format: "%.3f", value) }
        let box = selectionBounds(selected)
        x.stringValue = one.map { number($0.x / factor) } ?? box.map { number($0.minX / factor) } ?? ""
        y.stringValue = one.map { number($0.y / factor) } ?? box.map { number($0.minY / factor) } ?? ""
        width.stringValue = one.map { number($0.width / factor) } ?? box.map { number($0.width / factor) } ?? ""
        height.stringValue = one.map { number($0.height / factor) } ?? box.map { number($0.height / factor) } ?? ""
        rotation.stringValue = one.map { number($0.rotation) } ?? (selected.isEmpty ? "" : "0")
        enabled.state = one?.enabled == false ? .off : .on
        for field in [x, y, width, height, rotation] { field.isEnabled = !selected.isEmpty && !busy }
        objectName.isEnabled = one != nil && !busy
        enabled.isEnabled = !selected.isEmpty && !busy
        if currentStepID == nil || !document.steps.contains(where: { $0.id == currentStepID }) {
            currentStepID = document.steps.first?.id
        }
        objectStep.removeAllItems()
        objectStep.addItems(withTitles: document.steps.enumerated().map { "\($0.offset+1). \($0.element.name)" })
        if let item = selected.first, let step = document.step(for: item),
            let index = document.steps.firstIndex(where: { $0.id == step.id })
        {
            objectStep.selectItem(at: index)
        }
        if Set(selected.compactMap { document.step(for: $0)?.id }).count > 1 {
            objectStep.addItem(withTitle: "Mixed")
            objectStep.lastItem?.isEnabled = false
            objectStep.selectItem(at: objectStep.numberOfItems - 1)
        }
        for (item, step) in zip(objectStep.itemArray, document.steps) where step.tool == "Marker" {
            item.image = inkChip(step.color)
        }
        objectStep.isEnabled = !selected.isEmpty && !busy
        if let step = document.steps.first(where: { $0.id == currentStepID }),
            let index = document.steps.firstIndex(where: { $0.id == step.id })
        {
            machineSummary.stringValue =
                "\(deviceSummary) · Step \(index+1)/\(document.steps.count) · \(step.name)"
            machineSummary.attributedStringValue = inkText(machineSummary.stringValue)
            workflowInfo.stringValue =
                "\(index+1) / \(document.steps.count)" + (completedSteps.contains(step.id) ? " · Done" : "")
        }
        matWidth.stringValue = number(document.matWidth)
        matHeight.stringValue = number(document.matHeight)
        grid.stringValue = number(document.grid)
        passes.stringValue = String(document.cutPasses ?? 1)
        units.selectItem(withTitle: document.units)
        snap.state = document.snap ? .on : .off
        showGrid.state = document.showGrid ? .on : .off
        for field in [matWidth, matHeight, grid, port, passes] { field.isEnabled = !busy }
        stopButton.isEnabled = drawProcess?.isRunning == true
        identifyButton.isEnabled = !busy
        cutButton.isEnabled =
            !busy
            && document.artworks.contains(where: {
                $0.enabled && document.step(for: $0)?.id == currentStepID
                    && document.step(for: $0)?.enabled == true
            })
        workflow?.reload()
        refreshWorkspace()
        if inspectorSelection != selection, let changed = inspectorSelectionChanged { changed() }
        inspectorModelChanged?()
        window.title = (file?.lastPathComponent ?? "Untitled") + " | Matrim Studio"
        window.isDocumentEdited = dirty
        recoveryTimer?.invalidate()
        recoveryTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            self?.persistRecovery()
        }
    }
    func persistRecovery() {
        if let data = try? JSONEncoder().encode(
            RecoveryState(document: document, filePath: file?.path, dirty: dirty))
        {
            try? data.write(to: recovery, options: .atomic)
        }
    }
    func selectedEdit(_ name: String, _ edit: (inout Artwork) -> Void) {
        guard !busy, !editableSelection.isEmpty else { return }
        beginEdit(name)
        for i in document.artworks.indices
        where selection.contains(document.artworks[i].id) && !document.artworks[i].isLocked {
            edit(&document.artworks[i])
        }
        refresh()
    }
    @objc func undo(_ sender: Any?) {
        guard !busy else { return }
        history.undo()
    }
    @objc func redo(_ sender: Any?) {
        guard !busy else { return }
        history.redo()
    }
    @objc func selectAll(_ sender: Any?) {
        selection = Set(document.artworks.map(\.id))
        refresh()
    }
    func deleteSelection() { remove() }
    @objc func remove() {
        guard !busy, !selection.isEmpty else { return }
        beginEdit("Delete")
        document.artworks.removeAll { selection.contains($0.id) && !$0.isLocked }
        selection = []
        refresh()
    }
    @objc func duplicate() {
        guard !busy else { return }
        let copies = document.artworks.filter { selection.contains($0.id) }
        guard !copies.isEmpty else { return }
        var groups: [UUID: UUID] = [:]
        let additions = copies.map { original -> Artwork in
            var item = original
            item.id = UUID()
            item.name += " copy"
            if let group = item.group {
                if groups[group] == nil { groups[group] = UUID() }
                item.group = groups[group]
            }
            return item
        }
        var next = document
        let top = document.artworks.lastIndex(where: { selection.contains($0.id) })!
        next.artworks.insert(contentsOf: additions, at: top + 1)
        do {
            _ = try next.validated()
            beginEdit("Duplicate")
            document = next
            selection = Set(additions.map(\.id))
            refresh()
        } catch { fail(error) }
    }
    @objc func copy(_ sender: Any?) {
        let items = document.artworks.filter { selection.contains($0.id) }
        guard let data = try? JSONEncoder().encode(items), !items.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: NSPasteboard.PasteboardType("net.okkeys.matrimstudio.artwork"))
    }
    @objc func paste(_ sender: Any?) {
        guard !busy,
            let data = NSPasteboard.general.data(
                forType: NSPasteboard.PasteboardType("net.okkeys.matrimstudio.artwork")),
            data.count <= 20_000_000,
            let items = try? JSONDecoder().decode([Artwork].self, from: data)
        else { return }
        var check = document
        check.artworks += items.map { value in
            var item = value
            item.id = UUID()
            item.group = nil
            return item
        }
        do {
            _ = try check.validated()
            beginEdit("Paste")
            document = check
            selection = Set(document.artworks.suffix(items.count).map(\.id))
            refresh()
        } catch { fail(error) }
    }
    @objc func group() {
        let id = UUID()
        selectedEdit("Group") { $0.group = id }
    }
    @objc func ungroup() { selectedEdit("Ungroup") { $0.group = nil } }
    @objc func rotate() { rotateSelection(90) }
    @objc func mirrorX() { selectedEdit("Mirror") { $0.flipX.toggle() } }
    @objc func mirrorY() { selectedEdit("Mirror") { $0.flipY.toggle() } }
    @objc func bringFront() { reorder(front: true) }
    @objc func sendBack() { reorder(front: false) }
    func reorder(front: Bool) {
        guard !busy, !selection.isEmpty else { return }
        beginEdit("Reorder")
        let chosen = document.artworks.filter { selection.contains($0.id) }
        let others = document.artworks.filter { !selection.contains($0.id) }
        document.artworks = front ? others + chosen : chosen + others
        refresh()
    }
    @objc func changeObject(_ sender: Any?) {
        guard !busy else { return }
        if sender as? NSButton === enabled {
            selectedEdit("Cut inclusion") { $0.enabled = self.enabled.state == .on }
            return
        }
        if editableSelection.count > 1, let bounds = selectionBounds(editableSelection) {
            if sender as? NSTextField === rotation, let degrees = Double(rotation.stringValue), degrees.isFinite {
                rotateSelection(degrees)
                return
            }
            if sender as? NSTextField === width || sender as? NSTextField === height {
                let horizontal = sender as? NSTextField === width
                if let value = Double(horizontal ? width.stringValue : height.stringValue), value.isFinite,
                    value > 0
                {
                    scaleField.stringValue = String(
                        value * factor / (horizontal ? bounds.width : bounds.height) * 100)
                    scaleObjects()
                }
                return
            }
            if let nx = Double(x.stringValue), let ny = Double(y.stringValue), nx.isFinite, ny.isFinite,
                abs(nx * factor) <= 10000, abs(ny * factor) <= 10000
            {
                selectedEdit("Move") {
                    $0.x += nx * self.factor - bounds.minX
                    $0.y += ny * self.factor - bounds.minY
                }
            }
            return
        }
        guard editableSelection.count == 1,
            let i = document.artworks.firstIndex(where: { selection.contains($0.id) && !$0.isLocked }),
            let nx = Double(x.stringValue), let ny = Double(y.stringValue), let nw = Double(width.stringValue),
            let nh = Double(height.stringValue), let angle = Double(rotation.stringValue),
            [nx, ny, nw, nh, angle].allSatisfy(\.isFinite), nw > 0, nh > 0, nw * factor <= 10000,
            nh * factor <= 10000
        else {
            say("Enter finite dimensions greater than zero")
            return
        }
        beginEdit("Transform")
        var item = document.artworks[i]
        item.name = objectName.stringValue
        item.x = nx * factor
        item.y = ny * factor
        if proportional && sender as? NSTextField === width {
            item.height *= nw * factor / item.width
            item.width = nw * factor
        } else if proportional && sender as? NSTextField === height {
            item.width *= nh * factor / item.height
            item.height = nh * factor
        } else {
            item.width = nw * factor
            item.height = nh * factor
        }
        item.rotation = angle.truncatingRemainder(dividingBy: 360)
        document.artworks[i] = item
        refresh()
    }
    @objc func changeSettings() {
        guard !busy, let mw = Double(matWidth.stringValue), let mh = Double(matHeight.stringValue),
            let size = Double(grid.stringValue), let count = Int(passes.stringValue), 1...5 ~= count
        else {
            say("Enter valid mat and grid dimensions")
            return
        }
        var next = document
        if mw != next.matWidth || mh != next.matHeight { next.matTemplate = nil }
        next.matWidth = mw
        next.matHeight = mh
        next.grid = size
        next.cutPasses = count
        next.units = units.titleOfSelectedItem ?? "mm"
        next.snap = snap.state == .on
        next.showGrid = showGrid.state == .on
        do {
            _ = try next.validated()
            beginEdit("Mat settings")
            document = next
            refresh()
        } catch {
            fail(error)
            refresh()
        }
    }
    @objc func portChanged() {
        deviceSummary = "USB unidentified"
        cutterIdentity = nil
        UserDefaults.standard.set(port.stringValue, forKey: "MatrimStudio.port")
        refresh()
    }
    func align(_ mode: String) {
        let items = document.artworks.filter { selection.contains($0.id) }
        guard !items.isEmpty else { return }
        let combined =
            items.count == 1
            ? CGRect(x: 0, y: 0, width: document.matWidth, height: document.matHeight)
            : items.dropFirst().reduce(items[0].bounds) { $0.union($1.bounds) }
        selectedEdit("Align") { item in
            let b = item.bounds
            switch mode {
            case "left": item.x += combined.minX - b.minX
            case "right": item.x += combined.maxX - b.maxX
            case "x": item.x += combined.midX - b.midX
            case "top": item.y += combined.minY - b.minY
            case "bottom": item.y += combined.maxY - b.maxY
            default: item.y += combined.midY - b.midY
            }
        }
    }
    @objc func alignLeft() { align("left") }
    @objc func alignRight() { align("right") }
    @objc func alignX() { align("x") }
    @objc func alignTop() { align("top") }
    @objc func alignBottom() { align("bottom") }
    @objc func alignY() { align("y") }
    @objc func distributeX() { distribute(horizontal: true) }
    @objc func distributeY() { distribute(horizontal: false) }
    func distribute(horizontal: Bool) {
        let items = editableSelection.sorted {
            horizontal ? $0.bounds.minX < $1.bounds.minX : $0.bounds.minY < $1.bounds.minY
        }
        guard items.count > 2, !busy else { return }
        beginEdit("Distribute")
        let start = horizontal ? items.first!.bounds.minX : items.first!.bounds.minY
        let end = horizontal ? items.last!.bounds.maxX : items.last!.bounds.maxY
        let total = items.reduce(0.0) { $0 + (horizontal ? $1.bounds.width : $1.bounds.height) }
        let gap = (end - start - total) / Double(items.count - 1)
        var cursor = start
        for item in items {
            if let i = document.artworks.firstIndex(where: { $0.id == item.id }) {
                if horizontal {
                    document.artworks[i].x += cursor - item.bounds.minX
                    cursor += item.bounds.width + gap
                } else {
                    document.artworks[i].y += cursor - item.bounds.minY
                    cursor += item.bounds.height + gap
                }
            }
        }
        refresh()
    }
    @objc func zoomIn() {
        zoom = min(8, zoom * 1.25)
        canvas.resizeCanvas()
        zoomLabel.stringValue = "\(Int(zoom*100))%"
    }
    @objc func zoomOut() {
        zoom = max(0.1, zoom / 1.25)
        canvas.resizeCanvas()
        zoomLabel.stringValue = "\(Int(zoom*100))%"
    }
    @objc func actualSize() {
        zoom = 1
        canvas.resizeCanvas()
        zoomLabel.stringValue = "100%"
    }
    @objc func fit() {
        let size = scroll.contentSize
        zoom = max(
            0.1, min((size.width - 56) / (document.matWidth * 2), (size.height - 56) / (document.matHeight * 2)))
        canvas.resizeCanvas()
        zoomLabel.stringValue = "\(Int(zoom*100))%"
    }
    @discardableResult func add(_ original: Artwork) -> Bool {
        guard !busy else { return false }
        var item = original
        item.step = currentStepID ?? document.steps.first?.id
        var next = document
        next.artworks.append(item)
        do {
            _ = try next.validated()
            beginEdit("Add artwork")
            document = next
            selection = [item.id]
            refresh()
            return true
        } catch {
            fail(error)
            return false
        }
    }
    @objc func addRectangle() { do { add(try StudioImport.shape(ellipse: false)) } catch { fail(error) } }
    @objc func addEllipse() { do { add(try StudioImport.shape(ellipse: true)) } catch { fail(error) } }
    @objc func addText() {
        guard !busy else { return }
        let selected = editableSelection.count == 1 ? editableSelection[0] : nil
        let existing = selected?.lettering == nil ? nil : selected
        let prior = existing?.lettering
        let text = NSTextField(string: prior?.text ?? "Text")
        let font = NSComboBox()
        let faces = NSFontManager.shared.availableFonts.sorted()
        font.addItems(withObjectValues: faces)
        font.stringValue = prior?.face ?? "Helvetica"
        font.completes = true
        let size = NSTextField(string: String(prior?.height ?? 25.4))
        let tracking = NSTextField(string: String(prior?.tracking ?? 0))
        let stretch = NSTextField(string: String(prior?.stretch ?? 100))
        font.widthAnchor.constraint(equalToConstant: 170).isActive = true
        font.setAccessibilityLabel("Font face")
        let content = column([
            row([shortField("Text", text, 180), label("Font"), font]),
            row([
                shortField("Height · mm", size), shortField("Tracking · em", tracking),
                shortField("Width · %", stretch),
            ]),
        ])
        inspect(existing == nil ? "Add Text" : "Edit Text", content) { [unowned self] in
            guard faces.contains(font.stringValue), let h = Double(size.stringValue), 0.1...600 ~= h,
                let t = Double(tracking.stringValue), (-1...5).contains(t), let w = Double(stretch.stringValue),
                1...1000 ~= w
            else {
                say("Choose an installed face, height 0.1–600 mm, tracking −1 to 5 em and width 1–1000%.")
                return
            }
            do {
                var item = try StudioImport.text(
                    text.stringValue, family: font.stringValue, height: h, tracking: t)
                item.width *= w / 100
                item.lettering = Lettering(
                    text: text.stringValue, face: font.stringValue, height: h, tracking: t, stretch: w)
                if var old = existing, let index = document.artworks.firstIndex(where: { $0.id == old.id }) {
                    old.width *=
                        item.width
                        / ((prior!.height * old.intrinsicWidth / old.intrinsicHeight) * prior!.stretch / 100)
                    old.height *= h / prior!.height
                    old.commands = item.commands
                    old.intrinsicWidth = item.intrinsicWidth
                    old.intrinsicHeight = item.intrinsicHeight
                    old.lettering = item.lettering
                    old.name = item.name
                    var next = document
                    next.artworks[index] = old
                    _ = try next.validated()
                    beginEdit("Edit text")
                    document = next
                    refresh()
                } else {
                    add(item)
                }
                closeInspector()
            } catch { fail(error) }
        }
        inspectorSelectionChanged = { [unowned self] in closeInspector() }
    }
    @objc func importArtwork() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes =
            [.svg, .image, .pdf] + ["ai", "ps"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { response in if response == .OK { self.importURLs(panel.urls) } }
    }
    func importURLs(_ urls: [URL]) {
        guard let first = urls.first else { return }
        guard !busy else {
            say("Wait for the current operation before importing")
            return
        }
        if ["ai", "ps", "pdf"].contains(first.pathExtension.lowercased()) {
            importIllustrator(first) { self.importURLs(Array(urls.dropFirst())) }
        } else if first.pathExtension.lowercased() == "svg" {
            runBackend(["import", "--svg", first.path]) { data, error in
                do {
                    guard let data else { throw StudioError.message(error ?? "Import failed") }
                    let job = try JSONDecoder().decode(ImportedJob.self, from: data)
                    let item = try Artwork(
                        name: first.deletingPathExtension().lastPathComponent, commands: job.commands)
                    if self.add(item) { self.say("Imported \(first.lastPathComponent)") }
                } catch { self.fail(error) }
                self.importURLs(Array(urls.dropFirst()))
            }
        } else {
            do {
                let data = try readStudioFile(first, limit: 20_000_000, label: "Image")
                showImageStyle(source: data, name: first.lastPathComponent, mode: "Value Layers")
            } catch { fail(error) }
            importURLs(Array(urls.dropFirst()))
        }
    }
    func showImageStyle(
        source: Data, name: String, existing: Artwork? = nil, mode: String = "Pattern", svgSource: Data? = nil
    ) {
        var recipe = existing?.recipe
        if let existing { recipe?.width = existing.width }
        if recipe == nil, let existing {
            recipe = RasterRecipe(
                source: source, sourceName: name, threshold: 0.5, inverted: false, width: existing.width,
                detail: 0.002)
            recipe?.pattern = "Directional lines"
            recipe?.silhouetteSVG = svgSource
        }
        let trace = TraceController(
            source: recipe?.source ?? source, name: name, recipe: recipe, mode: mode, svgSource: svgSource)
        trace.acceptedLayers = { [weak self] items, colors in self?.addColorLayers(items, colors: colors) }
        trace.importTile = { [weak self] url, completed in
            self?.runBackend(["import", "--svg", url.path]) { data, error in
                completed(data.flatMap { try? JSONDecoder().decode(ImportedJob.self, from: $0).commands }, error)
            }
        }
        func replacement(_ current: Artwork, _ baked: Artwork) -> Artwork {
            var result = current
            result.width = baked.width
            result.height *= baked.width / current.width
            if baked.recipe?.pattern != "Outline" {
                result.fillColor = nil
                result.illustratorOpacity = nil
            }
            result.commands = baked.commands
            result.intrinsicWidth = baked.intrinsicWidth
            result.intrinsicHeight = baked.intrinsicHeight
            result.recipe = baked.recipe
            return result
        }
        if let existing {
            trace.patternPreview = { [weak self] baked in
                guard let document = self?.document,
                    let current = document.artworks.first(where: { $0.id == existing.id })
                else { return baked }
                var preview = baked
                preview.commands = document.visibleCommands(for: replacement(current, baked))
                return preview
            }
        }
        trace.accepted = { [weak self] baked in
            guard let self, !self.busy else { return }
            if let existing, let index = self.document.artworks.firstIndex(where: { $0.id == existing.id }) {
                let replacement = replacement(self.document.artworks[index], baked)
                var next = self.document
                next.artworks[index] = replacement
                do {
                    _ = try next.validated()
                    self.beginEdit("Image style")
                    self.document = next
                    self.refresh()
                } catch { self.fail(error) }
            } else if existing == nil {
                self.add(baked)
            }
        }
        trace.onClose = { [weak self, weak trace] in
            self?.traceWindows.removeAll { $0 === trace }
        }
        traceWindows.append(trace)
        window.addChildWindow(trace.panel, ordered: .above)
        trace.show()
    }
    @objc func editImageStyle() {
        if editableSelection.count == 1, editableSelection[0].recipe != nil {
            patternSelection()
            return
        }
        guard !busy, selection.count == 1,
            let item = document.artworks.first(where: { selection.contains($0.id) }), let recipe = item.recipe
        else {
            say("Select one imported image to edit its style")
            return
        }
        showImageStyle(source: recipe.source, name: recipe.sourceName, existing: item)
    }
    func confirmDiscard() -> Bool {
        guard dirty else { return true }
        let alert = studioAlert()
        alert.messageText = "Save this project?"
        alert.informativeText = "A recovery copy is kept locally. Save a named project to retain this version."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        let choice = alert.runModal()
        if choice == .alertFirstButtonReturn {
            saveProject()
            return !dirty
        }
        if choice == .alertThirdButtonReturn {
            if let file, let data = try? Data(contentsOf: file),
                let saved = try? JSONDecoder().decode(StudioDocument.self, from: data).validated()
            {
                document = saved
            } else {
                document = StudioDocument()
                file = nil
            }
            dirty = false
            persistRecovery()
            return true
        }
        return false
    }
    @objc func newProject() {
        guard !busy, confirmDiscard() else { return }
        closeInspector()
        document = StudioDocument()
        file = nil
        selection = []
        completedSteps = []
        history.removeAllActions()
        dirty = false
        refresh()
        fit()
    }
    @objc func openProject() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes =
            [
                UTType(filenameExtension: "cutter") ?? .json, UTType(filenameExtension: "clipper") ?? .json, .json,
                .pdf, .svg, .image,
            ] + ["ai", "ps"].compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url {
            if ["json", "clipper", "cutter"].contains(url.pathExtension.lowercased()) {
                loadProject(url)
            } else {
                importURLs([url])
            }
        }
    }
    @discardableResult func loadProject(_ url: URL) -> Bool {
        guard !busy else { return false }
        do {
            let data = try readStudioFile(url, limit: 100_000_000, label: "Project")
            let next = try JSONDecoder().decode(StudioDocument.self, from: data).validated()
            guard confirmDiscard() else { return false }
            closeInspector()
            document = next
            file = url
            selection = []
            completedSteps = []
            history.removeAllActions()
            dirty = false
            refresh()
            fit()
            say("Opened \(url.lastPathComponent)")
            return true
        } catch {
            fail(error)
            return false
        }
    }
    @objc func saveProject() { if let file { save(to: file) } else { saveAs() } }
    @objc func saveAs() {
        let panel = NSSavePanel()
        panel.title = "Save Project"
        panel.nameFieldLabel = "Project name:"
        panel.canCreateDirectories = true
        if let file { panel.directoryURL = file.deletingLastPathComponent() }
        panel.allowedContentTypes = [UTType(filenameExtension: "cutter") ?? .json]
        panel.nameFieldStringValue =
            file?.deletingPathExtension().lastPathComponent.appending(".cutter") ?? "Untitled.cutter"
        if panel.runModal() == .OK, let url = panel.url { save(to: url) }
    }
    func save(to url: URL) {
        do {
            guard let count = Int(passes.stringValue), 1...5 ~= count else {
                throw StudioError.message("Choose 1–5 cut passes")
            }
            var next = document
            next.cutPasses = count
            _ = try next.validated()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(next)
            guard data.count <= 100_000_000 else { throw StudioError.message("Project exceeds 100 MB") }
            try data.write(to: url, options: .atomic)
            document = next
            file = url
            dirty = false
            refresh()
            say("Saved \(url.lastPathComponent)")
        } catch { fail(error) }
    }
    @objc func exportSVG() { saveSVG(step: nil) }
    @objc func exportStepSVG() {
        guard let step = document.steps.first(where: { $0.id == currentStepID }) else { return }
        saveSVG(step: step)
    }
    private func saveSVG(step: ToolStep?) {
        do {
            let svg = try document.svg(cutting: step != nil, stepID: step?.id)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.svg]
            panel.nameFieldStringValue = step == nil ? "Artwork.svg" : "Toolpath.svg"
            if panel.runModal() == .OK, let url = panel.url {
                try svg.write(to: url, atomically: true, encoding: .utf8)
                say("SVG exported")
            }
        } catch { fail(error) }
    }
    func jobFile(stepID: UUID? = nil) throws -> URL {
        guard let count = Int(passes.stringValue), 1...5 ~= count else {
            throw StudioError.message("Choose 1–5 cut passes")
        }
        let svg = try document.svg(cutting: true, stepID: stepID, passes: count)
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            "matrim-job-\(UUID().uuidString).svg")
        try svg.write(to: path, atomically: true, encoding: .utf8)
        return path
    }
    func runBackend(_ arguments: [String], completed: @escaping (Data?, String?) -> Void) {
        guard !busy else {
            completed(nil, "Another operation is running")
            return
        }
        busy = true
        refresh()
        let task = Process()
        guard let python = Bundle.main.object(forInfoDictionaryKey: "MatrimPython") as? String else {
            busy = false
            completed(nil, "Rebuild the app to configure its native Python runtime")
            refresh()
            return
        }
        task.executableURL =
            python.hasPrefix("/")
            ? URL(fileURLWithPath: python) : Bundle.main.resourceURL?.appendingPathComponent(python)
        task.arguments = ["-I", "-B", native.appendingPathComponent("cutter.py").path] + arguments
        task.arguments! += ["--mat-width", String(document.matWidth), "--mat-height", String(document.matHeight)]
        task.currentDirectoryURL = native
        let output = Pipe()
        task.standardOutput = output
        task.standardError = output
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try task.run()
                if arguments.first == "cut" {
                    DispatchQueue.main.async {
                        self.drawProcess = task
                        self.stopButton.isEnabled = task.isRunning
                    }
                }
                let data = output.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                DispatchQueue.main.async {
                    self.drawProcess = nil
                    self.busy = false
                    completed(
                        task.terminationStatus == 0 ? data : nil,
                        task.terminationStatus == 0 ? nil : String(decoding: data, as: UTF8.self))
                    self.refresh()
                }
            } catch {
                DispatchQueue.main.async {
                    self.busy = false
                    completed(nil, error.localizedDescription)
                    self.refresh()
                }
            }
        }
    }
    @objc func stopJob() {
        if let process = drawProcess, process.isRunning {
            process.interrupt()
            say("Stopping after the current command…")
        }
    }
    @objc func returnHome() {
        guard !busy else { return }
        say("Moving to default position…")
        runBackend(["home", "--port", port.stringValue]) { _, error in
            self.say(error ?? "Default position acknowledged. Sensors were not recalibrated.")
        }
    }
    @objc func paperStatus() { controlPaper("paper-status") }
    @objc func loadPaper() { controlPaper("load-paper") }
    @objc func loadLast() { controlPaper("load-last") }
    @objc func unloadPaper() { controlPaper("unload-paper") }
    func controlPaper(_ action: String) {
        guard !busy else { return }
        runBackend([action, "--port", port.stringValue]) { data, error in
            guard let data, let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                let loaded = result["loaded"] as? Bool
            else {
                self.say(error ?? "Paper status unavailable")
                return
            }
            self.say(loaded ? "Paper loaded" : "Paper unloaded")
        }
    }
    @objc func identify() { identifyDevice {} }
    func identifyDevice(onReady: @escaping () -> Void) {
        guard !busy else { return }
        cutterIdentity = nil
        let selectedPort = port.stringValue
        deviceSummary = "Identifying USB…"
        say("Identifying USB…")
        runBackend(["identify", "--port", selectedPort]) { data, error in
            guard let data, let device = try? JSONDecoder().decode(CutterIdentity.self, from: data) else {
                self.deviceSummary = "USB unidentified"
                self.info.stringValue = ""
                self.say(error ?? "Invalid cutter identity")
                return
            }
            self.cutterIdentity = device
            self.identifiedPort = selectedPort
            self.info.stringValue = device.title
            self.deviceSummary = "\(device.title) · \(device.port)"
            switch device.support {
            case "standard": self.say("Cutter ready")
            case "experimental": self.say("Experimental marker support")
            default: self.say("Detected only. Use SVG export.")
            }
            onReady()
        }
    }
    @objc func previewCut() {
        do {
            guard let step = document.steps.first(where: { $0.id == currentStepID }) else { return }
            let path = try jobFile(stepID: step.id)
            say("Checking toolpath…")
            runBackend(["preview", "--svg", path.path] + (step.tool == "Marker" ? ["--marker"] : [])) {
                data, error in
                defer { try? FileManager.default.removeItem(at: path) }
                guard let data, let job = try? JSONDecoder().decode(ImportedJob.self, from: data) else {
                    self.say(error ?? "Invalid toolpath")
                    return
                }
                let motionCount = job.commands.reduce(job.commands.isEmpty ? 1 : 2) {
                    $0 + ($1.type == "C" ? 4 : 1)
                }
                let panel = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 680, height: 720),
                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
                panel.title = "Cut Preview: \(motionCount) motion commands"
                let preview = TracePreview()
                do {
                    _ = try Artwork(name: "Cut job", commands: job.commands)
                    preview.toolpaths = [(step.color, job.commands)]
                    preview.document = self.document
                } catch {
                    self.fail(error)
                    return
                }
                panel.contentView = preview
                panel.isReleasedWhenClosed = false
                self.window.addChildWindow(panel, ordered: .above)
                panel.center()
                panel.makeKeyAndOrderFront(nil)
                self.say("\(motionCount) motion commands · USB idle")
            }
        } catch { fail(error) }
    }
    @objc func cut() {
        guard cutButton.isEnabled, !busy else { return }
        guard let device = cutterIdentity, identifiedPort == port.stringValue else {
            let requestedStep = currentStepID
            identifyDevice {
                if self.currentStepID == requestedStep {
                    self.refresh()
                    self.cut()
                }
            }
            return
        }
        do {
            guard let step = document.steps.first(where: { $0.id == currentStepID }),
                let stepIndex = document.steps.firstIndex(where: { $0.id == step.id })
            else { return }
            let marker = step.tool == "Marker"
            let experimental = device.support == "experimental"
            guard device.support == "standard" || (experimental && marker) else {
                say(
                    experimental
                        ? "This cutter supports experimental marker steps only"
                        : "USB motion unavailable. Export the step as SVG.")
                return
            }
            let path = try jobFile(stepID: step.id)
            let markerFlags = marker ? ["--marker"] : []
            runBackend(["preview", "--svg", path.path] + markerFlags) { data, error in
                guard let data, let result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                    let hash = result["sha256"] as? String
                else {
                    try? FileManager.default.removeItem(at: path)
                    self.say(error ?? "Preview failed")
                    return
                }
                let tool = marker ? "marker (\(step.color))" : "blade"
                let alert = studioAlert()
                if marker { alert.icon = inkChip(step.color) }
                alert.messageText = "Step \(stepIndex+1) · \(step.name)"
                let calibration =
                    experimental
                    ? "\nExperimental USB support. Use a pen and scrap to check scale and origin." : ""
                alert.informativeText =
                    "\(device.title) · \(result["motion_commands"] ?? 0) commands\nInstall the \(tool), check placement, and set pressure and speed. Stay at the cutter with STOP accessible.\nThe next step waits for confirmation. Keep the mat loaded.\(calibration)"
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: "Run Step")
                guard alert.runModal() == .alertSecondButtonReturn else {
                    try? FileManager.default.removeItem(at: path)
                    return
                }
                let folder = self.recovery.deletingLastPathComponent().appendingPathComponent("Runs")
                    .appendingPathComponent(UUID().uuidString)
                let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
                    if let progress = try? String(
                        contentsOf: folder.appendingPathComponent("progress"), encoding: .utf8)
                    {
                        self.say("\(marker ? "Drawing" : "Cutting") · \(progress) acknowledged")
                    }
                }
                self.say(marker ? "Drawing…" : "Cutting…")
                self.runBackend(
                    [
                        "cut", "--run-directory", folder.path, "--svg", path.path, "--port", device.port,
                        "--attended-material-confirmed", "--expected-svg-sha256", hash, "--expected-device",
                        device.device_id,
                    ] + markerFlags + (experimental ? ["--experimental-marker"] : [])
                ) { _, error in
                    timer.invalidate()
                    try? FileManager.default.removeItem(at: path)
                    if let error {
                        self.cutterIdentity = nil
                        self.say(error)
                        return
                    }
                    self.completedSteps.insert(step.id)
                    let following = self.document.steps.dropFirst(stepIndex + 1).first { next in
                        next.enabled
                            && self.document.artworks.contains {
                                $0.enabled && self.document.step(for: $0)?.id == next.id
                            }
                    }
                    if let following {
                        self.currentStepID = following.id
                        self.say(
                            "Step \(stepIndex+1) acknowledged. Paused for \(following.name) (\(following.tool)). Keep the mat loaded."
                        )
                    } else {
                        self.say("All steps acknowledged.")
                    }
                }
            }
        } catch { fail(error) }
    }
    @objc func checkForUpdates() {
        guard !busy, !checkingForUpdates else { return }
        guard let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        else { return }
        checkingForUpdates = true
        say("Checking for updates…")
        Task { @MainActor in
            defer { checkingForUpdates = false }
            do {
                if let url = try await StudioRelease.check(installed: installed) {
                    say("An update is available")
                    let alert = studioAlert()
                    alert.messageText = "A Matrim Studio update is available"
                    alert.informativeText = "Open the official GitHub release to review and download it."
                    alert.addButton(withTitle: "View Release")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
                } else {
                    say("Matrim Studio is up to date")
                }
            } catch {
                say("Couldn’t check for updates. Try again later.")
            }
        }
    }

    @objc func about() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Matrim Studio",
            .credits: NSAttributedString(
                string: "Free software under GPL-2.0-or-later, with PyMuPDF and MuPDF under AGPL-3.0. No warranty."),
        ])
    }
    @objc func help() {
        if let guide = Bundle.main.url(forResource: "Guide", withExtension: "html") {
            NSWorkspace.shared.open(guide)
        }
    }
    @objc func quit() { NSApp.terminate(nil) }
}

let application = NSApplication.shared
let delegate = StudioApp()
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
