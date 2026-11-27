import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum EditTarget: String, CaseIterable { case surfaces = "Surfaces", screens = "Screens" }

/// A handle being moved in the editor.
enum Handle: Equatable {
    case corner(Int)       // 0...3 of the selected surface
    case node(Int)         // mesh node index of the selected surface
    case screenCorner(Int) // 0...3 of the selected screen
    case maskPoint(Int, Int)
}

/// The open show and what is selected. One place for the data (the show); the views only read it.
final class Doc: ObservableObject {
    @Published var show: MapShow {
        didSet {
            guard show != oldValue else { return }
            recordUndo(oldValue)
            dirty = true
            changed()
        }
    }
    @Published var selSurface: UUID? { didSet { if selSurface != oldValue { handle = nil; afterMaskDelete = false } } }
    @Published var selScreen: UUID? { didSet { if selScreen != oldValue { handle = nil } } }
    @Published var target: EditTarget = .surfaces { didSet { if target != oldValue { handle = nil; maskEdit = false } } }
    @Published var handle: Handle? { didSet { if handle != nil { afterMaskDelete = false } } }
    /// The last Delete removed a mask point: the next Delete must not remove the surface
    /// (holding Delete down stops when the outline is gone). Cleared by any other pick or click.
    private var afterMaskDelete = false
    /// Set when the user chose Don't Save on quit: the safety copy must not keep the thrown-away changes.
    private var discardOnQuit = false
    /// Clicking in the editor adds points to the selected surface's last mask outline.
    @Published var maskEdit = false
    @Published var playing = true { didSet { StageRenderer.shared.media.playing = playing } }
    @Published var outputsOn = false { didSet { Outputs.shared.refresh(self) } }
    /// Draw every surface's outline on the outputs (for lining up with the projector light).
    @Published var guides = false { didSet { StageRenderer.shared.guides = guides } }
    /// Show the test grid on every surface without changing what is assigned.
    @Published var testGrid = false { didSet { StageRenderer.shared.testGrid = testGrid } }
    @Published var fileURL: URL? { didSet { StageRenderer.shared.media.base = fileURL } }
    /// Changed since the last open / save.
    @Published var dirty = false

    private var saveTimer: Timer?

    // Undo: the show is one value, so a step is just the show before the change.
    private var undoStack: [MapShow] = []
    private var redoStack: [MapShow] = []
    private var restoring = false
    private var lastUndoTime: CFTimeInterval = 0
    /// While a drag is going on, the whole drag is one Undo step.
    private var gesture = false
    private var gestureRecorded = false

    static let lastFileKey = "lastFile"

