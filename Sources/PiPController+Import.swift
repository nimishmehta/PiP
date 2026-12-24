// The "Import This Site's Login" menu items: asks first, then hands over to LoginImport.

import AppKit
import WebKit

extension PiPController {
    @objc func importFromChrome() {
        guard let site = currentSite() else { return }
        let profiles = LoginImport.chromeProfiles()
        guard !profiles.isEmpty else { return show(error: LoginImportError.browserNotFound("Chrome")) }

        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26))
        for p in profiles {   // menu items, because addItems(withTitles:) drops duplicate names
            picker.menu?.addItem(NSMenuItem(title: p.name, action: nil, keyEquivalent: ""))
        }
        guard confirm(site: site, browser: "Chrome",
                      detail: "macOS will ask for your Mac password to unlock Chrome's cookies.",
                      accessory: profiles.count > 1 ? picker : nil) else { return }
        let profile = profiles[max(0, picker.indexOfSelectedItem)]
        runImport(site: site, browser: "Chrome") {
            try LoginImport.chromeCookies(file: profile.cookieFile,
                                          password: LoginImport.chromeKeychainPassword(), site: site)
        }
    }

    @objc func importFromSafari() {
        guard let site = currentSite() else { return }
        guard confirm(site: site, browser: "Safari",
                      detail: "This needs Full Disk Access for PiP in System Settings.", accessory: nil) else { return }
        runImport(site: site, browser: "Safari") { try LoginImport.safariCookies(site: site) }
    }

    private func currentSite() -> String? {
        if let url = webView.url, url.scheme?.hasPrefix("http") == true, let host = url.host {
            return LoginImport.site(for: host)
        }
        alert("Open a site first", "Go to the site you want to be signed in to, then import its login.").runModal()
        return nil
    }

    private func confirm(site: String, browser: String, detail: String, accessory: NSView?) -> Bool {
        let a = alert("Import your \(site) login from \(browser)?",
                      "PiP will copy only the \(site) cookies, so you're signed in here too. \(detail)")
        a.accessoryView = accessory
        a.addButton(withTitle: "Import")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func runImport(site: String, browser: String, _ read: @escaping () throws -> [HTTPCookie]) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try read() }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .failure(let error): self.show(error: error)
                case .success(let cookies) where cookies.isEmpty:
                    self.alert("Nothing to import", "\(browser) has no cookies for \(site). Sign in there first.").runModal()
                case .success(let cookies):
                    let store = self.webView.configuration.websiteDataStore.httpCookieStore
                    let group = DispatchGroup()
                    for c in cookies {
                        group.enter()
                        store.setCookie(c) { group.leave() }
                    }
                    group.notify(queue: .main) { self.webView.reload() }
                }
            }
        }
    }

    private func show(error: Error) {
        let a = alert("Couldn't import the login", error.localizedDescription)
        if case LoginImportError.needsFullDiskAccess = error {
            a.addButton(withTitle: "Open System Settings")
            a.addButton(withTitle: "Cancel")
            if a.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
        } else {
            a.runModal()
        }
    }

    private func alert(_ title: String, _ text: String) -> NSAlert {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)   // above the PiP window
        return a
    }
}
