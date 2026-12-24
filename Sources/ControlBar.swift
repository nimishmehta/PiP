// The floating control bar. It is its own small panel that sits just outside the video,
// so it never covers the page. PiPController decides when it shows.

import AppKit

/// Round icon button that lights up under the pointer.
final class BarButton: NSButton {
    static let side: CGFloat = 28

    init(symbol: String, tip: String, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(config)
        self.target = target
        self.action = action
        toolTip = tip
        setAccessibilityLabel(tip)
        isBordered = false
        imagePosition = .imageOnly
        contentTintColor = .secondaryLabelColor
        wantsLayer = true
        layer?.cornerRadius = Self.side / 2
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { setHovered(isEnabled) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    func setHovered(_ on: Bool) {
        layer?.backgroundColor = on ? NSColor.white.withAlphaComponent(0.14).cgColor : nil
        contentTintColor = on ? .labelColor : .secondaryLabelColor
    }
}

/// Shows the short site name, and the full address while it is being edited.
final class AddressField: NSTextField {
    var onFocus: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        onFocus?()
        let ok = super.becomeFirstResponder()
        DispatchQueue.main.async { [weak self] in self?.currentEditor()?.selectAll(nil) }
        return ok
    }
}

/// Bar background. Dragging it moves the video window.
final class DragSurface: NSVisualEffectView {
    var onDrag: ((_ phase: NSEvent.EventType) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }   // holds focus so the address field doesn't take it unasked
    override func mouseDown(with event: NSEvent) { onDrag?(.leftMouseDown) }
    override func mouseDragged(with event: NSEvent) { onDrag?(.leftMouseDragged) }
    override func mouseUp(with event: NSEvent) { onDrag?(.leftMouseUp) }
}

final class ControlBar: NSPanel, NSTextFieldDelegate {
    static let height: CGFloat = 40

    let surface = DragSurface()
    let address = AddressField()
    private(set) var isEditing = false

    private let back: BarButton
    private var fullAddress = ""
    private let onSubmit: (String) -> Void
    private let onEditingChanged: () -> Void

    override var canBecomeKey: Bool { true }

    init(controller: PiPController, onSubmit: @escaping (String) -> Void, onEditingChanged: @escaping () -> Void) {
        self.onSubmit = onSubmit
        self.onEditingChanged = onEditingChanged
        back = BarButton(symbol: "chevron.left", tip: "Back", target: controller, action: #selector(PiPController.goBack))
        super.init(contentRect: NSRect(x: 0, y: 0, width: 360, height: Self.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true   // only typing an address takes keyboard focus
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        alphaValue = 0
        appearance = NSAppearance(named: .darkAqua)
        title = "PiP Controls"

        surface.material = .hudWindow
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.maskImage = Self.capsuleMask(radius: Self.height / 2)
        contentView = surface
        initialFirstResponder = surface

        let outline = OutlineView(radius: Self.height / 2, tint: .barTint)
        outline.frame = surface.bounds
        outline.autoresizingMask = [.width, .height]
        surface.addSubview(outline)

        address.isBordered = false
        address.drawsBackground = false
        address.focusRingType = .none
        address.font = .systemFont(ofSize: 12.5, weight: .medium)
        address.placeholderString = "Paste a link or search"
        address.setAccessibilityLabel("Address")
        address.usesSingleLineMode = true
        address.lineBreakMode = .byTruncatingTail
        address.cell?.isScrollable = true
        address.delegate = self
        address.setContentHuggingPriority(.defaultLow, for: .horizontal)
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        address.onFocus = { [weak self] in self?.beginEditing() }

        let layoutButton = BarButton(symbol: "rectangle.inset.bottomright.filled", tip: "Size and position",
                                     target: controller, action: #selector(PiPController.showLayoutMenu(_:)))
        let more = BarButton(symbol: "ellipsis", tip: "More", target: controller,
                             action: #selector(PiPController.showMoreMenu(_:)))
        let minimize = BarButton(symbol: "minus", tip: "Minimize (⌘M)", target: controller,
                                 action: #selector(PiPController.toggleMinimize))
        let close = BarButton(symbol: "xmark", tip: "Quit PiP (⌘Q)", target: controller,
                              action: #selector(PiPController.quit))

        let stack = NSStackView(views: [back, address, layoutButton, more, minimize, close])
        stack.spacing = 2
        stack.setCustomSpacing(6, after: back)
        stack.setCustomSpacing(8, after: address)
        stack.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: surface.centerYAnchor),
        ])
    }

    func update(address url: String, canGoBack: Bool) {
        fullAddress = url
        back.isEnabled = canGoBack
        if !isEditing { showShortAddress() }
    }

    func focusAddress() {
        makeKey()
        makeFirstResponder(address)
    }

    private func beginEditing() {
        guard !isEditing else { return }
        isEditing = true
        address.stringValue = fullAddress
        onEditingChanged()
    }

    private func endEditing() {
        guard isEditing else { return }
        isEditing = false
        showShortAddress()
        makeFirstResponder(surface)
        onEditingChanged()
    }

    private func showShortAddress() {
        let host = URL(string: fullAddress)?.host ?? ""
        address.stringValue = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let text = address.stringValue
            endEditing()
            onSubmit(text)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            endEditing()
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) { endEditing() }

    override func resignKey() {
        super.resignKey()
        endEditing()
    }

    private static func capsuleMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

extension NSColor {
    /// Keeps white icons readable when the bar sits over a bright window.
    static let barTint = NSColor(srgbRed: 0.07, green: 0.075, blue: 0.15, alpha: 0.62)
}

/// Hairline highlight, and optional tint, for a rounded shape. Ignores the mouse.
final class OutlineView: NSView {
    init(radius: CGFloat, tint: NSColor = .clear) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.backgroundColor = tint.cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        self.radius = radius
        layer?.cornerRadius = radius
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    var radius: CGFloat = 0 { didSet { layer?.cornerRadius = radius } }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
