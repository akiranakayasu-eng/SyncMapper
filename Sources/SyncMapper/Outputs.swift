import AppKit
import MetalKit

/// A borderless window that can take keys (Esc closes the outputs).
final class OutputWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// One window per Screen: full screen on its display, or a normal window when no display is set.
final class Outputs {
    static let shared = Outputs()
    private var windows: [UUID: (win: NSWindow, view: MTKView, renderer: StageView, display: String?, onDisplay: Bool)] = [:]
    private weak var doc: Doc?
    /// Keeps the displays awake while outputs are shown.
    private var activity: NSObjectProtocol?
    private var observer: NSObjectProtocol?

    private init() {
        // A projector plugged in or out: make the output windows again on the displays there are now.
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            for w in self.windows.values { w.win.orderOut(nil) }
            self.windows.removeAll()
            if let doc = self.doc { self.refresh(doc) }
        }
    }

    /// Displays with names that tell them apart: two projectors of the same model get "#1", "#2"
    /// in their left-to-right order in System Settings > Displays.
    static func displays() -> [(label: String, screen: NSScreen)] {
        let all = NSScreen.screens.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        var count: [String: Int] = [:]
        for s in all { count[s.localizedName, default: 0] += 1 }
        var seen: [String: Int] = [:]
        return all.map { s -> (label: String, screen: NSScreen) in
            let n = s.localizedName
            guard count[n, default: 0] > 1 else { return (n, s) }
            seen[n, default: 0] += 1
            return ("\(n) #\(seen[n]!)", s)
        }
    }

    /// The display a Screen goes to: by its label, or (files from before the labels) by name alone.
    static func display(_ label: String?) -> NSScreen? {
        guard let label else { return nil }
        let d = displays()
        return d.first { $0.label == label }?.screen ?? d.first { $0.screen.localizedName == label }?.screen
    }

    func refresh(_ doc: Doc) {
        self.doc = doc
        let want = doc.outputsOn ? doc.show.screens : []
        let ids = Set(want.map { $0.id })
        for (id, w) in windows where !ids.contains(id) {
            w.win.orderOut(nil)
            windows[id] = nil
        }
        for s in want {
            if let w = windows[s.id] {
                // Same display wanted and it is (still) there or still not there: keep the window.
                if w.display == s.display, w.onDisplay == (Outputs.display(s.display) != nil) { w.win.title = s.name; continue }
                w.win.orderOut(nil)
                windows[s.id] = nil
            }
            open(s, doc: doc)
        }
        keepAwake()
    }

    private func keepAwake() {
        if !windows.isEmpty, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated],
                                                             reason: "SyncMapper outputs")
        } else if windows.isEmpty, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    private func open(_ s: Screen, doc: Doc) {
        let id = s.id
        let target = Outputs.display(s.display)
        let win: NSWindow
        if let target {
            win = OutputWindow(contentRect: target.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            win.setFrame(target.frame, display: true)
            win.level = .screenSaver
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone]
            win.hidesOnDeactivate = false
        } else {
            win = OutputWindow(contentRect: NSRect(x: 120, y: 120, width: 960, height: 540),
                               styleMask: [.titled, .resizable, .miniaturizable], backing: .buffered, defer: false)
            win.title = s.name
        }
        win.isReleasedWhenClosed = false
        win.backgroundColor = .black
        let v = MTKView(frame: win.contentView?.bounds ?? .zero)
        v.autoresizingMask = [.width, .height]
        let r = StageView(view: v, screen: { [weak doc] in doc?.show.screens.first { $0.id == id } },
                          stageAspect: { 16.0 / 9.0 })
        win.contentView = v
        win.orderFrontRegardless()
        windows[id] = (win, v, r, s.display, target != nil)
    }
}
