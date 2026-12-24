// PiP: keep any web page in a small window on top of everything else.

import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: PiPController!
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = PiPController()
        NSApp.mainMenu = Menus.shortcuts(controller)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "pip", accessibilityDescription: "PiP")
        statusItem.menu = Menus.main(controller)
        controller.showAtLaunch()
    }

    /// Opening the app again while it runs brings a hidden window back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !controller.window.isVisible { controller.toggleVisible() }
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
// No Dock icon: only such apps may float over other apps' full-screen windows
app.setActivationPolicy(.accessory)
app.run()
