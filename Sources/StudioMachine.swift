import AppKit

extension StudioApp {
    @objc func showMachine() {
        if machine == nil { machine = MachineController(app: self) }
        machine?.show()
    }
}
final class MachineController: NSObject {
    unowned let app: StudioApp
    let content = NSStackView()
    let templates = NSPopUpButton()
    init(app: StudioApp) {
        self.app = app
        super.init()
        templates.target = self
        templates.action = #selector(selectTemplate)
        templates.setAccessibilityLabel("Mat template")
        let save = iconButton(
            "plus", "Save Mat Template", target: self, action: #selector(saveTemplate), text: true)
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        content.addArrangedSubview(
            app.row([
                templates, save, app.shortField("Width · mm", app.matWidth),
                app.shortField("Height · mm", app.matHeight), app.shortField("Grid · mm", app.grid),
            ]))
        content.addArrangedSubview(
            app.row([
                app.shortField("USB", app.port, 160), app.identifyButton, app.label("Passes"), app.passes,
                app.info,
            ]))
        app.passes.widthAnchor.constraint(equalToConstant: 45).isActive = true
        app.info.maximumNumberOfLines = 2
        app.info.font = .systemFont(ofSize: 11)
    }
    func show() {
        templates.removeAllItems()
        templates.addItems(withTitles: MatTemplate.all().map(\.name))
        let current =
            app.document.matTemplate ?? MatTemplate.all().first(where: {
                abs($0.width - app.document.matWidth) < 0.001 && abs($0.height - app.document.matHeight) < 0.001
            })?.name ?? "Custom dimensions"
        if templates.item(withTitle: current) == nil { templates.addItem(withTitle: current) }
        templates.selectItem(withTitle: current)
        app.inspect("Mat & Machine", content) { [unowned self] in self.app.changeSettings() }
    }
    @objc func selectTemplate() {
        guard !app.busy, let mat = MatTemplate.all().first(where: { $0.name == templates.titleOfSelectedItem })
        else { return }
        var next = app.document
        next.matWidth = mat.width
        next.matHeight = mat.height
        next.matTemplate = mat.name
        next.grid = mat.grid ?? 25.4
        do {
            _ = try next.validated()
            app.beginEdit("Mat template")
            app.document = next
            app.refresh()
            app.fit()
        } catch {
            app.fail(error)
            show()
        }
    }
    @objc func saveTemplate() {
        guard !app.busy, let width = Double(app.matWidth.stringValue),
            let height = Double(app.matHeight.stringValue)
        else { return }
        let alert = studioAlert()
        alert.messageText = "Save Mat Template"
        let name = NSTextField(string: "Custom mat")
        name.frame.size = NSSize(width: 260, height: 26)
        alert.accessoryView = name
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let template = MatTemplate(
                name: name.stringValue, width: width, height: height, grid: app.grid.doubleValue)
            try MatTemplate.save(template)
            app.changeSettings()
            app.document.matTemplate = template.name
            app.dirty = true
            app.refresh()
            show()
        } catch { app.fail(error) }
    }

}

extension StudioApp {
    @objc func showPaper() {
        guard !busy else { return }
        let editor = PaperEditor(app: self)
        editor.present()
    }
}

private final class PaperEditor: NSObject {
    let app: StudioApp
    let preset = NSPopUpButton(), shape = NSPopUpButton()
    let width = NSTextField(), height = NSTextField(), x = NSTextField(), y = NSTextField()
    let sizes: [(String, Double, Double)] = [
        ("US Letter", 8.5, 11), ("US Legal", 8.5, 14), ("A4", 210 / 25.4, 297 / 25.4),
        ("A5", 148 / 25.4, 210 / 25.4), ("4 × 6 in", 4, 6), ("5 × 7 in", 5, 7), ("6 × 6 in", 6, 6),
        ("12 × 12 in", 12, 12),
    ]
    init(app: StudioApp) {
        self.app = app
        super.init()
    }
    @objc func choose() {
        let i = preset.indexOfSelectedItem - 1
        guard sizes.indices.contains(i) else { return }
        width.doubleValue = sizes[i].1
        height.doubleValue = sizes[i].2
    }
    func present() {
        preset.addItems(withTitles: ["Custom"] + sizes.map { $0.0 })
        preset.target = self
        preset.action = #selector(choose)
        shape.addItems(withTitles: ["Rectangle", "Oval"])
        let paper = app.document.paper
        shape.selectItem(withTitle: paper?.shape ?? "Rectangle")
        width.doubleValue = (paper?.width ?? 215.9) / 25.4
        height.doubleValue = (paper?.height ?? 279.4) / 25.4
        x.doubleValue = (paper?.x ?? 0) / 25.4
        y.doubleValue = (paper?.y ?? 0) / 25.4
        if let size = sizes.first(where: {
            abs(width.doubleValue - $0.1) < 0.00001 && abs(height.doubleValue - $0.2) < 0.00001
        }) {
            preset.selectItem(withTitle: size.0)
        }
        let remove = app.button("Remove", #selector(removeGuide))
        remove.target = self
        remove.isEnabled = paper != nil
        let stack = app.column([
            app.row([preset, shape, remove]),
            app.row([
                app.shortField("Width · in", width), app.shortField("Height · in", height),
                app.shortField("Left · in", x), app.shortField("Top · in", y),
            ]),
        ])
        app.inspect("Paper", stack) {
            let values = [self.x, self.y, self.width, self.height].compactMap {
                Double($0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            guard values.count == 4 else {
                self.app.say("Enter four inch measurements.")
                return
            }
            var next = self.app.document
            next.paper = PaperGuide(
                shape: self.shape.titleOfSelectedItem ?? "Rectangle", x: values[0] * 25.4, y: values[1] * 25.4,
                width: values[2] * 25.4, height: values[3] * 25.4)
            do {
                _ = try next.validated()
                self.app.beginEdit("Paper guide")
                self.app.document = next
                self.app.tool = "Paper"
                self.app.closeInspector()
                self.app.refresh()
            } catch { self.app.fail(error) }
        }
    }
    @objc func removeGuide() {
        guard !app.busy else { return }
        app.beginEdit("Remove guide")
        app.document.paper = nil
        app.closeInspector()
        app.refresh()
    }
}
