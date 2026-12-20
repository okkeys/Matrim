import AppKit

extension StudioApp {
    @objc func showSteps() {
        guard let workflow else { return }
        workflow.content.isHidden.toggle()
        workflow.reload()
    }
    @objc func assignStep() {
        guard document.steps.indices.contains(objectStep.indexOfSelectedItem) else { return }
        let id = document.steps[objectStep.indexOfSelectedItem].id
        currentStepID = id
        selectedEdit("Assign step") {
            $0.step = id
            $0.explicitMarkerAssignment = true
        }
    }
}

final class WorkflowController: NSObject {
    unowned let app: StudioApp
    let content = NSStackView()
    let name = NSTextField(string: "")
    let tool = NSPopUpButton()
    let color = NSColorWell()
    let enabled = NSButton(checkboxWithTitle: "Enabled", target: nil, action: nil)
    var buttons: [NSButton] = []

    init(app: StudioApp) {
        self.app = app
        super.init()
        func button(_ symbol: String, _ title: String, _ selector: Selector) -> NSButton {
            let b = iconButton(symbol, title, target: self, action: selector, text: false)
            buttons.append(b)
            return b
        }
        tool.setAccessibilityLabel("Step tool")
        tool.addItems(withTitles: ["Cutter", "Marker"])
        tool.target = self
        tool.action = #selector(apply)
        name.target = self
        name.action = #selector(apply)
        name.setAccessibilityLabel("Step name")
        color.target = self
        color.action = #selector(apply)
        color.setAccessibilityLabel("Marker preview color")
        color.widthAnchor.constraint(equalToConstant: 32).isActive = true
        enabled.target = self
        enabled.action = #selector(apply)
        let edit = app.row([name, tool, color])
        name.widthAnchor.constraint(equalToConstant: 112).isActive = true
        let ordering = app.row([
            button("plus", "Add", #selector(add)), button("trash", "Remove", #selector(remove)),
            button("chevron.up", "Up", #selector(up)), button("chevron.down", "Down", #selector(down)),
        ])
        let assign = button("square.stack.3d.up", "Assign Layers", #selector(assign))
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        content.addArrangedSubview(edit)
        content.addArrangedSubview(app.row([ordering, assign, enabled]))
        content.isHidden = true
    }
    func reload() {
        guard let index = app.document.steps.firstIndex(where: { $0.id == app.currentStepID }) else { return }
        let step = app.document.steps[index]
        name.stringValue = step.name
        tool.selectItem(withTitle: step.tool)
        color.color = studioColor(step.color)
        color.isEnabled = step.tool == "Marker" && !app.busy
        enabled.state = step.enabled ? .on : .off
        name.isEnabled = !app.busy
        tool.isEnabled = !app.busy
        enabled.isEnabled = !app.busy
        buttons.forEach { $0.isEnabled = !app.busy }
    }
    @objc func add() {
        guard !app.busy, app.document.steps.count < 100 else { return }
        app.beginEdit("Add step")
        let step = ToolStep(name: "Step \(app.document.steps.count+1)", tool: "Marker", color: "#2255CC")
        app.document.steps.append(step)
        app.currentStepID = step.id
        app.refresh()
    }
    @objc func remove() {
        guard !app.busy, app.document.steps.count > 1, let id = app.currentStepID else { return }
        app.beginEdit("Remove step")
        app.document.steps.removeAll { $0.id == id }
        let replacement = app.document.steps[0].id
        for i in app.document.artworks.indices where app.document.artworks[i].step == id {
            app.document.artworks[i].step = replacement
        }
        app.currentStepID = replacement
        app.refresh()
    }
    @objc func apply() {
        guard !app.busy, let index = app.document.steps.firstIndex(where: { $0.id == app.currentStepID }),
            let rgb = color.color.usingColorSpace(.sRGB)
        else { return }
        app.beginEdit("Step settings")
        app.document.steps[index].name = name.stringValue.isEmpty ? "Step \(index+1)" : name.stringValue
        app.document.steps[index].tool = tool.titleOfSelectedItem ?? "Cutter"
        app.document.steps[index].color = String(
            format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
            Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
        app.document.steps[index].enabled = enabled.state == .on
        app.refresh()
    }
    func reorder(_ delta: Int) {
        guard !app.busy, let index = app.document.steps.firstIndex(where: { $0.id == app.currentStepID }),
            app.document.steps.indices.contains(index + delta)
        else { return }
        app.beginEdit("Reorder steps")
        app.document.steps.swapAt(index, index + delta)
        app.refresh()
    }
    @objc func up() { reorder(-1) }
    @objc func down() { reorder(1) }
    @objc func assign() {
        guard let id = app.currentStepID else { return }
        app.selectedEdit("Assign step") {
            $0.step = id
            $0.explicitMarkerAssignment = true
        }
    }
}
