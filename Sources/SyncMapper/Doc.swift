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
    @Published var show: MapShow { didSet { if show != oldValue { changed() } } }
    @Published var selSurface: UUID?
    @Published var selScreen: UUID?
    @Published var target: EditTarget = .surfaces
    @Published var handle: Handle?
    /// Clicking in the editor adds points to the selected surface's last mask outline.
    @Published var maskEdit = false
    @Published var playing = true { didSet { StageRenderer.shared.media.playing = playing } }
    @Published var outputsOn = false { didSet { Outputs.shared.refresh(self) } }
    @Published var fileURL: URL?

    private var saveTimer: Timer?

    static var autosaveURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SyncMapper", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last.syncmap")
    }

    init() {
        if let d = try? Data(contentsOf: Doc.autosaveURL), let s = try? JSONDecoder().decode(MapShow.self, from: d) {
            show = s
        } else {
            show = MapShow.starter()
        }
        selSurface = show.surfaces.first?.id
        selScreen = show.screens.first?.id
        StageRenderer.shared.show = { [weak self] in
            self?.show ?? MapShow.starter()
        }
    }

    private func changed() {
        StageRenderer.shared.media.keep(show)
        Outputs.shared.refresh(self)
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            self?.autosave()
        }
    }

    private func encoded() -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(show)
    }

    func autosave() {
        guard let d = encoded() else { return }
        try? d.write(to: Doc.autosaveURL, options: .atomic)
        if let fileURL { try? d.write(to: fileURL, options: .atomic) }
    }

    // MARK: selection helpers

    var surfaceIndex: Int? { show.surfaces.firstIndex { $0.id == selSurface } }
    var screenIndex: Int? { show.screens.firstIndex { $0.id == selScreen } }

    func addSurface(mesh: Bool) {
        let n = show.surfaces.count + 1
        var s = Surface.quad("Surface \(n)", center: P2(0.5, 0.5), size: 0.3, mesh: mesh ? (4, 3) : (1, 1))
        s.footageID = show.footage.first { $0.kind == .grid }?.id ?? show.footage.first?.id
        show.surfaces.insert(s, at: 0)
        selSurface = s.id
        target = .surfaces
    }

    func deleteSurface(_ id: UUID) {
        show.surfaces.removeAll { $0.id == id }
        if selSurface == id { selSurface = show.surfaces.first?.id }
    }

    func addScreen() {
        let n = show.screens.count + 1
        let s = Screen(name: "Screen \(n)")
        show.screens.append(s)
        selScreen = s.id
        target = .screens
    }

    func deleteScreen(_ id: UUID) {
        guard show.screens.count > 1 else { return }
        show.screens.removeAll { $0.id == id }
        if selScreen == id { selScreen = show.screens.first?.id }
    }

    func addFootageFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.movie, .image]
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            let isMovie = (UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie)) ?? false
            show.footage.append(Footage(name: url.lastPathComponent, kind: isMovie ? .movie : .image, path: url.path))
        }
    }

    func deleteFootage(_ id: UUID) {
        show.footage.removeAll { $0.id == id }
        for i in show.surfaces.indices where show.surfaces[i].footageID == id { show.surfaces[i].footageID = nil }
    }

    /// Arrow keys: move the picked point 1 Stage pixel (10 with shift).
    func nudge(dx: Double, dy: Double) -> Bool {
        guard let handle else { return false }
        let d = SIMD2(dx / Double(show.stageW), dy / Double(show.stageH))
        switch handle {
        case .corner(let k):
            guard let i = surfaceIndex else { return false }
            show.surfaces[i].corners[k] = P2(show.surfaces[i].corners[k].simd + d)
        case .node(let k):
            guard let i = surfaceIndex else { return false }
            show.surfaces[i].mesh[k] = P2(show.surfaces[i].mesh[k].simd + d)
        case .screenCorner(let k):
            guard let i = screenIndex else { return false }
            show.screens[i].corners[k] = P2(show.screens[i].corners[k].simd + d)
        case .maskPoint:
            return false
        }
        return true
    }

    // MARK: files

    func open() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [UTType(filenameExtension: "syncmap") ?? .json, .json]
        guard p.runModal() == .OK, let url = p.url else { return }
        load(url)
    }

    func load(_ url: URL) {
        do {
            let s = try JSONDecoder().decode(MapShow.self, from: Data(contentsOf: url))
            fileURL = url
            show = s
            selSurface = s.surfaces.first?.id
            selScreen = s.screens.first?.id
            handle = nil
        } catch {
            let a = NSAlert()
            a.messageText = "Cannot open \(url.lastPathComponent)"
            a.informativeText = "\(error.localizedDescription)"
            a.runModal()
        }
    }

    func save(as saveAs: Bool) {
        if fileURL == nil || saveAs {
            let p = NSSavePanel()
            p.allowedContentTypes = [UTType(filenameExtension: "syncmap") ?? .json]
            p.nameFieldStringValue = "Untitled.syncmap"
            guard p.runModal() == .OK, let url = p.url else { return }
            fileURL = url
        }
        autosave()
    }
}
