import AppKit
import CoreText

func studioIcon(_ name: String, size: CGFloat = 16) -> NSImage? {
    if !name.hasPrefix("ph:") {
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(
            .init(pointSize: size, weight: .medium))
    }
    guard StudioIcons.ready, let glyph = StudioIcons.map[String(name.dropFirst(3))],
        let font = NSFont(name: "Phosphor", size: size)
    else { return NSImage(systemSymbolName: "square.dashed", accessibilityDescription: nil) }
    let image = NSImage(size: NSSize(width: size + 4, height: size + 4), flipped: false) { bounds in
        let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: NSColor.black])
        let dimensions = text.size()
        text.draw(
            at: CGPoint(x: (bounds.width - dimensions.width) / 2, y: (bounds.height - dimensions.height) / 2))
        return true
    }
    image.isTemplate = true
    return image
}
private enum StudioIcons {
    static let ready: Bool = {
        guard let url = Bundle.main.url(forResource: "Phosphor", withExtension: "ttf") else { return false }
        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }()
    static let map: [String: String] = {
        guard let url = Bundle.main.url(forResource: "phosphor", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [:] }
        return Dictionary(
            text.split(separator: "\n").compactMap { line -> (String, String)? in
                let pair = line.split(separator: "\t")
                guard pair.count == 2, let code = UInt32(pair[1], radix: 16), let scalar = Unicode.Scalar(code)
                else { return nil }
                return (String(pair[0]), String(scalar))
            }, uniquingKeysWith: { a, _ in a })
    }()
}
func iconButton(_ symbol: String, _ label: String, target: AnyObject?, action: Selector?, text: Bool = false)
    -> NSButton
{
    let button = NSButton(title: text ? label : "", target: target, action: action)
    button.image = studioIcon(symbol)
    button.imagePosition = text ? .imageLeading : .imageOnly
    button.bezelStyle = .texturedRounded
    button.controlSize = .regular
    button.toolTip = label
    button.setAccessibilityLabel(label)
    if !text { button.widthAnchor.constraint(equalToConstant: 32).isActive = true }
    button.heightAnchor.constraint(equalToConstant: 30).isActive = true
    return button
}
final class StudioStack: NSStackView { override var isFlipped: Bool { true } }
func studioStack(_ views: [NSView], vertical: Bool = false, spacing: CGFloat = 8) -> NSStackView {
    let stack = StudioStack(views: views)
    stack.orientation = vertical ? .vertical : .horizontal
    stack.spacing = spacing
    stack.alignment = vertical ? .leading : .centerY
    return stack
}
func pin(_ child: NSView, in parent: NSView, inset: CGFloat = 0) {
    parent.addSubview(child)
    child.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
        child.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: inset),
        child.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -inset),
        child.topAnchor.constraint(equalTo: parent.topAnchor, constant: inset),
        child.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -inset),
    ])
}
func panelCard(_ title: String, _ content: NSView) -> NSView {
    let heading = NSTextField(labelWithString: title.uppercased())
    heading.font = .systemFont(ofSize: 10, weight: .semibold)
    heading.textColor = .labelColor
    let stack = studioStack([heading, content], vertical: true, spacing: 5)
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(calibratedWhite: 0.20, alpha: 1).cgColor
    view.layer?.cornerRadius = 8
    view.layer?.borderWidth = 1
    view.layer?.borderColor = NSColor(calibratedWhite: 0.34, alpha: 1).cgColor
    pin(stack, in: view, inset: 8)
    content.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    return view
}

struct PatternPreset: Codable {
    var name: String
    var commands: [CutCommand]
    var source: Data?
}
let matrimDataDirectory: URL = {
    let fm = FileManager.default
    let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    let current = support.appendingPathComponent("Matrim Studio", isDirectory: true)
    let legacy = support.appendingPathComponent("Clipper Studio", isDirectory: true)
    guard !fm.fileExists(atPath: current.path), fm.fileExists(atPath: legacy.path) else { return current }
    let staging = support.appendingPathComponent(".matrim-import-\(UUID())")
    defer { try? fm.removeItem(at: staging) }
    do {
        try fm.copyItem(at: legacy, to: staging)
        try fm.moveItem(at: staging, to: current)
        return current
    } catch {
        return fm.fileExists(atPath: current.path) ? current : legacy
    }
}()

enum PatternLibrary {
    static var url: URL { matrimDataDirectory.appendingPathComponent("Patterns.json") }
    static func load() -> [PatternPreset] {
        guard let data = try? Data(contentsOf: url), data.count <= 30_000_000,
            let values = try? JSONDecoder().decode([PatternPreset].self, from: data)
        else { return [] }
        return values.filter {
            $0.commands.count <= 10000 && ($0.source?.count ?? 0) <= 5_000_000
                && (try? Artwork(name: $0.name, commands: $0.commands)) != nil
        }
    }
    static func save(_ preset: PatternPreset) throws {
        var values = load()
        values.removeAll { $0.name == preset.name }
        values.append(preset)
        let data = try JSONEncoder().encode(values)
        guard data.count <= 30_000_000 else { throw StudioError.message("Custom pattern library exceeds 30 MB") }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

func studioAlert() -> NSAlert {
    let alert = NSAlert()
    alert.icon = NSImage(size: NSSize(width: 1, height: 1))
    return alert
}

func inkChip(_ hex: String) -> NSImage {
    let image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { bounds in
        studioColor(hex).setFill()
        bounds.insetBy(dx: 1, dy: 1).fill()
        NSColor.gray.setStroke()
        NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1)).stroke()
        return true
    }
    image.accessibilityDescription = hex
    return image
}

func inkField(_ field: NSTextField, color: String?) -> NSView {
    guard let color else { return field }
    return studioStack([NSImageView(image: inkChip(color)), field], spacing: 3)
}

func inkText(_ text: String) -> NSAttributedString {
    let result = NSMutableAttributedString(string: text)
    let pattern = try! NSRegularExpression(pattern: "#(?:[0-9a-fA-F]{6})(?![0-9a-fA-F])")
    let source = text as NSString
    for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
        let attachment = NSTextAttachment()
        attachment.image = inkChip(source.substring(with: match.range))
        attachment.bounds = CGRect(x: 0, y: -2, width: 12, height: 12)
        let prefix = NSMutableAttributedString(attachment: attachment)
        prefix.append(NSAttributedString(string: " "))
        result.insert(prefix, at: match.range.location)
    }
    return result
}
