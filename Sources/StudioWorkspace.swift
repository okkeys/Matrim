import AppKit

extension StudioApp {
    func buildWorkspace() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1340, height: 850),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.minSize = NSSize(width: 1080, height: 720)
        window.delegate = self
        window.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(calibratedWhite: 0.115, alpha: 1)
        canvas.host = self
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityRole(.image)
        canvas.setAccessibilityLabel("Canvas")
        scroll.documentView = canvas
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        lockAspect.state = .on
        units.addItems(withTitles: ["mm", "in"])
        units.target = self
        units.action = #selector(changeSettings)
        for check in [snap, showGrid] {
            check.target = self
            check.action = #selector(changeSettings)
            check.setButtonType(.toggle)
            check.bezelStyle = .texturedRounded
        }
        snap.title = "Snap"
        snap.image = studioIcon("ph:magnet")
        snap.imagePosition = .imageLeading
        snap.toolTip = "Snap to grid"
        snap.setAccessibilityLabel("Snap to grid")
        showGrid.title = "Grid"
        showGrid.image = studioIcon("square.grid.3x3")
        showGrid.imagePosition = .imageLeading
        showGrid.toolTip = "Show grid"
        for field in [objectName, x, y, width, height, rotation] {
            field.target = self
            field.action = #selector(changeObject)
            field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        }
        units.setAccessibilityLabel("Document units")
        objectName.setAccessibilityLabel("Selected layer name")
        objectName.font = .systemFont(ofSize: 12)
        for field in [matWidth, matHeight, grid, passes] {
            field.target = self
            field.action = #selector(changeSettings)
        }
        port.placeholderString = "Automatic"
        port.target = self
        port.action = #selector(portChanged)
        port.setAccessibilityLabel("USB serial port")
        identifyButton.target = self
        identifyButton.action = #selector(identify)
        identifyButton.image = studioIcon("cable.connector")
        identifyButton.imagePosition = .imageLeading
        passes.setAccessibilityLabel("Passes")
        cutButton.title = "Run Step"
        cutButton.target = self
        cutButton.action = #selector(cut)
        cutButton.image = studioIcon("play.fill")
        cutButton.imagePosition = .imageLeading
        cutButton.bezelStyle = .rounded
        objectStep.target = self
        objectStep.action = #selector(assignStep)
        objectStep.setAccessibilityLabel("Assign layer to step")
        partMenu.target = self
        partMenu.action = #selector(assignPart)
        partMenu.setAccessibilityLabel("Assign layer to part")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let top = row([
            iconButton(
                "square.and.arrow.down", "Import", target: self, action: #selector(importArtwork), text: true),
            iconButton("folder", "Open Project", target: self, action: #selector(openProject), text: true),
            iconButton(
                "square.and.arrow.down.fill", "Save", target: self, action: #selector(saveProject), text: true),
            separator(), iconButton("arrow.uturn.backward", "Undo", target: self, action: #selector(undo(_:))),
            iconButton("arrow.uturn.forward", "Redo", target: self, action: #selector(redo(_:))), separator(),
            iconButton("textformat", "Text", target: self, action: #selector(addText), text: true),
            iconButton("doc", "Paper…", target: self, action: #selector(showPaper), text: true),
        ])
        top.addArrangedSubview(spacer)
        selectionInfo.font = .systemFont(ofSize: 11)
        selectionInfo.textColor = .secondaryLabelColor
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        zoomLabel.alignment = .center
        zoomLabel.widthAnchor.constraint(equalToConstant: 48).isActive = true
        let context = row([
            showGrid, snap, units, separator(),
            iconButton("minus", "Zoom Out", target: self, action: #selector(zoomOut)), zoomLabel,
            iconButton("plus", "Zoom In", target: self, action: #selector(zoomIn)),
            iconButton(
                "arrow.up.left.and.arrow.down.right", "Fit Mat", target: self, action: #selector(fit), text: true),
        ])
        top.addArrangedSubview(context)
        top.spacing = 5
        let rail = column([])
        rail.spacing = 8
        for (index, name, symbol) in [
            (0, "Move (V)", "ph:cursor"), (1, "Hand (H)", "hand.draw"), (2, "Rotate (R)", "ph:arrows-clockwise"),
            (3, "Adjust Paper", "doc"),
        ] {
            let b = iconButton(symbol, name, target: self, action: #selector(chooseTool(_:)), text: true)
            b.tag = index
            b.setButtonType(.toggle)
            toolButtons.append(b)
            rail.addArrangedSubview(b)
        }
        let divider = NSBox()
        divider.boxType = .separator
        rail.addArrangedSubview(divider)
        for (symbol, name, action) in [
            ("rectangle", "Rectangle", #selector(addRectangle)), ("circle", "Ellipse", #selector(addEllipse)),
            ("ph:circles-four", "Pattern Effect", #selector(patternSelection)),
        ] { rail.addArrangedSubview(iconButton(symbol, name, target: self, action: action, text: true)) }
        for control in rail.arrangedSubviews {
            control.widthAnchor.constraint(equalTo: rail.widthAnchor).isActive = true
        }
        let selectedTitle = row([selectionInk, objectName])
        objectName.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let transforms = column([
            selectedTitle, transformRow("X", x, "Y", y), transformRow("W", width, "H", height),
            row([label("Angle"), rotation, angleStepper]), angleSlider,
            row([
                lockAspect, label("Scale"), scaleField, label("%"),
                iconButton("arrow.counterclockwise", "Reset Angle", target: self, action: #selector(resetAngle)),
            ]),
            row([
                iconButton("rotate.left", "Rotate −90°", target: self, action: #selector(rotateLeft)),
                iconButton("rotate.right", "Rotate +90°", target: self, action: #selector(rotate)),
                iconButton("ph:flip-horizontal", "Flip Horizontal", target: self, action: #selector(mirrorX)),
                iconButton("ph:flip-vertical", "Flip Vertical", target: self, action: #selector(mirrorY)),
                iconButton(
                    "slider.horizontal.3", "Edit Image Style", target: self, action: #selector(editImageStyle)),
            ]),
        ])
        transforms.spacing = 5
        for field in [selectedTitle, angleSlider] as [NSView] {
            field.widthAnchor.constraint(equalTo: transforms.widthAnchor).isActive = true
        }
        rotation.setAccessibilityLabel("Rotation in degrees")
        angleStepper.minValue = -360
        angleStepper.maxValue = 360
        angleStepper.increment = 1
        angleStepper.target = self
        angleStepper.action = #selector(stepAngle)
        angleStepper.setAccessibilityLabel("Rotation stepper")
        angleSlider.target = self
        angleSlider.action = #selector(slideAngle)
        angleSlider.isContinuous = false
        angleSlider.setAccessibilityLabel("Rotation slider")
        scaleField.widthAnchor.constraint(equalToConstant: 55).isActive = true
        scaleField.target = self
        scaleField.action = #selector(scaleObjects)
        scaleField.setAccessibilityLabel("Scale percent")
        lockAspect.title = ""
        lockAspect.image = studioIcon("link")
        lockAspect.imagePosition = .imageOnly
        lockAspect.setButtonType(.toggle)
        lockAspect.bezelStyle = .texturedRounded
        lockAspect.toolTip = "Keep proportions"
        lockAspect.setAccessibilityLabel("Keep proportions")
        let layerContent = column([
            layerPanel.view, row([label("Part"), partMenu]), row([label("Step"), objectStep]),
            row([
                iconButton(
                    "folder.badge.plus", "New Part", target: self, action: #selector(createPart), text: true),
                iconButton(
                    "ph:arrows-split", "Split Paths", target: self, action: #selector(splitPaths), text: true),
            ]),
            row([
                iconButton("chevron.up", "Raise", target: self, action: #selector(layerUp), text: true),
                iconButton("chevron.down", "Lower", target: self, action: #selector(layerDown), text: true),
                iconButton("trash", "Delete", target: self, action: #selector(remove), text: true),
            ]),
        ])
        for view in [layerPanel.view, partMenu, objectStep] {
            view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        }
        layerPanel.view.widthAnchor.constraint(equalTo: layerContent.widthAnchor).isActive = true
        let alignment = row([
            iconButton("align.horizontal.left", "Align Left", target: self, action: #selector(alignLeft)),
            iconButton("align.horizontal.center", "Align Center", target: self, action: #selector(alignX)),
            iconButton("align.horizontal.right", "Align Right", target: self, action: #selector(alignRight)),
            iconButton("align.vertical.top", "Align Top", target: self, action: #selector(alignTop)),
            iconButton("align.vertical.center", "Align Middle", target: self, action: #selector(alignY)),
            iconButton("align.vertical.bottom", "Align Bottom", target: self, action: #selector(alignBottom)),
        ])
        alignment.spacing = 4
        let stepHeader = row([
            workflowInfo,
            iconButton("list.number", "Edit Steps", target: self, action: #selector(showSteps), text: true),
        ])
        workflowInfo.font = .systemFont(ofSize: 11)
        let stepsScroll = NSScrollView()
        stepsScroll.documentView = stepRows
        stepsScroll.hasVerticalScroller = true
        stepsScroll.drawsBackground = false
        stepRows.translatesAutoresizingMaskIntoConstraints = false
        stepRows.widthAnchor.constraint(equalTo: stepsScroll.contentView.widthAnchor).isActive = true
        stepsScroll.heightAnchor.constraint(equalToConstant: 68).isActive = true
        let stepEditor = WorkflowController(app: self)
        workflow = stepEditor
        let side = column([
            panelCard("Steps", column([stepHeader, stepsScroll, stepEditor.content])),
            panelCard("Layers", layerContent), panelCard("Transform", transforms), alignment,
        ])
        side.spacing = 5
        for v in side.arrangedSubviews { v.widthAnchor.constraint(equalTo: side.widthAnchor).isActive = true }
        let sideScroll = NSScrollView()
        sideScroll.documentView = side
        sideScroll.hasVerticalScroller = true
        sideScroll.drawsBackground = false
        side.translatesAutoresizingMaskIntoConstraints = false
        side.widthAnchor.constraint(equalTo: sideScroll.contentView.widthAnchor, constant: -8).isActive = true
        sideScroll.widthAnchor.constraint(equalToConstant: 320).isActive = true
        let center = row([rail, scroll, sideScroll])
        center.alignment = .top
        center.spacing = 10
        scroll.heightAnchor.constraint(equalTo: center.heightAnchor).isActive = true
        sideScroll.heightAnchor.constraint(equalTo: center.heightAnchor).isActive = true
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 1
        let machineBar = row([
            iconButton("cable.connector", "Identify", target: self, action: #selector(identify), text: true),
            iconButton(
                "tray.and.arrow.down", "Load Paper", target: self, action: #selector(loadPaper), text: true),
            iconButton(
                "tray.and.arrow.up", "Unload Paper", target: self, action: #selector(unloadPaper), text: true),
            iconButton("arrow.uturn.backward", "Load Last", target: self, action: #selector(loadLast), text: true),
            iconButton("house", "Default Position", target: self, action: #selector(returnHome), text: true),
            iconButton("info.circle", "Paper Status", target: self, action: #selector(paperStatus), text: true),
            iconButton(
                "slider.horizontal.3", "Mat & Machine", target: self, action: #selector(showMachine), text: true),
            iconButton("eye", "Preview", target: self, action: #selector(previewCut), text: true), cutButton,
            stopButton,
        ])
        stopButton.target = self
        stopButton.action = #selector(stopJob)
        inspector.orientation = .horizontal
        inspector.alignment = .centerY
        inspector.distribution = .fill
        inspector.wantsLayer = true
        inspector.layer?.backgroundColor = NSColor(calibratedWhite: 0.15, alpha: 1).cgColor
        inspector.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        let stack = column([top, inspector, center, machineBar, machineSummary, status])
        stack.spacing = 5
        let content = NSView()
        window.contentView = content
        pin(stack, in: content, inset: 10)
        for v in [top, inspector, center, machineBar, machineSummary, status] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
    func separator() -> NSView {
        let view = NSBox()
        view.boxType = .separator
        view.widthAnchor.constraint(equalToConstant: 1).isActive = true
        view.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return view
    }
    func transformRow(_ a: String, _ first: NSTextField, _ b: String, _ second: NSTextField) -> NSView {
        let row = self.row([label(a), first, label(b), second])
        first.widthAnchor.constraint(equalTo: second.widthAnchor).isActive = true
        first.setAccessibilityLabel(a == "W" ? "Width" : a)
        second.setAccessibilityLabel(b == "H" ? "Height" : b)
        return row
    }
    @objc func chooseTool(_ sender: NSButton) {
        tool = ["Move", "Hand", "Rotate", "Paper"][sender.tag]
        refresh()
        if tool == "Paper" && document.paper == nil { showPaper() }
    }
    @objc func resetAngle() {
        rotation.stringValue = "0"
        changeObject(rotation)
    }
    @objc func rotateLeft() { rotateSelection(-90) }
    func rotateSelection(_ degrees: Double) {
        let items = editableSelection
        guard let bounds = selectionBounds(items), !busy else { return }
        let changed = rotateArtworks(items, degrees: degrees, around: CGPoint(x: bounds.midX, y: bounds.midY))
        beginEdit("Rotate")
        for item in changed {
            if let index = document.artworks.firstIndex(where: { $0.id == item.id }) {
                document.artworks[index] = item
            }
        }
        refresh()
    }
    @objc func slideAngle() {
        rotation.stringValue = String(angleSlider.doubleValue)
        changeObject(rotation)
    }
    @objc func stepAngle() {
        rotation.stringValue = String(angleStepper.doubleValue)
        changeObject(rotation)
    }
    @objc func scaleObjects() {
        guard !busy, let percent = Double(scaleField.stringValue), percent.isFinite, 1...1000 ~= percent,
            let bounds = selectionBounds(editableSelection)
        else {
            say("Scale: 1–1000%")
            return
        }
        let rect = CGRect(
            x: bounds.minX, y: bounds.minY, width: bounds.width * percent / 100,
            height: bounds.height * percent / 100)
        let changes = resizeArtworks(editableSelection, from: bounds, to: rect)
        var next = document
        for item in changes {
            if let i = next.artworks.firstIndex(where: { $0.id == item.id }) { next.artworks[i] = item }
        }
        do {
            _ = try next.validated()
            beginEdit("Scale")
            document = next
            refresh()
        } catch { fail(error) }
        scaleField.stringValue = "100"
    }
    @objc func createPart() {
        guard !selection.isEmpty, !busy else {
            say("Select layers first")
            return
        }
        let alert = studioAlert()
        alert.messageText = "New Part"
        let name = NSTextField(string: "Part \(Set(document.artworks.compactMap(\.part)).count+1)")
        name.frame.size = NSSize(width: 240, height: 26)
        alert.accessoryView = name
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let title = String(name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            guard !title.isEmpty else { return }
            selectedEdit("New part") { $0.part = title }
        }
    }
    @objc func assignPart() {
        let name = partMenu.indexOfSelectedItem == 0 ? nil : partMenu.titleOfSelectedItem
        selectedEdit("Assign part") { $0.part = name }
    }
    @objc func splitPaths() {
        guard !busy, !editableSelection.isEmpty else { return }
        do {
            var next = document
            var ids = Set<UUID>()
            for original in editableSelection {
                let parts = try original.splitPaths(using: document.drawingCommands(for: original))
                guard parts.count > 1 else { continue }
                if let index = next.artworks.firstIndex(where: { $0.id == original.id }) {
                    next.artworks.replaceSubrange(index...index, with: parts)
                    ids.formUnion(parts.map(\.id))
                }
            }
            guard !ids.isEmpty else {
                say("This layer already contains one path")
                return
            }
            _ = try next.validated()
            beginEdit("Split paths")
            document = next
            selection = ids
            refresh()
        } catch { fail(error) }
    }
    @objc func layerUp() { moveLayer(1) }
    @objc func layerDown() { moveLayer(-1) }
    func moveLayer(_ delta: Int) {
        guard !busy, !selection.isEmpty else { return }
        beginEdit("Layer order")
        let indexes = document.artworks.indices.filter { selection.contains(document.artworks[$0].id) }
        for index in delta > 0 ? indexes.reversed().map({ $0 }) : indexes {
            let next = index + delta
            if document.artworks.indices.contains(next), !selection.contains(document.artworks[next].id) {
                document.artworks.swapAt(index, next)
            }
        }
        refresh()
    }
    @objc func selectStep(_ sender: NSButton) {
        guard document.steps.indices.contains(sender.tag), !busy else { return }
        currentStepID = document.steps[sender.tag].id
        refresh()
    }
    func refreshWorkspace() {
        layerPanel.reload()
        partMenu.removeAllItems()
        partMenu.addItem(withTitle: "Unassigned")
        partMenu.addItems(withTitles: Array(Set(document.artworks.compactMap(\.part))).sorted())
        let items = document.artworks.filter { selection.contains($0.id) }
        if let part = items.first?.part, items.allSatisfy({ $0.part == part }) {
            partMenu.selectItem(withTitle: part)
        }
        if Set(items.map(\.part)).count > 1 {
            partMenu.addItem(withTitle: "Mixed")
            partMenu.lastItem?.isEnabled = false
            partMenu.selectItem(at: partMenu.numberOfItems - 1)
        }
        partMenu.isEnabled = !editableSelection.isEmpty && !busy
        selectionInfo.stringValue = items.isEmpty ? "\(document.artworks.count) layers" : "\(items.count) selected"
        zoomLabel.stringValue = "\(Int(zoom*100))%"
        angleSlider.doubleValue = Double(rotation.stringValue) ?? 0
        angleStepper.doubleValue = angleSlider.doubleValue
        angleSlider.isEnabled = !editableSelection.isEmpty && !busy
        angleStepper.isEnabled = angleSlider.isEnabled
        scaleField.isEnabled = angleSlider.isEnabled
        for (index, button) in toolButtons.enumerated() {
            button.state = tool == ["Move", "Hand", "Rotate", "Paper"][index] ? .on : .off
        }
        stepRows.arrangedSubviews.forEach {
            stepRows.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for (index, step) in document.steps.enumerated() {
            let b = iconButton(
                step.tool == "Marker" ? "pencil.tip" : "scissors", "\(index+1)  \(step.name)", target: self,
                action: #selector(selectStep(_:)), text: true)
            if step.tool == "Marker" { b.image = inkChip(step.color) }
            b.tag = index
            b.setButtonType(.toggle)
            b.state = step.id == currentStepID ? .on : .off
            b.contentTintColor = studioColor(step.color)
            b.isEnabled = !busy
            b.alignment = .left
            stepRows.addArrangedSubview(b)
            b.widthAnchor.constraint(equalTo: stepRows.widthAnchor).isActive = true
        }
    }
}

final class LayerNode: NSObject {
    let id: UUID?
    let part: String?
    var children: [LayerNode] = []
    init(id: UUID? = nil, part: String? = nil) {
        self.id = id
        self.part = part
    }
}
final class LayerAction: NSButton { var node: LayerNode? }
final class LayerName: NSTextField { var node: LayerNode? }
final class LayerPanel: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    unowned let app: StudioApp
    let outline = NSOutlineView()
    let view = NSScrollView()
    var roots: [LayerNode] = []
    var updating = false
    var displayedDocument: StudioDocument?
    var displayedBusy = false
    var collapsed = Set<String>()
    init(app: StudioApp) {
        self.app = app
        super.init()
        let column = NSTableColumn(identifier: .init("layer"))
        column.width = 270
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.dataSource = self
        outline.delegate = self
        outline.allowsMultipleSelection = true
        outline.selectionHighlightStyle = .regular
        outline.backgroundColor = .clear
        outline.indentationPerLevel = 12
        outline.setAccessibilityLabel("Layers and parts")
        view.documentView = outline
        view.hasVerticalScroller = true
        view.drawsBackground = false
        view.heightAnchor.constraint(equalToConstant: 200).isActive = true
    }
    func reload() {
        updating = true
        defer { updating = false }
        if displayedDocument != app.document || displayedBusy != app.busy {
            displayedBusy = app.busy
            displayedDocument = app.document
            roots = []
            var folders: [String: LayerNode] = [:]
            for item in app.document.artworks.reversed() {
                let node = LayerNode(id: item.id)
                if let part = item.part {
                    if folders[part] == nil {
                        let folder = LayerNode(part: part)
                        folders[part] = folder
                        roots.append(folder)
                    }
                    folders[part]!.children.append(node)
                } else {
                    roots.append(node)
                }
            }
            outline.reloadData()
            for folder in roots where folder.id == nil && !collapsed.contains(folder.part ?? "") {
                outline.expandItem(folder)
            }
        }
        var selected = IndexSet()
        for row in 0..<outline.numberOfRows {
            if let node = outline.item(atRow: row) as? LayerNode, let id = node.id, app.selection.contains(id) {
                selected.insert(row)
            }
        }
        if selected != outline.selectedRowIndexes {
            outline.selectRowIndexes(selected, byExtendingSelection: false)
        }
    }
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? LayerNode)?.children.count ?? roots.count
    }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? LayerNode)?.id == nil
    }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? LayerNode)?.children ?? roots)[index]
    }
    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as? LayerNode)?.id == nil ? 28 : 44
    }
    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? LayerNode else { return nil }
        let name = LayerName(string: node.part ?? "")
        name.node = node
        name.target = self
        name.action = #selector(rename(_:))
        name.isBezeled = false
        name.drawsBackground = false
        name.font = .systemFont(ofSize: 12, weight: node.id == nil ? .semibold : .regular)
        name.setAccessibilityLabel("Layer name")
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let id = node.id, let artwork = app.document.artworks.first(where: { $0.id == id }) {
            name.stringValue = artwork.name
            name.isEnabled = !app.busy
            name.isEditable = !artwork.isLocked
            name.isSelectable = !artwork.isLocked
            let detail = NSTextField(
                labelWithString: artwork.hasPattern
                    ? "Pattern · "
                        + (artwork.recipe!.pattern == "Custom SVG"
                            ? (artwork.recipe?.customName ?? "Custom SVG") : artwork.recipe!.pattern)
                    : app.document.isPaperMask(artwork)
                        ? "Paper mask" : app.document.step(for: artwork).map { "\($0.tool) · \($0.name)" } ?? "")
            detail.font = .systemFont(ofSize: 10)
            detail.textColor = .secondaryLabelColor
            detail.attributedStringValue = inkText(detail.stringValue)
            let nameRow = inkField(name, color: artwork.fillColor ?? app.document.step(for: artwork)?.color)
            let title = studioStack([nameRow, detail], vertical: true, spacing: 1)
            nameRow.widthAnchor.constraint(equalTo: title.widthAnchor).isActive = true
            detail.widthAnchor.constraint(equalTo: title.widthAnchor).isActive = true
            detail.lineBreakMode = .byTruncatingTail
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let eye = LayerAction(title: "", target: self, action: #selector(toggleVisibility(_:)))
            eye.node = node
            eye.image = studioIcon(artwork.enabled ? "eye" : "eye.slash")
            eye.isBordered = false
            eye.toolTip = artwork.enabled ? "Hide Layer" : "Show Layer"
            eye.setAccessibilityLabel((eye.toolTip ?? "Visibility") + " " + artwork.name)
            eye.isEnabled = !app.busy
            let lock = LayerAction(title: "", target: self, action: #selector(toggleLock(_:)))
            lock.node = node
            lock.image = studioIcon(artwork.isLocked ? "lock.fill" : "lock.open")
            lock.isBordered = false
            lock.toolTip = artwork.isLocked ? "Unlock Layer" : "Lock Layer"
            lock.setAccessibilityLabel((lock.toolTip ?? "Lock") + " " + artwork.name)
            lock.isEnabled = !app.busy
            eye.widthAnchor.constraint(equalToConstant: 22).isActive = true
            lock.widthAnchor.constraint(equalToConstant: 22).isActive = true
            let picture = NSImageView(image: layerThumbnail(artwork, document: app.document))
            picture.setAccessibilityElement(false)
            picture.widthAnchor.constraint(equalToConstant: 38).isActive = true
            picture.heightAnchor.constraint(equalToConstant: 38).isActive = true
            let row = NSView()
            let stack = studioStack([eye, picture, title, lock], spacing: 6)
            stack.distribution = .fill
            title.setContentHuggingPriority(.defaultLow, for: .horizontal)
            pin(stack, in: row)
            return row
        }
        let icon = NSImageView(image: studioIcon("folder")!)
        icon.contentTintColor = .secondaryLabelColor
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        let row = NSView()
        pin(studioStack([icon, name]), in: row)
        return row
    }
    private func layerThumbnail(_ item: Artwork, document: StudioDocument) -> NSImage {
        let path = outlinePath(document.drawingCommands(for: item))
        let fill = item.fillColor.map(studioColor)
        let stroke = studioColor(document.step(for: item)?.color ?? "#222222")
        return NSImage(size: NSSize(width: 38, height: 38), flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            NSColor(white: 0.82, alpha: 1).setFill()
            for y in 0..<6 {
                for x in 0..<6 where (x + y).isMultiple(of: 2) {
                    rect.intersection(CGRect(x: x * 7, y: y * 7, width: 7, height: 7)).fill()
                }
            }
            guard !path.isEmpty else { return true }
            let bounds = path.bounds
            let scale = 32 / max(bounds.width, bounds.height, 0.01)
            var transform = AffineTransform()
            transform.translate(x: 19, y: 19)
            transform.scale(scale)
            transform.translate(x: -bounds.midX, y: -bounds.midY)
            let drawing = path.copy() as! NSBezierPath
            drawing.transform(using: transform)
            drawing.windingRule = .evenOdd
            if let fill {
                fill.withAlphaComponent(item.illustratorOpacity ?? 1).setFill()
                drawing.fill()
            }
            if item.illustratorOpacity == nil {
                stroke.setStroke()
                drawing.lineWidth = 1
                drawing.stroke()
            }
            return true
        }
    }
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !updating else { return }
        var ids = Set<UUID>()
        for row in outline.selectedRowIndexes {
            guard let node = outline.item(atRow: row) as? LayerNode else { continue }
            if let id = node.id { ids.insert(id) } else { ids.formUnion(node.children.compactMap(\.id)) }
        }
        app.selection = ids
        app.refresh()
    }
    func outlineViewItemDidCollapse(_ notification: Notification) {
        if !updating, let part = (notification.userInfo?["NSObject"] as? LayerNode)?.part {
            collapsed.insert(part)
        }
    }
    func outlineViewItemDidExpand(_ notification: Notification) {
        if !updating, let part = (notification.userInfo?["NSObject"] as? LayerNode)?.part {
            collapsed.remove(part)
        }
    }
    @objc func toggleVisibility(_ sender: LayerAction) { edit(sender.node, "Visibility") { $0.enabled.toggle() } }
    @objc func toggleLock(_ sender: LayerAction) { edit(sender.node, "Lock layer") { $0.locked = !$0.isLocked } }
    func edit(_ node: LayerNode?, _ action: String, _ mutation: (inout Artwork) -> Void) {
        guard !app.busy, let id = node?.id, let index = app.document.artworks.firstIndex(where: { $0.id == id })
        else { return }
        app.beginEdit(action)
        mutation(&app.document.artworks[index])
        app.refresh()
    }
    @objc func rename(_ sender: LayerName) {
        guard !app.busy, let node = sender.node else { return }
        let text = String(sender.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        guard !text.isEmpty else {
            app.refresh()
            return
        }
        if node.id != nil {
            edit(node, "Rename layer") { $0.name = text }
        } else {
            app.beginEdit("Rename part")
            for index in app.document.artworks.indices where app.document.artworks[index].part == node.part {
                app.document.artworks[index].part = text
            }
            app.refresh()
        }
    }
}
