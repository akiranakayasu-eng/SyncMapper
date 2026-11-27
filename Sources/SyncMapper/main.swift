import AppKit
import SwiftUI
import Combine

// SyncMapper — simple projection mapping (stage 1: one Mac).
//   SyncMapper [file.syncmap]
// Shares its idea of Seats / Screens / edge blend with SyncPlayer; the shared network core comes in stage 2.

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let doc = Doc()
    var window: NSWindow!
    private var keyMonitor: Any?
    private var watch: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let f = args.first { doc.load(URL(fileURLWithPath: f)) }
        StageRenderer.shared.media.playing = doc.playing
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 860),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        window.isReleasedWhenClosed = false
        // Title: file name, with the dot in the close button when there are unsaved changes.
        doc.$fileURL.combineLatest(doc.$dirty).receive(on: RunLoop.main).sink { [weak self] url, dirty in
            self?.window.title = "\(url?.lastPathComponent ?? "Untitled") — SyncMapper \(ver)"
            self?.window.representedURL = url
            self?.window.isDocumentEdited = dirty
        }.store(in: &watch)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(doc))
        window.center()
        window.setFrameAutosaveName("SyncMapperMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.key(e) == true ? nil : e
        }
    }

    /// Closing the main window does not quit (outputs may still be showing); the Window menu brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        doc.confirmDiscard(quitting: true) ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ note: Notification) { doc.autosave() }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        guard doc.confirmDiscard() else { return false }
        doc.load(URL(fileURLWithPath: filename))
        return true
    }

    @objc func showMain() { window.makeKeyAndOrderFront(nil) }

    /// Keys in the main window and the output windows only (not in Open / Save panels or alerts),
    /// and not while typing: arrows move the picked point, Space plays, Delete deletes, Esc closes outputs.
    private func key(_ e: NSEvent) -> Bool {
        guard let kw = NSApp.keyWindow, kw === window || kw is OutputWindow else { return false }
        if kw.firstResponder is NSText { return false }
        // ⌘ / ⌥ / ⌃ combinations belong to menus and the system.
        if !e.modifierFlags.intersection([.command, .option, .control]).isEmpty { return false }
        let step = e.modifierFlags.contains(.shift) ? 10.0 : 1.0
        switch e.keyCode {
        case 51, 117: return doc.deleteSelection()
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
        app.addItem(withTitle: "Hide SyncMapper", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(.separator())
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
        edit.addItem(item("Undo", #selector(undoShow), "z"))
        let redo = item("Redo", #selector(redoShow), "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let viewItem = NSMenuItem()
        main.addItem(viewItem)
        let view = NSMenu(title: "View")
        view.addItem(item("Outputs On/Off", #selector(toggleOutputs), "f"))
        view.addItem(item("Guides on Outputs", #selector(toggleGuides), "g"))
        view.addItem(item("Test Grid on All Surfaces", #selector(toggleTestGrid), "t"))
        viewItem.submenu = view

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(.separator())
        win.addItem(item("SyncMapper", #selector(showMain), "1"))
        winItem.submenu = win
        NSApp.windowsMenu = win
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
    @objc func toggleGuides() { doc.guides.toggle() }
    @objc func toggleTestGrid() { doc.testGrid.toggle() }

    /// ⌘Z: in a text field it undoes the typing; elsewhere the last change to the show.
    @objc func undoShow() {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector(("undo:")), to: nil, from: self); return }
        doc.undo()
    }
    @objc func redoShow() {
        if NSApp.keyWindow?.firstResponder is NSText { NSApp.sendAction(Selector(("redo:")), to: nil, from: self); return }
        doc.redo()
    }

    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        switch m.action {
        case #selector(toggleOutputs): m.state = doc.outputsOn ? .on : .off
        case #selector(toggleGuides): m.state = doc.guides ? .on : .off
        case #selector(toggleTestGrid): m.state = doc.testGrid ? .on : .off
        case #selector(undoShow): return NSApp.keyWindow?.firstResponder is NSText || doc.canUndo
        case #selector(redoShow): return NSApp.keyWindow?.firstResponder is NSText || doc.canRedo
        default: break
        }
        return true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
