import AppKit

@MainActor
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        func menu(_ title: String, _ items: [NSMenuItem]) {
            let submenu = NSMenu(title: title)
            items.forEach { submenu.addItem($0) }
            let holder = NSMenuItem()
            holder.submenu = submenu
            main.addItem(holder)
        }

        func item(_ title: String, _ action: Selector, _ key: String = "",
                  _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target
            return item
        }

        menu("PhotoMate", [
            item("About PhotoMate", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            item("Hide PhotoMate", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit PhotoMate", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("File", [
            item("Open…", #selector(AppDelegate.openDocument(_:)), "o", target: target),
            item("Export…", #selector(AppDelegate.exportImage(_:)), "s", target: target),
            item("Overwrite Original", #selector(AppDelegate.overwriteOriginal(_:)), "S", [.command, .shift],
                 target: target),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ])
        menu("Edit", [
            item("Undo", #selector(AppDelegate.undoEdit(_:)), "z", target: target),
            item("Redo", #selector(AppDelegate.redoEdit(_:)), "Z", [.command, .shift], target: target),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        menu("View", [
            item("Zoom In", #selector(AppDelegate.zoomIn(_:)), "=", target: target),
            item("Zoom Out", #selector(AppDelegate.zoomOut(_:)), "-", target: target),
            item("Zoom to Fit", #selector(AppDelegate.zoomToFit(_:)), "0", target: target),
        ])
        menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return main
    }
}
