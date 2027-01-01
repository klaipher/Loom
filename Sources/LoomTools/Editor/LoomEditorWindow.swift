public import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

final class HairlineSeparatorView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesign.separator(dark: dark).cgColor
    }
}

final class EmptyHintView: NSView {
    private let iconView = NSImageView()
    private let titleLabel: NSTextField
    private let subtitleLabel: NSTextField

    init(icon: String, title: String, subtitle: String) {
        titleLabel = NSTextField(labelWithString: title)
        subtitleLabel = NSTextField(wrappingLabelWithString: subtitle)
        super.init(frame: .zero)
        wantsLayer = true
        if let sym = EditorDesign.symbolImage(icon, pointSize: 22, weight: .regular) {
            iconView.image = sym
            if #available(macOS 10.14, *) { iconView.contentTintColor = .tertiaryLabelColor }
        }
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.alignment = .center
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.alignment = .center
        let stack = NSStackView(views: [iconView, titleLabel, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let leading = stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24)
        let trailing = stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -24)
        leading.priority = .init(999)
        trailing.priority = .init(999)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            leading,
            trailing,
        ])
        applyColor()
    }

    required init?(coder: NSCoder) { fatalError() }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColor()
    }

    private func applyColor() {
        let dark = effectiveAppearance.loomIsDark
        layer?.backgroundColor = EditorDesign.editorBackground(dark: dark).cgColor
    }
}

@MainActor
public enum LoomEditorWindow {
    @discardableResult
    public static func present(_ config: LoomEditorConfiguration) -> NSWindow {
        let editor = LoomEditorView(config)
        return EditorDocumentWindow.present(editor, title: config.title, minimum: NSSize(width: 900, height: 520), autosaveName: "LoomEditor") {
            editor.releasePreviewRuntime()
        }
    }
}

final class EditorDocumentWindow: NSWindow {
    private static var windows: [EditorDocumentWindow] = []
    private var onClose: (@MainActor () -> Void)?
    private var isBrowser = false

    static func present(_ content: NSView, title: String, minimum: NSSize, autosaveName: String, onClose: @escaping @MainActor () -> Void) -> NSWindow {
        let window = EditorDocumentWindow(contentRect: content.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.configureEditorStyle()
        window.title = "Loom · \(title)"
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = minimum
        window.isBrowser = content is LoomEditorBrowserView
        window.contentView = content
        window.setFrameAutosaveName(autosaveName)
        window.center()
        window.onClose = onClose
        windows.removeAll { $0.isBrowser == window.isBrowser && !$0.isVisible }
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        if let editor = (content as? LoomEditorBrowserView)?.editor { window.title = "Loom · \(editor.title)" }
        return window
    }

    override func close() {
        super.close()
        guard let onClose else { return }
        self.onClose = nil
        onClose()
        Self.windows.removeAll { $0 === self || ($0.isBrowser == self.isBrowser && !$0.isVisible) }
        contentView = nil
    }
}

extension Value {
    var literal: String {
        switch self {
        case .null: return "nil"
        case let .bool(b): return b ? "true" : "false"
        case let .int(i): return String(i)
        case let .double(d): return String(d)
        case let .string(s): return "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
        case let .list(l): return "[" + l.map { $0.literal }.joined(separator: ", ") + "]"
        case let .record(r): return r.isEmpty ? "[:]" : "[" + r.sorted(by: { $0.key < $1.key }).map { "\"\($0.key)\": \($0.value.literal)" }.joined(separator: ", ") + "]"
        case let .spans(s): return s.asValueList().literal
        }
    }
}
