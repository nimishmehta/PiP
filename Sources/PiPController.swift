// The always-on-top window: page, hover controls, sizes, docking and minimizing.

import AppKit
import WebKit

enum Corner: Int, CaseIterable {
    case topLeft = 0, topRight, bottomLeft, bottomRight

    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }
    var title: String { ["Top Left", "Top Right", "Bottom Left", "Bottom Right"][rawValue] }
    var symbol: String {
        "rectangle.inset." + ["topleft", "topright", "bottomleft", "bottomright"][rawValue] + ".filled"
    }

    /// A rectangle of `size` tucked into this corner of `area`.
    func place(_ size: NSSize, in area: NSRect) -> NSRect {
        NSRect(x: isLeft ? area.minX : area.maxX - size.width,
               y: isTop ? area.maxY - size.height : area.minY,
               width: size.width, height: size.height)
    }
}

enum SizePreset: Int, CaseIterable {
    case small = 0, medium, large

    var title: String { ["Small", "Medium", "Large"][rawValue] }
    var size: NSSize {   // 16:9
        [NSSize(width: 384, height: 216), NSSize(width: 512, height: 288), NSSize(width: 768, height: 432)][rawValue]
    }
}

private enum Defaults {
    static let url = "pip.lastURL"
    static let corner = "pip.corner"
    static let frame = "pip.frame"
}

private let edgeMargin: CGFloat = 16
private let snapDistance: CGFloat = 90
private let throwSpeed: CGFloat = 900   // points per second
private let videoRadius: CGFloat = 14
private let barGap: CGFloat = 8
private let pillSize = NSSize(width: 220, height: 40)
private let smallestVideo = NSSize(width: 256, height: 144)

/// Floats above every app without taking focus from the one in use, and still accepts typing.
final class PiPWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// Sees mouse events first. Returning true keeps one from the page.
    var intercept: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if intercept?(event) != true { super.sendEvent(event) }
    }
}

/// Reports the pointer entering the video, even while another app is active.
final class HoverView: NSView {
    var onEnter: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override func mouseEntered(with event: NSEvent) { onEnter?() }
}

