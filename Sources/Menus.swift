// Every menu is built here, so the menu bar icon, the "…" button and the keyboard shortcuts match.

import AppKit

enum Menus {
    static func main(_ c: PiPController) -> NSMenu {
        let menu = NSMenu()
        add(menu, "Go to Address…", #selector(PiPController.focusAddress), c, "l", "link")
        add(menu, "Reload", #selector(PiPController.reloadPage), c, "r", "arrow.clockwise")
        add(menu, "Open in Browser", #selector(PiPController.openInBrowser), c, "", "safari")
        add(menu, "Start Page", #selector(PiPController.showStartPage), c, "", "house")
        menu.addItem(.separator())

        let login = NSMenu()
        add(login, "From Chrome…", #selector(PiPController.importFromChrome), c)
        add(login, "From Safari…", #selector(PiPController.importFromSafari), c)
        addSubmenu(menu, "Import This Site's Login", login, "key")
        addSubmenu(menu, "Size and Position", layout(c), "rectangle.inset.bottomright.filled")
        menu.addItem(.separator())

        add(menu, "Minimize", #selector(PiPController.toggleMinimize), c, "m", "minus")
        add(menu, "Hide PiP", #selector(PiPController.toggleVisible), c, "", "eye.slash")
        menu.addItem(.separator())
        add(menu, "Quit PiP", #selector(PiPController.quit), c, "q")
        return menu
    }

    static func layout(_ c: PiPController) -> NSMenu {
        let menu = NSMenu()
        for p in SizePreset.allCases {
            add(menu, p.title, #selector(PiPController.sizeChosen(_:)), c, "\(p.rawValue + 1)", nil, tag: p.rawValue)
                .keyEquivalentModifierMask = [.command, .option]
        }
        menu.addItem(.separator())
        for corner in Corner.allCases {
            add(menu, corner.title, #selector(PiPController.cornerChosen(_:)), c, "\(corner.rawValue + 1)",
                corner.symbol, tag: corner.rawValue)
        }
        return menu
    }

    /// Never drawn (PiP has no Dock icon), but it is what makes the shortcuts and ⌘C / ⌘V work.
    static func shortcuts(_ c: PiPController) -> NSMenu {
        let root = NSMenu()
        addSubmenu(root, "PiP", main(c), nil)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        addSubmenu(root, "Edit", edit, nil)
        return root
    }

    @discardableResult
    private static func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ target: AnyObject,
                            _ key: String = "", _ symbol: String? = nil, tag: Int = 0) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        item.tag = tag
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        menu.addItem(item)
        return item
    }

    private static func addSubmenu(_ menu: NSMenu, _ title: String, _ submenu: NSMenu, _ symbol: String?) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        submenu.title = title
        item.submenu = submenu
        menu.addItem(item)
    }
}
