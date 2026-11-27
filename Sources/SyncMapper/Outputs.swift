import AppKit
import MetalKit

/// A borderless window that can take keys (Esc closes the outputs).
final class OutputWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// One window per Screen: full screen on its display, or a normal window when no display is set.
final class Outputs {
    static let shared = Outputs()
    private var windows: [UUID: (win: NSWindow, view: MTKView, renderer: StageView, display: String?)] = [:]

    func refresh(_ doc: Doc) {
        let want = doc.outputsOn ? doc.show.screens : []
        let ids = Set(want.map { $0.id })
        for (id, w) in windows where !ids.contains(id) {
            w.win.orderOut(nil)
            windows[id] = nil
        }
        for s in want {
            if let w = windows[s.id] {
                if w.display == s.display { w.win.title = s.name; continue }
                w.win.orderOut(nil)
                windows[s.id] = nil
            }
            open(s, doc: doc)
        }
    }

    private func open(_ s: Screen, doc: Doc) {
        let id = s.id
        let target = NSScreen.screens.first { $0.localizedName == s.display }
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
        windows[id] = (win, v, r, s.display)
    }
}