final class PiPController: NSObject, NSWindowDelegate, NSMenuItemValidation,
                           WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let window: PiPWindow
    let webView: WKWebView
    let pageDrag = PageDrag()

    private var bar: ControlBar!
    private let content = HoverView(frame: NSRect(origin: .zero, size: SizePreset.medium.size))
    private let outline = OutlineView(radius: videoRadius)
    private let progress = NSView()
    private let pill = NSVisualEffectView()
    private let pillLabel = NSTextField(labelWithString: "PiP")

    private var corner: Corner
    private var isMinimized = false
    private var restoreFrame: NSRect?
    private var isBuiltInPage = false
    private var observers: [NSKeyValueObservation] = []

    private var barTimer: Timer?
    private var barHideAt = Date.distantPast
    private var drag: (mouse: NSPoint, origin: NSPoint)?
    private var trail: [(time: TimeInterval, at: NSPoint)] = []   // recent pointer positions, for throws

    private var animates: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override init() {
        let defaults = UserDefaults.standard
        corner = (defaults.object(forKey: Defaults.corner) as? Int).flatMap(Corner.init(rawValue:)) ?? .bottomRight

        let config = WKWebViewConfiguration()
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = true
        // Full screen fills the PiP window instead of the display (see FullscreenShim.swift)
        config.preferences.isElementFullscreenEnabled = false
        config.userContentController.addUserScript(WKUserScript(
            source: FullscreenShim.source, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        pageDrag.install(in: config)
        webView = PageView(frame: content.bounds, configuration: config)
        webView.customUserAgent =
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        webView.allowsBackForwardNavigationGestures = true

        window = PiPWindow(contentRect: content.frame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        super.init()

        config.userContentController.add(self, name: Pages.openMessage)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        bar = ControlBar(controller: self,
                         onSubmit: { [weak self] in self?.open($0) },
                         onEditingChanged: { [weak self] in self?.barEditingChanged() })
        bar.surface.onDrag = { [weak self] in self?.dragged($0) }
        window.intercept = { [weak self] in self?.pageDrag.handle($0) ?? false }
        pageDrag.alwaysMoves = { [weak self] in self?.isMinimized ?? false }
        pageDrag.onBegin = { [weak self] in self?.beginDrag(from: $0); self?.hideBar() }
        pageDrag.onMove = { [weak self] in self?.continueDrag() }
        pageDrag.onEnd = { [weak self] in self?.endDrag() }

        configureWindow()
        buildContent()
        observePage()

        let saved = NSRectFromString(defaults.string(forKey: Defaults.frame) ?? "")
        if saved.width >= smallestVideo.width, saved.height >= smallestVideo.height,
           let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersects(saved) }) {
            window.setFrame(fit(saved, on: screen), display: false)
        } else {
            window.setFrame(corner.place(window.frame.size, in: dockArea()), display: false)
        }

        if let last = defaults.string(forKey: Defaults.url), !last.isEmpty { open(last) } else { showStartPage() }
    }

    // MARK: Setup

    private func configureWindow() {
        window.title = "PiP"
        window.isFloatingPanel = true   // must come before `level`, which it resets
        window.level = .statusBar
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.minSize = smallestVideo
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(self, selector: #selector(bringToFront), name: name, object: nil)
        }
    }

    private func buildContent() {
        content.wantsLayer = true
        content.layer?.cornerRadius = videoRadius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        content.layer?.backgroundColor = NSColor.black.cgColor
        content.onEnter = { [weak self] in self?.showBar() }
        window.contentView = content

        webView.frame = content.bounds
        webView.autoresizingMask = [.width, .height]
        content.addSubview(webView)

        progress.wantsLayer = true
        progress.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        progress.autoresizingMask = [.minYMargin]
        content.addSubview(progress)

        buildPill()
        pill.frame = content.bounds
        pill.autoresizingMask = [.width, .height]
        content.addSubview(pill)

        outline.frame = content.bounds
        outline.autoresizingMask = [.width, .height]
        content.addSubview(outline)
    }

    private func buildPill() {
        pill.material = .hudWindow
        pill.blendingMode = .behindWindow
        pill.state = .active
        pill.isHidden = true

        let tint = OutlineView(radius: pillSize.height / 2, tint: .barTint)
        tint.frame = pill.bounds
        tint.autoresizingMask = [.width, .height]
        pill.addSubview(tint)

        let icon = NSImageView(image: NSImage(systemSymbolName: "pip.fill", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .controlAccentColor
        pillLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        pillLabel.lineBreakMode = .byTruncatingTail
        pillLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        pillLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let restore = BarButton(symbol: "arrow.up.left.and.arrow.down.right", tip: "Restore (⌘M)",
                                target: self, action: #selector(toggleMinimize))

        let stack = NSStackView(views: [icon, pillLabel, restore])
        stack.spacing = 8
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        pill.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(pillClicked)))
    }

    @objc private func pillClicked() { if !pageDrag.didMove { toggleMinimize() } }

    private func observePage() {
        observers = [
            webView.observe(\.url) { [weak self] _, _ in self?.pageChanged() },
            webView.observe(\.canGoBack) { [weak self] _, _ in self?.pageChanged() },
            webView.observe(\.title) { [weak self] view, _ in
                self?.pillLabel.stringValue = view.title.flatMap { $0.isEmpty ? nil : $0 } ?? "PiP"
            },
            webView.observe(\.estimatedProgress) { [weak self] _, _ in self?.updateProgress() },
            webView.observe(\.isLoading) { [weak self] _, _ in self?.updateProgress() },
        ]
    }

    // MARK: Page

    var pageURL: URL? { webView.url.flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil } }

    private func pageChanged() {
        if let url = pageURL { UserDefaults.standard.set(url.absoluteString, forKey: Defaults.url) }
        bar.update(address: pageURL?.absoluteString ?? "", canGoBack: webView.canGoBack)
    }

    private func updateProgress() {
        let width = content.bounds.width * webView.estimatedProgress
        progress.frame = NSRect(x: 0, y: content.bounds.height - 2, width: width, height: 2)
        progress.isHidden = !webView.isLoading || isBuiltInPage || isMinimized
    }

    func open(_ raw: String) {
        guard let url = Self.address(from: raw) else { return }
        isBuiltInPage = false
        webView.load(URLRequest(url: url))
        window.makeFirstResponder(webView)
    }

    /// A web address as typed, or a search for anything that isn't one.
    static func address(from raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://"), let url = URL(string: text) { return url }
        if !text.contains(" "), !text.contains("://") {
            if lower.hasPrefix("localhost") || lower.hasPrefix("127.0.0.1") { return URL(string: "http://" + text) }
            if text.contains("."), let url = URL(string: "https://" + text), url.host != nil { return url }
        }
        var search = URLComponents(string: "https://www.google.com/search")!
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        return search.url
    }

    private func showBuiltIn(_ html: String) {
        isBuiltInPage = true
        webView.loadHTMLString(html, baseURL: nil)
    }

    @objc func showStartPage() {
        UserDefaults.standard.removeObject(forKey: Defaults.url)
        showBuiltIn(Pages.start)
    }

    @objc func goBack() { isBuiltInPage = false; webView.goBack() }
    @objc func reloadPage() { if !isBuiltInPage { webView.reload() } }
    @objc func openInBrowser() { if let url = pageURL { NSWorkspace.shared.open(url) } }

    @objc func focusAddress() {
        if isMinimized { toggleMinimize() }
        window.orderFrontRegardless()
        showBar()
        bar.focusAddress()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only the built-in pages may use this, not websites
        guard isBuiltInPage, message.frameInfo.isMainFrame, pageURL == nil, let text = message.body as? String else { return }
        open(text)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        // Cancelled by a newer load, or turned into a download or media stream: not failures
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && [102, 204].contains(e.code)) { return }
        let address = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString ?? ""
        showBuiltIn(Pages.failed(address: address, reason: e.localizedDescription))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    /// Links that want a new tab open here instead.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }

    // MARK: Hover controls

    private func showBar(for seconds: TimeInterval = 0.5) {
        guard !isMinimized, window.isVisible else { return }
        barHideAt = max(barHideAt, Date().addingTimeInterval(seconds))
        guard barTimer == nil else { return }
        bar.sizes.selected = SizePreset.allCases.first { $0.size == window.frame.size }
        if bar.parent == nil {
            placeBar()
            window.addChildWindow(bar, ordered: .above)
        }
        fadeBar(to: 1)
        barTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.checkBar() }
    }

    /// Stays while the pointer is on the video or the bar, or while an address is being typed.
    private func checkBar() {
        let mouse = NSEvent.mouseLocation
        let reach = window.frame.contains(mouse) || bar.frame.insetBy(dx: -8, dy: -barGap - 2).contains(mouse)
        if reach || bar.isEditing || drag != nil {
            barHideAt = max(barHideAt, Date().addingTimeInterval(0.5))
        } else if Date() > barHideAt {
            hideBar()
        }
    }

    private func hideBar(now: Bool = false) {
        barTimer?.invalidate()
        barTimer = nil
        barHideAt = .distantPast
        fadeBar(to: 0, now: now) { [weak self] in
            guard let self, self.barTimer == nil else { return }   // shown again meanwhile
            self.window.removeChildWindow(self.bar)
            self.bar.orderOut(nil)
        }
    }

    private func fadeBar(to alpha: CGFloat, now: Bool = false, done: @escaping () -> Void = {}) {
        guard !now else { bar.alphaValue = alpha; return done() }
        NSAnimationContext.runAnimationGroup({
            $0.duration = animates ? 0.18 : 0
            bar.animator().alphaValue = alpha
        }, completionHandler: done)
    }

    private func barEditingChanged() { if bar.isEditing { showBar() } }

    /// Above the video if there is room, below it otherwise, and inside it as a last resort.
    private func placeBar() {
        let video = window.frame
        let area = (window.screen ?? NSScreen.main)?.visibleFrame ?? video
        let width = min(max(video.width, 320), 460)
        let x = min(max(video.midX - width / 2, area.minX + 4), area.maxX - width - 4)
        let height = ControlBar.height
        var y = video.maxY + barGap
        if y + height > area.maxY { y = video.minY - barGap - height }
        if y < area.minY { y = video.maxY - barGap - height }
        bar.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
    }

    private func dragged(_ phase: NSEvent.EventType) {
        switch phase {
        case .leftMouseDown: beginDrag(from: pageDrag.pointer())
        case .leftMouseDragged: continueDrag()
        default: endDrag()
        }
    }

    private func beginDrag(from mouse: NSPoint) {
        // Catch the window if it is still gliding to a corner
        NSAnimationContext.runAnimationGroup { $0.duration = 0; window.animator().setFrame(window.frame, display: true) }
        drag = (mouse, window.frame.origin)
        trail = []
    }

    private func continueDrag() {
        guard let drag else { return }
        let mouse = pageDrag.pointer(), now = ProcessInfo.processInfo.systemUptime
        trail = trail.filter { now - $0.time < 0.1 } + [(now, mouse)]
        window.setFrameOrigin(NSPoint(x: drag.origin.x + mouse.x - drag.mouse.x,
                                      y: drag.origin.y + mouse.y - drag.mouse.y))
    }

    private func endDrag() {
        guard drag != nil else { return }
        drag = nil
        let now = ProcessInfo.processInfo.systemUptime
        var throwBy = NSPoint.zero
        if let first = trail.first, let last = trail.last, now - last.time < 0.05, last.time - first.time > 0.01 {
            let seconds = CGFloat(last.time - first.time)
            let speed = NSPoint(x: (last.at.x - first.at.x) / seconds, y: (last.at.y - first.at.y) / seconds)
            if hypot(speed.x, speed.y) > throwSpeed { throwBy = NSPoint(x: speed.x * 0.25, y: speed.y * 0.25) }
        }
        settle(throwBy: throwBy)
    }

    // MARK: Size and position

    /// The visible screen area the window can use, inside a small margin.
    private func dockArea(on screen: NSScreen? = nil) -> NSRect {
        ((screen ?? window.screen ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame).insetBy(dx: edgeMargin, dy: edgeMargin)
    }

    private func fit(_ frame: NSRect, on screen: NSScreen? = nil) -> NSRect {
        let area = dockArea(on: screen)
        var f = frame
        f.size.width = min(f.width, area.width)
        f.size.height = min(f.height, area.height)
        f.origin.x = min(max(f.minX, area.minX), area.maxX - f.width)
        f.origin.y = min(max(f.minY, area.minY), area.maxY - f.height)
        return f
    }

    private func move(to frame: NSRect) {
        window.setFrame(frame, display: true, animate: animates)
        saveFrame()
        if bar.parent != nil { placeBar() }
    }

    private func setCorner(_ new: Corner) {
        corner = new
        UserDefaults.standard.set(new.rawValue, forKey: Defaults.corner)
    }

    @objc func cornerChosen(_ item: NSMenuItem) {
        setCorner(Corner(rawValue: item.tag) ?? .bottomRight)
        move(to: corner.place(window.frame.size, in: dockArea()))
    }

    @objc func sizeChosen(_ item: NSMenuItem) { resize(to: SizePreset(rawValue: item.tag) ?? .medium) }

    func resize(to preset: SizePreset) {
        if isMinimized { toggleMinimize() }
        move(to: fit(corner.place(preset.size, in: window.frame)))
        showBar(for: 2.5)   // the bar moves with the window, so leave time to follow it
    }

    /// After a drag: a throw goes to the corner it was aimed at, a drop near a corner snaps to it,
    /// and a drop anywhere else stays there.
    private func settle(throwBy: NSPoint) {
        let mouse = pageDrag.pointer()
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }   // where the user let go
        let area = dockArea(on: screen), dropped = window.frame, thrown = throwBy != .zero
        let now = dropped.offsetBy(dx: throwBy.x, dy: throwBy.y)
        func distance(_ c: Corner) -> CGFloat {
            let f = c.place(now.size, in: area)
            return hypot(f.minX - now.minX, f.minY - now.minY)
        }
        let nearest = Corner.allCases.min { distance($0) < distance($1) }!
        setCorner(nearest)
        let target = thrown || distance(nearest) < snapDistance ? nearest.place(now.size, in: area) : fit(dropped, on: screen)
        NSAnimationContext.runAnimationGroup({
            $0.duration = animates ? 0.28 : 0
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            window.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            guard let self, self.drag == nil else { return }
            self.saveFrame()
            self.showBar(for: 1)
            if self.bar.parent != nil { self.placeBar() }
        })
    }

    // MARK: Minimize

    @objc func toggleMinimize() {
        if isMinimized {
            isMinimized = false
            window.styleMask.insert(.resizable)
            // The pill may have been moved, so grow back from where it is now
            let size = restoreFrame?.size ?? SizePreset.medium.size
            window.setFrame(fit(corner.place(size, in: window.frame)), display: true, animate: animates)
            window.minSize = smallestVideo
            webView.frame = content.bounds
            webView.autoresizingMask = [.width, .height]
            setPill(false)
            saveFrame()
            showBar(for: 1.5)
        } else {
            hideBar(now: true)
            restoreFrame = window.frame
            isMinimized = true
            webView.autoresizingMask = []   // keep the page at its size, so it doesn't re-lay out
            window.styleMask.remove(.resizable)
            window.minSize = pillSize
            setPill(true)
            window.setFrame(corner.place(pillSize, in: window.frame), display: true, animate: animates)
        }
        updateProgress()
    }

    private func setPill(_ on: Bool) {
        pill.isHidden = !on
        webView.isHidden = on
        content.layer?.backgroundColor = on ? nil : NSColor.black.cgColor
        content.layer?.cornerRadius = on ? pillSize.height / 2 : videoRadius
        outline.radius = on ? pillSize.height / 2 : videoRadius
        window.invalidateShadow()
    }

    // MARK: Window

    @objc func quit() { NSApp.terminate(nil) }

    @objc func bringToFront() { if window.isVisible { window.orderFrontRegardless() } }

    @objc func toggleVisible() {
        if window.isVisible {
            hideBar(now: true)
            window.orderOut(nil)
        } else {
            window.orderFrontRegardless()
            showBar(for: 1.5)
        }
    }

    func showAtLaunch() {
        window.orderFrontRegardless()
        window.makeKey()
        showBar(for: 3)   // so people find the controls
    }

    private func saveFrame() {
        if !isMinimized { UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Defaults.frame) }
    }

    func windowDidResize(_ notification: Notification) {
        if bar.parent != nil { placeBar() }
        bar.sizes.selected = SizePreset.allCases.first { $0.size == window.frame.size }
        updateProgress()
    }

    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { if drag == nil { saveFrame() } }

    // MARK: Menus

    @objc func showMoreMenu(_ sender: NSButton) { pop(Menus.main(self), from: sender) }

    private func pop(_ menu: NSMenu, from button: NSButton) {
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.isFlipped ? button.bounds.height + 8 : -8), in: button)
        (button as? BarButton)?.setHovered(false)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(cornerChosen(_:)):
            let spot = Corner(rawValue: item.tag)?.place(window.frame.size, in: dockArea())
            item.state = spot.map { abs($0.minX - window.frame.minX) < 2 && abs($0.minY - window.frame.minY) < 2 } == true ? .on : .off
        case #selector(sizeChosen(_:)):
            item.state = !isMinimized && SizePreset(rawValue: item.tag)?.size == window.frame.size ? .on : .off
        case #selector(toggleMinimize):
            item.title = isMinimized ? "Restore" : "Minimize"
        case #selector(toggleVisible):
            item.title = window.isVisible ? "Hide PiP" : "Show PiP"
        case #selector(goBack):
            return webView.canGoBack
        case #selector(reloadPage), #selector(openInBrowser), #selector(importFromChrome), #selector(importFromSafari):
            return pageURL != nil
        default: break
        }
        return true
    }
}