    static var autosaveURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SyncMapper", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last.syncmap")
    }

    init() {
        var hadSafetyCopy = false
        if let d = try? Data(contentsOf: Doc.autosaveURL), let s = try? JSONDecoder().decode(MapShow.self, from: d) {
            show = s
            hadSafetyCopy = true
        } else {
            show = MapShow.starter()
        }
        selSurface = show.surfaces.first?.id
        selScreen = show.screens.first?.id
        // The file that was open last time: footage next to it is found again, and the safety copy
        // counts as unsaved when it differs from the file (for example after a crash).
        if let p = UserDefaults.standard.string(forKey: Doc.lastFileKey), FileManager.default.fileExists(atPath: p) {
            let url = URL(fileURLWithPath: p)
            fileURL = url
            StageRenderer.shared.media.base = url
            let onDisk = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MapShow.self, from: $0) }
            dirty = onDisk != show
        } else {
            dirty = hadSafetyCopy
        }
        StageRenderer.shared.show = { [weak self] in
            self?.show ?? MapShow.starter()
        }
    }

    private func changed() {
        if let h = handle, !valid(h) { handle = nil }
        StageRenderer.shared.media.keep(show)
        Outputs.shared.refresh(self)
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            self?.autosave()
        }
    }

    // MARK: undo

    private func recordUndo(_ old: MapShow) {
        guard !restoring else { return }
        let now = CACurrentMediaTime()
        if gesture {
            if gestureRecorded { return }
            gestureRecorded = true
        } else if now - lastUndoTime < 0.4, !undoStack.isEmpty {
            // Quick repeats (arrow keys, typing, a slider) make one step.
            lastUndoTime = now
            return
        }
        lastUndoTime = now
        undoStack.append(old)
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func beginGesture() { gesture = true; gestureRecorded = false; afterMaskDelete = false }
    func endGesture() { gesture = false; gestureRecorded = false; lastUndoTime = 0 }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(show)
        restore(s)
    }

    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(show)
        restore(s)
    }

    private func restore(_ s: MapShow) {
        restoring = true
        show = s
        restoring = false
        lastUndoTime = 0
        if !show.surfaces.contains(where: { $0.id == selSurface }) { selSurface = show.surfaces.first?.id }
        if !show.screens.contains(where: { $0.id == selScreen }) { selScreen = show.screens.first?.id }
    }

    // MARK: saving

    private func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(show)
    }

    /// The safety copy (Application Support/SyncMapper/last.syncmap). Never touches the opened file.
    func autosave() {
        guard !discardOnQuit, let d = try? encoded() else { return }
        try? d.write(to: Doc.autosaveURL, options: .atomic)
    }

    // MARK: selection helpers

    var surfaceIndex: Int? { show.surfaces.firstIndex { $0.id == selSurface } }
    var screenIndex: Int? { show.screens.firstIndex { $0.id == selScreen } }

    /// Changes one surface by id (safe after deletes; does nothing if it is gone).
    func editSurface(_ id: UUID, _ f: (inout Surface) -> Void) {
        guard let i = show.surfaces.firstIndex(where: { $0.id == id }) else { return }
        f(&show.surfaces[i])
    }

    func editScreen(_ id: UUID, _ f: (inout Screen) -> Void) {
        guard let i = show.screens.firstIndex(where: { $0.id == id }) else { return }
        f(&show.screens[i])
    }

    /// Whether the picked handle still points at something that exists.
    func valid(_ h: Handle) -> Bool {
        switch h {
        case .corner(let k):
            guard target == .surfaces, let i = surfaceIndex, show.surfaces[i].visible else { return false }
            return show.surfaces[i].corners.indices.contains(k)
        case .node(let k):
            guard target == .surfaces, let i = surfaceIndex, show.surfaces[i].visible else { return false }
            return show.surfaces[i].mesh.indices.contains(k)
        case .screenCorner(let k):
            guard target == .screens, let i = screenIndex else { return false }
            return show.screens[i].corners.indices.contains(k)
        case .maskPoint(let m, let p):
            guard target == .surfaces, let i = surfaceIndex, show.surfaces[i].visible else { return false }
            let s = show.surfaces[i]
            return s.masks.indices.contains(m) && s.masks[m].indices.contains(p)
        }
    }

    /// A name not used by another surface: "Surface 3".
    private func freeName(_ base: String, _ used: [String]) -> String {
        var n = 1
        while used.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    func addSurface(mesh: Bool) {
        var s = Surface.quad(freeName("Surface", show.surfaces.map { $0.name }), center: P2(0.5, 0.5), size: 0.3,
                             mesh: mesh ? (4, 3) : (1, 1))
        // Make the new surface 16:9 on the Stage (not stretched by the Stage's own shape).
        let aspect = Double(show.stageW) / Double(max(1, show.stageH))
        let w = 0.3, h = w * aspect * 9 / 16
        s.corners = [P2(0.5 - w / 2, 0.5 - h / 2), P2(0.5 + w / 2, 0.5 - h / 2), P2(0.5 + w / 2, 0.5 + h / 2), P2(0.5 - w / 2, 0.5 + h / 2)]
        s.footageID = show.footage.first { $0.kind == .grid }?.id ?? show.footage.first?.id
        handle = nil
        show.surfaces.insert(s, at: 0)
        selSurface = s.id
        target = .surfaces
    }

    func deleteSurface(_ id: UUID) {
        handle = nil
        let i = show.surfaces.firstIndex { $0.id == id }
        show.surfaces.removeAll { $0.id == id }
        if selSurface == id {
            // Select the neighbour (as in a list), not always the first.
            if let i, !show.surfaces.isEmpty { selSurface = show.surfaces[min(i, show.surfaces.count - 1)].id } else { selSurface = nil }
        }
    }

    func addScreen() {
        let s = Screen(name: freeName("Screen", show.screens.map { $0.name }))
        handle = nil
        show.screens.append(s)
        selScreen = s.id
        target = .screens
    }

    func deleteScreen(_ id: UUID) {
        guard show.screens.count > 1 else { return }
        handle = nil
        show.screens.removeAll { $0.id == id }
        if selScreen == id { selScreen = show.screens.first?.id }
    }

    /// Delete key: the picked mask point (then the next one stays picked, so Delete again keeps
    /// removing points). The surface itself only when no point is picked and Mask is off.
    func deleteSelection() -> Bool {
        if case .maskPoint(let m, let p)? = handle, let id = selSurface {
            handle = nil
            var next: Handle?
            editSurface(id) { s in
                guard s.masks.indices.contains(m), s.masks[m].indices.contains(p) else { return }
                s.masks[m].remove(at: p)
                if s.masks[m].isEmpty { s.masks.remove(at: m) } else { next = .maskPoint(m, max(0, p - 1)) }
            }
            handle = next
            afterMaskDelete = true
            return true
        }
        if handle != nil || maskEdit || afterMaskDelete { return true }
        if target == .surfaces, let id = selSurface { deleteSurface(id); return true }
        return false
    }

    func setMesh(_ id: UUID, cols: Int, rows: Int) {
        handle = nil
        editSurface(id) { $0.setMesh(cols: cols, rows: rows) }
    }

    func addFootageFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.movie, .image]
        guard p.runModal() == .OK else { return }
        _ = addFootage(urls: p.urls)
    }

    /// Adds movie / image files; returns the new footage ids (other files are skipped).
    @discardableResult
    func addFootage(urls: [URL]) -> [UUID] {
        var ids: [UUID] = []
        for url in urls {
            guard let t = UTType(filenameExtension: url.pathExtension) else { continue }
            let kind: FootageKind
            if t.conforms(to: .movie) || t.conforms(to: .audiovisualContent) { kind = .movie } else if t.conforms(to: .image) { kind = .image } else { continue }
            if let f = show.footage.first(where: { $0.path == url.path }) { ids.append(f.id); continue }
            let f = Footage(name: url.lastPathComponent, kind: kind, path: url.path)
            show.footage.append(f)
            ids.append(f.id)
        }
        return ids
    }

    func addSolid() {
        show.footage.append(Footage(name: freeName("Color", show.footage.map { $0.name }), kind: .solid, color: [1, 1, 1, 1]))
    }

    func assign(_ footage: UUID, to surface: UUID) {
        editSurface(surface) { $0.footageID = footage }
    }

    func deleteFootage(_ id: UUID) {
        show.footage.removeAll { $0.id == id }
        for i in show.surfaces.indices where show.surfaces[i].footageID == id { show.surfaces[i].footageID = nil }
    }

    /// The footage's file is missing (shown with a warning mark).
    func missing(_ f: Footage) -> Bool { f.isFile && f.resolvedPath(base: fileURL) == nil }

    /// Arrow keys: move the picked point 1 Stage pixel (10 with shift).
    func nudge(dx: Double, dy: Double) -> Bool {
        guard let h = handle else { return false }
        guard valid(h) else { handle = nil; return false }
        let d = SIMD2(dx / Double(show.stageW), dy / Double(show.stageH))
        switch h {
        case .corner(let k):
            guard let i = surfaceIndex else { return false }
            show.surfaces[i].corners[k] = P2(show.surfaces[i].corners[k].simd + d)
        case .node(let k):
            guard let i = surfaceIndex else { return false }
            show.surfaces[i].mesh[k] = P2(show.surfaces[i].mesh[k].simd + d)
        case .screenCorner(let k):
            guard let i = screenIndex else { return false }
            show.screens[i].corners[k] = P2(show.screens[i].corners[k].simd + d)
        case .maskPoint(let m, let p):
            // Mask points live in the surface's (u, v): move by the same Stage pixels near that point.
            guard let i = surfaceIndex else { return false }
            let s = show.surfaces[i]
            let q = s.masks[m][p]
            let st = s.stagePoint(q.x, q.y) + d
            guard let uv = s.surfacePoint(at: st) else { return false }
            show.surfaces[i].masks[m][p] = P2(min(1, max(0, uv.x)), min(1, max(0, uv.y)))
        }
        return true
    }

    // MARK: files

    func open() {
        guard confirmDiscard() else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "syncmap") ?? .json, .json]
        guard p.runModal() == .OK, let url = p.url else { return }
        load(url)
    }

    func load(_ url: URL) {
        do {
            let s = try JSONDecoder().decode(MapShow.self, from: Data(contentsOf: url))
            handle = nil
            maskEdit = false
            fileURL = url
            UserDefaults.standard.set(url.path, forKey: Doc.lastFileKey)
            show = s
            autosave()
            undoStack.removeAll()
            redoStack.removeAll()
            dirty = false
            selSurface = s.surfaces.first?.id
            selScreen = s.screens.first?.id
        } catch {
            alert("Cannot open \(url.lastPathComponent)", "\(error.localizedDescription)")
        }
    }

    /// ⌘S / ⇧⌘S. Writes only here (the safety copy is separate). Returns false if not saved.
    @discardableResult
    func save(as saveAs: Bool) -> Bool {
        var url = fileURL
        if url == nil || saveAs {
            let p = NSSavePanel()
            p.allowedContentTypes = [UTType(filenameExtension: "syncmap") ?? .json]
            p.nameFieldStringValue = fileURL?.lastPathComponent ?? "Untitled.syncmap"
            guard p.runModal() == .OK, let u = p.url else { return false }
            url = u
        }
        guard let url else { return false }
        do {
            try encoded().write(to: url, options: .atomic)
            fileURL = url
            UserDefaults.standard.set(url.path, forKey: Doc.lastFileKey)
            dirty = false
            autosave()
            return true
        } catch {
            alert("Cannot save \(url.lastPathComponent)", "\(error.localizedDescription)")
            return false
        }
    }

    /// Asks before throwing away unsaved changes. true = go ahead.
    func confirmDiscard(quitting: Bool = false) -> Bool {
        guard dirty else { return true }
        let a = NSAlert()
        a.messageText = "Save changes to \(fileURL?.lastPathComponent ?? "Untitled")?"
        a.informativeText = "保存していない変更があります。"
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Don't Save")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: return save(as: false)
        case .alertSecondButtonReturn:
            if quitting { dropSafetyCopy() }
            return true
        default: return false
        }
    }

    /// Don't Save on quit: the safety copy goes back to the file as saved (or away, for an untitled show),
    /// so the next launch opens what was saved, not the thrown-away changes. A crash still keeps the copy.
    private func dropSafetyCopy() {
        saveTimer?.invalidate()
        discardOnQuit = true
        let fm = FileManager.default
        if let fileURL, let d = try? Data(contentsOf: fileURL) {
            try? d.write(to: Doc.autosaveURL, options: .atomic)
        } else {
            try? fm.removeItem(at: Doc.autosaveURL)
        }
    }

    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
