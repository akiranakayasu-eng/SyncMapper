import AppKit
import SwiftUI

// SyncMapper — simple projection mapping (stage 1: one Mac).
//   SyncMapper [file.syncmap]
// Shares its idea of Seats / Screens / edge blend with SyncPlayer; the shared network core comes in stage 2.

final class AppDelegate: NSObject, NSApplicationDelegate {
    let doc = Doc()
    var window: NSWindow!
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let f = args.first { doc.load(URL(fileURLWithPath: f)) }
        StageRenderer.shared.media.playing = doc.playing
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 860),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        window.title = "SyncMapper \(ver)"
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(doc))
        window.center()
        window.setFrameAutosaveName("SyncMapperMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.key(e) == true ? nil : e
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ note: Notification) { doc.autosave() }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        doc.load(URL(fileURLWithPath: filename))
        return true
    }

    /// Keys outside text fields: arrows move the picked point, space plays, Esc closes outputs.
    private func key(_ e: NSEvent) -> Bool {
        if NSApp.keyWindow?.firstResponder is NSTextView { return false }
        let step = e.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch e.keyCode {
        case 123: return doc.nudge(dx: -step, dy: 0)
        case 124: return doc.nudge(dx: step, dy: 0)
        case 125: return doc.nudge(dx: 0, dy: step)
        case 126: return doc.nudge(dx: 0, dy: -step)
        case 49: doc.playing.toggle(); return true
        case 53:
            if doc.outputsOn { doc.outputsOn = false; return true }
            if doc.maskEdit { doc.maskEdit = false; return true }
            doc.handle = nil
            return true
        default: return false
        }
    }

    private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "Quit SyncMapper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app

        let fileItem = NSMenuItem()
        main.addItem(fileItem)
        let file = NSMenu(title: "File")
        file.addItem(item("Open…", #selector(openDoc), "o"))
        file.addItem(item("Save", #selector(saveDoc), "s"))
        let sa = item("Save As…", #selector(saveDocAs), "s")
        sa.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(sa)
        file.addItem(.separator())
        file.addItem(item("Add Footage…", #selector(addFootage), "i"))
        fileItem.submenu = file

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let view = NSMenu(title: "View")
        view.addItem(item("Outputs On/Off", #selector(toggleOutputs), "f"))
        viewItem.submenu = view
        NSApp.mainMenu = main
    }

    private func item(_ t: String, _ a: Selector, _ k: String) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
        i.target = self
        return i
    }

    @objc func openDoc() { doc.open() }
    @objc func saveDoc() { doc.save(as: false) }
    @objc func saveDocAs() { doc.save(as: true) }
    @objc func addFootage() { doc.addFootageFiles() }
    @objc func toggleOutputs() { doc.outputsOn.toggle() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
