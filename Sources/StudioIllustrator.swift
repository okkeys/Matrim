import AppKit

private struct IllustratorLayer: Decodable {
    let id: String, name: String, visible: Bool, preview: Data
}

private struct IllustratorPath: Decodable {
    let name: String, color: String, opacity: Double, commands: [CutCommand]
}

private func thumbnail(_ data: Data, size: CGFloat) -> NSImage? {
    guard let image = NSImage(data: data) else { return nil }
    let scale = size / max(image.size.width, image.size.height, 1)
    image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
    return image
}

extension StudioApp {
    func importIllustrator(_ url: URL, finished: @escaping () -> Void) {
        let arguments = ["illustrator", "--svg", url.path]
        say("Reading artboards…")
        runBackend(arguments) { data, error in
            guard let data, let boards = try? JSONDecoder().decode([String: [Data]].self, from: data)["boards"],
                !boards.isEmpty
            else {
                self.say(error ?? "Could not read artboards")
                finished()
                return
            }
            let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 60))
            for (i, board) in boards.enumerated() {
                picker.addItem(withTitle: "Artboard \(i+1)")
                picker.lastItem?.image = thumbnail(board, size: 54)
            }
            let alert = studioAlert()
            alert.messageText = "Choose an artboard"
            alert.informativeText = url.lastPathComponent
            alert.accessoryView = picker
            alert.addButton(withTitle: "Choose Layers")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: self.window) { response in
                guard response == .alertFirstButtonReturn else {
                    finished()
                    return
                }
                let number = picker.indexOfSelectedItem + 1
                let board = arguments + ["--board", String(number)]
                self.say("Reading layers on artboard \(number)…")
                self.runBackend(board) { data, error in
                    struct LayerList: Decodable { let layers: [IllustratorLayer] }
                    guard let data, let list = try? JSONDecoder().decode(LayerList.self, from: data) else {
                        self.say(error ?? "Could not read layers")
                        finished()
                        return
                    }
                    let stack = NSStackView()
                    stack.orientation = .vertical
                    stack.alignment = .leading
                    var buttons: [NSButton] = []
                    var ids = Set<String>()
                    for layer in list.layers.reversed() where ids.insert(layer.id).inserted {
                        let button = NSButton(checkboxWithTitle: layer.name, target: nil, action: nil)
                        button.state = layer.visible ? .on : .off
                        button.identifier = NSUserInterfaceItemIdentifier(layer.id)
                        buttons.append(button)
                        let picture = NSImageView(frame: NSRect(x: 0, y: 0, width: 48, height: 48))
                        picture.image = thumbnail(layer.preview, size: 48)
                        picture.widthAnchor.constraint(equalToConstant: 48).isActive = true
                        picture.heightAnchor.constraint(equalToConstant: 48).isActive = true
                        stack.addArrangedSubview(NSStackView(views: [picture, button]))
                    }
                    guard !buttons.isEmpty else {
                        self.say("This artboard has no painted layers")
                        finished()
                        return
                    }
                    stack.frame = NSRect(origin: .zero, size: stack.fittingSize)
                    let scroll = NSScrollView(
                        frame: NSRect(x: 0, y: 0, width: 320, height: min(345, stack.frame.height + 4)))
                    scroll.documentView = stack
                    scroll.hasVerticalScroller = true
                    let alert = studioAlert()
                    alert.messageText = "Import layers from artboard \(number)"
                    alert.accessoryView = scroll
                    alert.addButton(withTitle: "Import")
                    alert.addButton(withTitle: "Cancel")
                    alert.beginSheetModal(for: self.window) { response in
                        guard response == .alertFirstButtonReturn else {
                            finished()
                            return
                        }
                        let selected = buttons.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
                        guard !selected.isEmpty else {
                            self.say("No layers selected")
                            finished()
                            return
                        }
                        self.say("Converting artboard \(number) to editable paths…")
                        self.runBackend(board + ["--layers", selected.joined(separator: ",")]) { data, error in
                            defer { finished() }
                            do {
                                struct Drawing: Decodable { let paths: [IllustratorPath] }
                                guard let data else {
                                    throw StudioError.message(error ?? "Illustrator conversion failed")
                                }
                                let paths = try JSONDecoder().decode(Drawing.self, from: data).paths
                                guard !paths.isEmpty else {
                                    throw StudioError.message(
                                        "The selected layers contain no artwork on this artboard")
                                }
                                var next = self.document
                                var selection = Set<UUID>()
                                let colors = Set(paths.map(\.color)).sorted()
                                if next.artworks.isEmpty && next.steps.count == 1 && next.steps[0].name == "Step 1"
                                    && next.steps[0].tool == "Cutter"
                                {
                                    next.steps.removeAll()
                                }
                                for color in colors
                                where !next.steps.contains(where: { $0.tool == "Marker" && $0.color == color }) {
                                    next.steps.append(ToolStep(name: color, tool: "Marker", color: color))
                                }
                                for path in paths {
                                    var item = try Artwork(
                                        name: path.name + " · " + path.color, commands: path.commands)
                                    item.part = String(("Artboard \(number) · " + path.name).prefix(100))
                                    item.fillColor = path.color
                                    item.illustratorOpacity = path.opacity
                                    item.step =
                                        next.steps.first(where: { $0.tool == "Marker" && $0.color == path.color })?
                                        .id
                                    next.artworks.append(item)
                                    selection.insert(item.id)
                                }
                                _ = try next.validated()
                                self.beginEdit("Import Illustrator artboard")
                                self.document = next
                                self.selection = selection
                                self.currentStepID = next.steps.first?.id
                                self.refresh()
                                self.say("Imported artboard \(number) · \(paths.count) editable color paths")
                            } catch { self.fail(error) }
                        }
                    }
                }
            }
        }
    }
}
