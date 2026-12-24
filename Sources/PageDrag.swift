// Lets people drag the window by the page itself.
//
// On every press, a small script in the page says what is under the pointer. Things that need
// their own drag (seek bars, sliders, text boxes, scroll bars, maps) keep it. Anywhere else, moving
// the pointer moves the window, and the click that would have followed is dropped, so letting go
// doesn't pause the video or open a link. Holding ⌥ always gives the drag to the page.

import AppKit
import WebKit

final class PageDrag: NSObject, WKScriptMessageHandler {
    private enum State { case idle, asking, pageKeepsIt, mayMove, moving }

    static let world = WKContentWorld.world(name: "PiPDrag")   // websites can't see or call into it
    private static let messageName = "pipDrag"
    private static let threshold: CGFloat = 4
    private static let patience: TimeInterval = 0.25   // if a busy page doesn't answer, move the window

    /// Where the pointer is on screen. Tests replace it.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    /// True when there is no page to ask, as with the minimized pill.
    var alwaysMoves: () -> Bool = { false }
    var onBegin: (_ from: NSPoint) -> Void = { _ in }
    var onMove: () -> Void = {}
    var onEnd: () -> Void = {}

    /// Set when the last press became a drag, so its click can be ignored.
    private(set) var didMove = false

    private var state = State.idle
    private var start = NSPoint.zero
    private var press = 0

    func install(in config: WKWebViewConfiguration) {
        config.userContentController.add(self, contentWorld: Self.world, name: Self.messageName)
        config.userContentController.addUserScript(WKUserScript(
            source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
    }

    /// Returns true if the event was used to move the window and must not reach the page.
    func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .leftMouseDown:
            start = pointer()
            didMove = false
            press += 1
            if alwaysMoves() {
                state = .mayMove
            } else if event.modifierFlags.contains(.option) {
                state = .pageKeepsIt
            } else {
                state = .asking
                let thisPress = press
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
                    if let self, self.press == thisPress, self.state == .asking { self.state = .mayMove }
                }
            }
            return false
        case .leftMouseDragged:
            if state == .mayMove, hypot(pointer().x - start.x, pointer().y - start.y) >= Self.threshold {
                state = .moving
                didMove = true
                onBegin(start)
            }
            if state == .moving { onMove() }
            return state != .pageKeepsIt && state != .idle
        case .leftMouseUp:
            let wasMoving = state == .moving
            state = .idle
            if wasMoving { onEnd() }
            return false   // the page saw the press, so it must see the release
        default:
            return false
        }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard state == .asking, let keep = message.body as? Bool else { return }
        state = keep ? .pageKeepsIt : .mayMove
    }

    private static let script = #"""
    (() => {
      const CONTROLS = 'input, textarea, select, option, canvas, [contenteditable=""], [contenteditable="true"], ' +
        '[draggable="true"], [role="slider"], [role="scrollbar"], [role="spinbutton"], [role="textbox"]';
      const NAMES = /progress|seek|scrub|timeline|slider|volume|track-?bar|scroll-?bar/i;
      const CURSORS = /resize|grab|move|crosshair/;

      // Does the page need this drag for itself?
      const pageNeeds = e => {
        for (const el of e.composedPath()) {
          if (!(el instanceof Element)) continue;
          if (el.matches(CONTROLS)) return true;
          const box = el.getBoundingClientRect();
          const names = [el.id, el.getAttribute('class'), el.getAttribute('data-uia'),
                         el.getAttribute('data-a-target'), el.getAttribute('data-testid')].join(' ');
          // Bar-shaped only: a full-size wrapper can have "progress" in its name too
          if (Math.min(box.width, box.height) <= 60 && NAMES.test(names)) return true;
          if (el instanceof HTMLVideoElement && el.controls && e.clientY > box.bottom - 60) return true;
          const style = getComputedStyle(el);
          if (CURSORS.test(style.cursor)) return true;
          const root = el === document.documentElement;
          const right = root ? innerWidth : box.right, bottom = root ? innerHeight : box.bottom;
          const scrolls = o => root ? o !== 'hidden' : /auto|scroll/.test(o);
          if (el.scrollHeight > el.clientHeight + 1 && scrolls(style.overflowY) && e.clientX > right - 14) return true;
          if (el.scrollWidth > el.clientWidth + 1 && scrolls(style.overflowX) && e.clientY > bottom - 14) return true;
        }
        return false;
      };

      let press = null;
      // The window follows the pointer, so only screen coordinates show that it moved
      const moved = e => press && Math.hypot(e.screenX - press.x, e.screenY - press.y) >= 3;

      addEventListener('mousedown', e => {
        if (e.button !== 0 || !e.isTrusted) return;
        const keep = e.altKey || pageNeeds(e);
        press = keep ? null : { x: e.screenX, y: e.screenY };
        webkit.messageHandlers.pipDrag.postMessage(keep);
      }, true);
      addEventListener('pointerup', e => {
        if (!e.isTrusted || !moved(e)) return;
        e.stopImmediatePropagation();
        // Tell the page the press is over without it counting as a tap
        e.target.dispatchEvent(new PointerEvent('pointercancel', {
          bubbles: true, composed: true, pointerId: e.pointerId, pointerType: e.pointerType, isPrimary: e.isPrimary }));
      }, true);
      addEventListener('click', e => {
        if (e.isTrusted && moved(e)) { e.preventDefault(); e.stopImmediatePropagation(); }
        if (e.isTrusted) press = null;
      }, true);
    })();
    """#
}

/// Takes the first click even when another app is in use, so one press is enough to play or drag.
final class PageView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
