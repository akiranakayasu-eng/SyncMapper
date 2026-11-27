import AppKit
import SwiftUI
import MetalKit
import UniformTypeIdentifiers

enum UI {
    static let bg = Color(nsColor: .windowBackgroundColor)
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let accent = Color(red: 0.95, green: 0.79, blue: 0.30)
    static let editable = Color(red: 0.30, green: 0.55, blue: 1.0)
    static let dim = Color.secondary
}

struct SectionTitle: View {
    let text: String
    var help: String = ""
    var body: some View {
        Text(text).font(.system(size: 11, weight: .bold)).tracking(0.8).foregroundColor(.secondary)
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(help)
    }
}

/// A number shown in blue; click to type a new value (Return or clicking elsewhere sets, Esc cancels). AE style.
struct NumberField: View {
    let value: Double
    var scale: Double = 1      // shown = value * scale
    var digits: Int = 0
    var unit: String = ""
    let set: (Double) -> Void
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    private func commit() {
        guard editing else { return }
        editing = false
        // Only real numbers (no nan / inf), within a sane size.
        if let v = Double(text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)), v.isFinite {
            set(min(1e6, max(-1e6, v)) / scale)
        }
    }

    var body: some View {
        if editing {
            TextField("", text: $text, onCommit: commit)
                .textFieldStyle(.roundedBorder).frame(width: 70)
                .focused($focused)
                .onAppear { DispatchQueue.main.async { focused = true } }
                .onChange(of: focused) { f in if !f { commit() } }
                .onExitCommand { editing = false }
        } else {
            Text(String(format: "%.\(digits)f", value * scale) + (unit.isEmpty ? "" : " " + unit))
                .foregroundColor(UI.editable)
                .underline(true, pattern: .dot, color: UI.editable)
                .onTapGesture { text = String(format: "%.\(digits)f", value * scale); editing = true }
        }
    }
}

/// A slider with its number and a reset arrow (dim when at the default). Double-click the name resets too.
struct SliderRow: View {
    let name: String
    let value: Double
    let range: ClosedRange<Double>
    let defaultValue: Double
    var scale: Double = 1
    var digits: Int = 0
    var unit: String = ""
    let set: (Double) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name).foregroundColor(.secondary).onTapGesture(count: 2) { set(defaultValue) }
                Spacer()
                NumberField(value: value, scale: scale, digits: digits, unit: unit) { set(min(range.upperBound, max(range.lowerBound, $0))) }
                Button { set(defaultValue) } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.borderless).opacity(value == defaultValue ? 0.3 : 1)
                    .help("Reset / 既定値に戻す")
            }
            Slider(value: Binding(get: { value }, set: { set($0) }), in: range)
        }
        .padding(.horizontal, 12).padding(.vertical, 3)
    }
}

struct ContentView: View {
    @EnvironmentObject var doc: Doc
    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Divider()
            HStack(spacing: 0) {
                LeftPanel().frame(width: 250)
                Divider()
                EditorArea()
                Divider()
                PropertiesPanel().frame(width: 290)
            }
        }
        .frame(minWidth: 1100, minHeight: 640)
    }
}

struct TopBar: View {
    @EnvironmentObject var doc: Doc
    var body: some View {
        HStack(spacing: 12) {
            Text("SyncMapper").font(.system(size: 15, weight: .bold))
            Text(doc.fileURL?.lastPathComponent ?? "Untitled").foregroundColor(.secondary)
            Spacer()
            Picker("", selection: $doc.target) {
                ForEach(EditTarget.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).frame(width: 200)
            .help("Surfaces: 面を合わせる / Screens: 各プロジェクターが Stage のどこを映すか")
            Spacer()
            Button { doc.playing.toggle() } label: {
                Image(systemName: doc.playing ? "pause.fill" : "play.fill").frame(width: 20)
            }
            .help(doc.playing ? "Pause (Space)" : "Play (Space)")
            Toggle(isOn: $doc.outputsOn) { Image(systemName: "rectangle.on.rectangle") }
                .toggleStyle(.button)
                .help("Outputs: 各 Screen を全画面（ディスプレイ未指定は窓）で出す。Esc で閉じる")
        }
        .padding(.horizontal, 14).frame(height: 46)
    }
}

struct LeftPanel: View {
    @EnvironmentObject var doc: Doc
    var body: some View {
        VStack(spacing: 0) {
            if doc.target == .surfaces { surfaces } else { screens }
            Divider()
            footage
        }
    }

    private var surfaces: some View {
        VStack(spacing: 0) {
            SectionTitle(text: "SURFACES", help: "1 が手前。ドラッグで並べ替え")
            List(selection: Binding(get: { doc.selSurface }, set: { doc.selSurface = $0 })) {
                ForEach(Array(doc.show.surfaces.enumerated()), id: \.element.id) { n, s in
                    HStack(spacing: 8) {
                        Text("\(n + 1)").foregroundColor(.secondary).frame(width: 18, alignment: .trailing)
                        Button { doc.editSurface(s.id) { $0.visible.toggle() } } label: { Image(systemName: s.visible ? "eye" : "eye.slash") }
                            .buttonStyle(.borderless)
                        Text(s.name).lineLimit(1)
                        Spacer()
                        Text(s.hasMesh ? "Mesh \(s.meshCols)×\(s.meshRows)" : "Quad").font(.caption).foregroundColor(.secondary)
                        if !s.masks.isEmpty { Image(systemName: "scissors").font(.caption).foregroundColor(.secondary) }
                    }
                    .tag(s.id)
                    .contextMenu { Button("Delete") { doc.deleteSurface(s.id) } }
                }
                .onMove { doc.show.surfaces.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.plain)
            HStack(spacing: 4) {
                Button { doc.addSurface(mesh: false) } label: { Image(systemName: "square") }.help("Add quad / 四角の面を足す")
                Button { doc.addSurface(mesh: true) } label: { Image(systemName: "square.grid.3x3") }.help("Add mesh / メッシュの面を足す")
                Spacer()
                Button { if let id = doc.selSurface { doc.deleteSurface(id) } } label: { Image(systemName: "trash") }
                    .help("Delete / 選んだ面を消す").disabled(doc.selSurface == nil)
            }
            .buttonStyle(.borderless).padding(8)
        }
    }

    private var screens: some View {
        VStack(spacing: 0) {
            SectionTitle(text: "SCREENS", help: "プロジェクター 1 台 = Screen 1 つ")
            List(selection: Binding(get: { doc.selScreen }, set: { doc.selScreen = $0 })) {
                ForEach(doc.show.screens) { s in
                    HStack {
                        Image(systemName: "videoprojector")
                        Text(s.name)
                        Spacer()
                        Text(s.display ?? "Window").font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                    .tag(s.id)
                    .contextMenu { Button("Delete") { doc.deleteScreen(s.id) } }
                }
            }
            .listStyle(.plain)
            HStack {
                Button { doc.addScreen() } label: { Image(systemName: "plus") }.help("Add screen / プロジェクターを足す")
                Spacer()
            }
            .buttonStyle(.borderless).padding(8)
        }
    }

    private var footage: some View {
        VStack(spacing: 0) {
            SectionTitle(text: "FOOTAGE", help: "面へドラッグ、ダブルクリック、右クリックで選んだ面に貼る。Finder から編集の画面の面へ落としてもよい")
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(doc.show.footage) { f in
                        HStack {
                            Image(systemName: icon(f.kind)).frame(width: 18)
                            Text(f.name).lineLimit(1)
                            Spacer()
                            if doc.missing(f) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                                    .help("ファイルが見つからない。右クリック > Replace で選び直す（.syncmap の横か footage フォルダに置けば自動で見つける）")
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { assign(f) }
                        .onDrag { NSItemProvider(object: ("syncmapper-footage:" + f.id.uuidString) as NSString) }
                        .contextMenu {
                            Button("Use on selected surface") { assign(f) }
                            if f.isFile { Button("Replace…") { replace(f) } }
                            Button("Delete") { doc.deleteFootage(f.id) }
                        }
                    }
                }
            }
            .frame(height: 170)
            HStack {
                Button { doc.addFootageFiles() } label: { Image(systemName: "plus") }.help("Add movies or images / 素材を足す")
                Button { doc.addSolid() } label: { Image(systemName: "paintpalette") }.help("Add a color / 単色を足す（色は面の Properties で変える）")
                Spacer()
            }
            .buttonStyle(.borderless).padding(8)
        }
    }

    private func assign(_ f: Footage) {
        if let id = doc.selSurface { doc.assign(f.id, to: id) }
    }

    /// Choose the file again for a footage whose file moved (keeps every surface that uses it).
    private func replace(_ f: Footage) {
        let p = NSOpenPanel()
        p.allowedContentTypes = f.kind == .movie ? [.movie] : [.image]
        guard p.runModal() == .OK, let url = p.url else { return }
        if let i = doc.show.footage.firstIndex(where: { $0.id == f.id }) {
            doc.show.footage[i].path = url.path
            doc.show.footage[i].name = url.lastPathComponent
        }
    }

    private func icon(_ k: FootageKind) -> String {
        switch k {
        case .movie: return "film"
        case .image: return "photo"
        case .grid: return "grid"
        case .solid: return "square.fill"
        }
    }
}

struct MetalStageView: NSViewRepresentable {
    let doc: Doc
    final class Coordinator { var renderer: StageView? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> MTKView {
        let v = MTKView()
        context.coordinator.renderer = StageView(view: v, screen: { nil }, stageAspect: { [weak doc] in
            guard let doc else { return 16.0 / 9.0 }
            return Double(doc.show.stageW) / Double(max(1, doc.show.stageH))
        })
        return v
    }
    func updateNSView(_ v: MTKView, context: Context) {}
}

struct EditorArea: View {
    @EnvironmentObject var doc: Doc
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Stage \(doc.show.stageW)×\(doc.show.stageH)").foregroundColor(.secondary)
                if doc.target == .surfaces, doc.surfaceIndex != nil {
                    Toggle(isOn: $doc.maskEdit) { Image(systemName: "scissors") }
                        .toggleStyle(.button)
                        .help("Mask: 押してから面の上をクリックすると、マスクの点を足す。点を選んで delete で消す")
                    if doc.maskEdit {
                        Button {
                            if let id = doc.selSurface { doc.editSurface(id) { $0.masks.append([]) } }
                        } label: { Image(systemName: "plus.circle") }
                            .help("New outline / 新しい輪郭を始める")
                    }
                }
                Toggle(isOn: $doc.guides) { Image(systemName: "square.dashed") }
                    .toggleStyle(.button)
                    .help("Guides (⌘G): 面の枠と各プロジェクターの枠を出力にも出す。光を見ながら合わせるとき")
                Toggle(isOn: $doc.testGrid) { Image(systemName: "grid") }
                    .toggleStyle(.button)
                    .help("Test grid (⌘T): 全部の面にテストの格子を出す。貼った素材はそのまま")
                Spacer()
                Text("点を選んで ←→↑↓ 1px / ⇧ 10px · ⌘Z で戻す").font(.caption).foregroundColor(.secondary)
            }
            .padding(.horizontal, 12).frame(height: 34)
            Divider()
            GeometryReader { g in
                ZStack {
                    MetalStageView(doc: doc)
                    EditorOverlay(size: g.size)
                }
            }
            .background(Color.black)
        }
    }
}

/// Handles over the Stage preview: surface corners, mesh nodes, mask points, screen corners.
struct EditorOverlay: View {
    @EnvironmentObject var doc: Doc
    let size: CGSize
    /// What was under the pointer when the drag started.
    @State private var pressed = false
    @State private var moving = false
    /// Picked point minus pointer, in Stage units (so the point does not jump to the pointer).
    @State private var grab = SIMD2<Double>(0, 0)
    @State private var startCorners: [P2]?
    /// Points move only after the pointer has moved this far (a click just picks).
    private let dragThreshold: CGFloat = 3

    var rect: CGRect {
        StageView.fit(size, aspect: Double(doc.show.stageW) / Double(max(1, doc.show.stageH)))
    }
    func toView(_ p: SIMD2<Double>) -> CGPoint {
        let r = rect
        return CGPoint(x: Double(r.minX) + p.x * Double(r.width), y: Double(r.minY) + p.y * Double(r.height))
    }
    func toStage(_ p: CGPoint) -> SIMD2<Double> {
        let r = rect
        return SIMD2(Double(p.x - r.minX) / Double(max(1, r.width)), Double(p.y - r.minY) / Double(max(1, r.height)))
    }

    /// The selected surface, only when it is shown (a hidden surface has no handles).
    var selected: Surface? {
        guard doc.target == .surfaces, let i = doc.surfaceIndex, doc.show.surfaces[i].visible else { return nil }
        return doc.show.surfaces[i]
    }

    var body: some View {
        Canvas { ctx, _ in
            ctx.stroke(Path(rect), with: .color(.gray.opacity(0.5)), lineWidth: 1)
            if doc.target == .surfaces {
                for s in doc.show.surfaces where s.visible {
                    let sel = s.id == doc.selSurface
                    ctx.stroke(outline(s), with: .color(sel ? UI.accent : .gray.opacity(0.7)), lineWidth: sel ? 2 : 1)
                }
                if let s = selected { drawHandles(&ctx, s) }
            } else {
                for s in doc.show.screens {
                    let sel = s.id == doc.selScreen
                    var p = Path()
                    let pts = s.corners.map { toView($0.simd) }
                    p.addLines(pts); p.closeSubpath()
                    ctx.stroke(p, with: .color(sel ? .orange : .gray), style: StrokeStyle(lineWidth: sel ? 2 : 1, dash: [6, 4]))
                    ctx.draw(Text(s.name).foregroundColor(sel ? .orange : .gray), at: CGPoint(x: pts[0].x + 40, y: pts[0].y + 12))
                    if sel {
                        for (k, q) in pts.enumerated() {
                            dot(&ctx, q, filled: doc.handle != .screenCorner(k), color: .orange)
                            ctx.draw(Text("\(k + 1)").font(.caption).foregroundColor(.white), at: CGPoint(x: q.x + 12, y: q.y - 10))
                        }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in
            pressed = false; moving = false; startCorners = nil
            doc.endGesture()
        })
        .onDrop(of: [.text, .fileURL], isTargeted: nil, perform: dropped)
    }

    func outline(_ s: Surface) -> Path {
        var p = Path()
        let n = 16
        var pts: [CGPoint] = []
        for i in 0...n { pts.append(toView(s.stagePoint(Double(i) / Double(n), 0))) }
        for i in 0...n { pts.append(toView(s.stagePoint(1, Double(i) / Double(n)))) }
        for i in 0...n { pts.append(toView(s.stagePoint(1 - Double(i) / Double(n), 1))) }
        for i in 0...n { pts.append(toView(s.stagePoint(0, 1 - Double(i) / Double(n)))) }
        p.addLines(pts); p.closeSubpath()
        return p
    }

    func dot(_ ctx: inout GraphicsContext, _ p: CGPoint, filled: Bool, color: Color, r: CGFloat = 6) {
        let e = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        if filled { ctx.fill(e, with: .color(color)) } else { ctx.fill(e, with: .color(.white)); ctx.stroke(e, with: .color(color), lineWidth: 3) }
    }

    func drawHandles(_ ctx: inout GraphicsContext, _ s: Surface) {
        if s.hasMesh {
            for j in 0...s.meshRows {
                for i in 0...s.meshCols {
                    let k = j * (s.meshCols + 1) + i
                    let corner = (i == 0 || i == s.meshCols) && (j == 0 || j == s.meshRows)
                    if corner { continue }
                    dot(&ctx, toView(s.nodePosition(i, j)), filled: doc.handle != .node(k), color: .cyan, r: 4)
                }
            }
        }
        for (k, c) in s.corners.enumerated() {
            let p = toView(c.simd)
            dot(&ctx, p, filled: doc.handle != .corner(k), color: UI.accent)
            ctx.draw(Text("\(k + 1)").font(.caption).foregroundColor(.white), at: CGPoint(x: p.x + 12, y: p.y - 10))
        }
        for (mi, m) in s.masks.enumerated() where !m.isEmpty {
            var p = Path()
            let pts = m.map { toView(s.stagePoint($0.x, $0.y)) }
            p.addLines(pts)
            if m.count >= 3 { p.closeSubpath() }
            ctx.stroke(p, with: .color(.pink), lineWidth: 1.5)
            for (pi, q) in pts.enumerated() { dot(&ctx, q, filled: doc.handle != .maskPoint(mi, pi), color: .pink, r: 3.5) }
        }
    }

    /// Where a handle is on the Stage now (nil if it no longer exists).
    func position(_ h: Handle) -> SIMD2<Double>? {
        guard doc.valid(h) else { return nil }
        switch h {
        case .corner(let k): return doc.surfaceIndex.map { doc.show.surfaces[$0].corners[k].simd }
        case .node(let k):
            guard let i = doc.surfaceIndex else { return nil }
            let s = doc.show.surfaces[i]
            return s.nodePosition(k % (s.meshCols + 1), k / (s.meshCols + 1))
        case .screenCorner(let k): return doc.screenIndex.map { doc.show.screens[$0].corners[k].simd }
        case .maskPoint(let m, let p):
            guard let i = doc.surfaceIndex else { return nil }
            let s = doc.show.surfaces[i]
            return s.stagePoint(s.masks[m][p].x, s.masks[m][p].y)
        }
    }

    /// The handle under the pointer, nearest first, within 12 points.
    func hit(_ p: CGPoint) -> Handle? {
        var best: (Handle, CGFloat)?
        func consider(_ h: Handle, _ q: CGPoint) {
            let d = hypot(q.x - p.x, q.y - p.y)
            if d < 12, d < (best?.1 ?? .infinity) { best = (h, d) }
        }
        if doc.target == .screens {
            if let i = doc.screenIndex { for (k, c) in doc.show.screens[i].corners.enumerated() { consider(.screenCorner(k), toView(c.simd)) } }
            return best?.0
        }
        guard let s = selected else { return nil }
        for (k, c) in s.corners.enumerated() { consider(.corner(k), toView(c.simd)) }
        if s.hasMesh {
            for j in 0...s.meshRows { for ii in 0...s.meshCols {
                let corner = (ii == 0 || ii == s.meshCols) && (j == 0 || j == s.meshRows)
                if !corner { consider(.node(j * (s.meshCols + 1) + ii), toView(s.nodePosition(ii, j))) }
            } }
        }
        for (mi, m) in s.masks.enumerated() { for (pi, q) in m.enumerated() { consider(.maskPoint(mi, pi), toView(s.stagePoint(q.x, q.y))) } }
        return best?.0
    }

    /// Topmost visible surface under the Stage point (with its mesh bend).
    func surfaceAt(_ q: SIMD2<Double>) -> UUID? {
        for s in doc.show.surfaces where s.visible {
            if let uv = s.surfacePoint(at: q), (0...1).contains(uv.x), (0...1).contains(uv.y) { return s.id }
        }
        return nil
    }

    /// Topmost screen whose frame contains the Stage point.
    func screenAt(_ q: SIMD2<Double>) -> UUID? {
        for s in doc.show.screens.reversed() {
            if let uv = s.homography.unmap(q.x, q.y), (0...1).contains(uv.x), (0...1).contains(uv.y) { return s.id }
        }
        return nil
    }

    func drag(_ v: DragGesture.Value) {
        let q = toStage(v.location)
        if !pressed {
            // Press: pick a handle, add a mask point, or pick (and get ready to move) a surface / screen.
            pressed = true
            moving = false
            // Leave any name / number field: its value is set and the keys come back to the Stage.
            NSApp.keyWindow?.makeFirstResponder(nil)
            doc.beginGesture()
            let q0 = toStage(v.startLocation)
            if let h = hit(v.startLocation), let at = position(h) {
                doc.handle = h
                grab = at - q0
                return
            }
            if doc.target == .surfaces, doc.maskEdit, let s = selected, let uv = s.surfacePoint(at: q0),
               (0...1).contains(uv.x), (0...1).contains(uv.y) {
                var m = s.masks.count - 1
                doc.editSurface(s.id) { x in
                    if x.masks.isEmpty { x.masks.append([]) }
                    m = x.masks.count - 1
                    x.masks[m].append(P2(uv.x, uv.y))
                }
                if let i = doc.surfaceIndex { doc.handle = .maskPoint(m, doc.show.surfaces[i].masks[m].count - 1) }
                grab = .zero
                return
            }
            doc.handle = nil
            if doc.target == .surfaces, let id = surfaceAt(q0) {
                doc.selSurface = id
                startCorners = doc.show.surfaces.first { $0.id == id }?.corners
            } else if doc.target == .screens, let id = screenAt(q0) {
                doc.selScreen = id
                startCorners = doc.show.screens.first { $0.id == id }?.corners
            }
            return
        }
        if !moving {
            guard hypot(v.translation.width, v.translation.height) >= dragThreshold else { return }
            moving = true
        }
        let p = q + grab
        let d = SIMD2(Double(v.translation.width) / Double(max(1, rect.width)), Double(v.translation.height) / Double(max(1, rect.height)))
        guard let h = doc.handle else {
            // Drag inside a surface / screen frame: move the whole of it.
            guard let start = startCorners else { return }
            if doc.target == .surfaces, let id = doc.selSurface {
                doc.editSurface(id) { $0.corners = start.map { P2($0.simd + d) } }
            } else if doc.target == .screens, let id = doc.selScreen {
                doc.editScreen(id) { $0.corners = start.map { P2($0.simd + d) } }
            }
            return
        }
        guard doc.valid(h) else { doc.handle = nil; return }
        switch h {
        case .corner(let k):
            if let id = doc.selSurface { doc.editSurface(id) { $0.corners[k] = P2(p) } }
        case .node(let k):
            if let id = doc.selSurface {
                doc.editSurface(id) { s in
                    let ii = k % (s.meshCols + 1), j = k / (s.meshCols + 1)
                    let base = s.homography.map(Double(ii) / Double(s.meshCols), Double(j) / Double(s.meshRows))
                    s.mesh[k] = P2(p - base)
                }
            }
        case .screenCorner(let k):
            if let id = doc.selScreen { doc.editScreen(id) { $0.corners[k] = P2(p) } }
        case .maskPoint(let m, let pi):
            if let id = doc.selSurface {
                doc.editSurface(id) { s in
                    guard let uv = s.surfacePoint(at: p) else { return }
                    s.masks[m][pi] = P2(min(1, max(0, uv.x)), min(1, max(0, uv.y)))
                }
            }
        }
    }

    /// Footage dragged from the list, or movie / image files from Finder, dropped on a surface.
    func dropped(_ providers: [NSItemProvider], at location: CGPoint) -> Bool {
        let target = surfaceAt(toStage(location)) ?? doc.selSurface
        let doc = self.doc
        var handled = false
        for pr in providers {
            if pr.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                _ = pr.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    DispatchQueue.main.async {
                        let ids = doc.addFootage(urls: [url])
                        if let f = ids.first, let target { doc.assign(f, to: target); doc.selSurface = target }
                    }
                }
            } else if pr.canLoadObject(ofClass: NSString.self) {
                handled = true
                _ = pr.loadObject(ofClass: NSString.self) { str, _ in
                    guard let ns = str as? NSString else { return }
                    let t = ns as String
                    guard t.hasPrefix("syncmapper-footage:"),
                          let f = UUID(uuidString: String(t.dropFirst("syncmapper-footage:".count))) else { return }
                    DispatchQueue.main.async {
                        if let target { doc.assign(f, to: target); doc.selSurface = target }
                    }
                }
            }
        }
        return handled
    }
}

struct PropertiesPanel: View {
    @EnvironmentObject var doc: Doc
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if doc.target == .surfaces, let i = doc.surfaceIndex { surface(doc.show.surfaces[i]) } else if doc.target == .screens, let i = doc.screenIndex { screen(doc.show.screens[i]) } else {
                    Text("Nothing selected").foregroundColor(.secondary).padding(12)
                }
                Divider().padding(.top, 8)
                SectionTitle(text: "STAGE", help: "面を描く平面。全部のプロジェクターに共通")
                HStack {
                    Text("Size").foregroundColor(.secondary)
                    Spacer()
                    NumberField(value: Double(doc.show.stageW)) { doc.show.stageW = Int(max(64, min(8192, $0))) }
                    Text("×")
                    NumberField(value: Double(doc.show.stageH)) { doc.show.stageH = Int(max(64, min(8192, $0))) }
                    Text("px").foregroundColor(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
            }
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(.secondary).padding(.horizontal, 12).padding(.bottom, 6)
    }

    /// Mesh count from a typed number: clamped before it becomes an Int.
    private func count(_ v: Double) -> Int { Int(max(1, min(16, v.rounded()))) }

    // Everything below holds the surface's id, not its place in the list, so a delete never reads a stale index.
    @ViewBuilder private func surface(_ s: Surface) -> some View {
        let id = s.id
        SectionTitle(text: "SURFACE")
        TextField("Name", text: Binding(get: { s.name }, set: { v in doc.editSurface(id) { $0.name = v } }))
            .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.vertical, 4)
        Picker("Source", selection: Binding(get: { s.footageID }, set: { v in doc.editSurface(id) { $0.footageID = v } })) {
            Text("None").tag(UUID?.none)
            ForEach(doc.show.footage) { f in Text(f.name).tag(UUID?.some(f.id)) }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        if let f = doc.show.footage(s.footageID), f.kind == .solid {
            ColorPicker("Color", selection: Binding(get: {
                let c = f.color ?? [1, 1, 1, 1]
                return Color(.sRGB, red: c[0], green: c[1], blue: c[2], opacity: c.count > 3 ? c[3] : 1)
            }, set: { col in
                guard let n = NSColor(col).usingColorSpace(.sRGB),
                      let k = doc.show.footage.firstIndex(where: { $0.id == f.id }) else { return }
                doc.show.footage[k].color = [Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent), Double(n.alphaComponent)]
            }))
            .padding(.horizontal, 12).padding(.vertical, 4)
            .help("この単色を使う面すべての色が変わる")
        }
        SliderRow(name: "Opacity", value: s.opacity, range: 0...1, defaultValue: 1, scale: 100, unit: "%") { v in doc.editSurface(id) { $0.opacity = v } }
        HStack {
            Text("Mesh").foregroundColor(.secondary)
            Spacer()
            Stepper(value: Binding(get: { s.meshCols }, set: { doc.setMesh(id, cols: $0, rows: s.meshRows) }), in: 1...16) {
                NumberField(value: Double(s.meshCols)) { doc.setMesh(id, cols: count($0), rows: s.meshRows) }
            }
            Text("×")
            Stepper(value: Binding(get: { s.meshRows }, set: { doc.setMesh(id, cols: s.meshCols, rows: $0) }), in: 1...16) {
                NumberField(value: Double(s.meshRows)) { doc.setMesh(id, cols: s.meshCols, rows: count($0)) }
            }
            Button { doc.setMesh(id, cols: s.meshCols, rows: s.meshRows) } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless).disabled(!s.hasMesh)
                .help("Reset mesh / メッシュの点を元に戻す")
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        if case .corner(let k)? = doc.handle, s.corners.indices.contains(k) {
            HStack {
                Text("Point \(k + 1)").foregroundColor(.secondary)
                Spacer()
                NumberField(value: s.corners[k].x, scale: Double(doc.show.stageW), unit: "px") { v in doc.editSurface(id) { $0.corners[k].x = v } }
                NumberField(value: s.corners[k].y, scale: Double(doc.show.stageH), unit: "px") { v in doc.editSurface(id) { $0.corners[k].y = v } }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        note("この面にだけ効く。メッシュの数を変えると点の位置は戻る（⌘Z で戻せる）")

        Divider()
        SectionTitle(text: "CROP", help: "素材のどこを面に貼るか")
        let names = ["Left", "Top", "Right", "Bottom"]
        ForEach(0..<4, id: \.self) { k in
            SliderRow(name: names[k], value: s.crop.indices.contains(k) ? s.crop[k] : 0, range: 0...1,
                      defaultValue: k < 2 ? 0 : 1, scale: 100, unit: "%") { v in
                doc.editSurface(id) { x in
                    guard x.crop.count == 4 else { return }
                    // Keep left < right and top < bottom (the picture never turns over).
                    switch k {
                    case 0: x.crop[0] = min(v, x.crop[2] - 0.01)
                    case 1: x.crop[1] = min(v, x.crop[3] - 0.01)
                    case 2: x.crop[2] = max(v, x.crop[0] + 0.01)
                    default: x.crop[3] = max(v, x.crop[1] + 0.01)
                    }
                    Surface.fixCrop(&x.crop)
                }
            }
        }
        note("素材の一部だけを貼る（0〜100%）")

        Divider()
        SectionTitle(text: "MASK", help: "上のはさみを押して面をクリックすると点を足す")
        Toggle("Invert (hide inside)", isOn: Binding(get: { s.maskInvert }, set: { v in doc.editSurface(id) { $0.maskInvert = v } }))
            .padding(.horizontal, 12).padding(.vertical, 4)
        HStack {
            Text("\(s.masks.filter { $0.count >= 3 }.count) outline(s)").foregroundColor(.secondary)
            Spacer()
            if case .maskPoint(let m, _)? = doc.handle, s.masks.indices.contains(m) {
                Button {
                    doc.handle = nil
                    doc.editSurface(id) { if $0.masks.indices.contains(m) { $0.masks.remove(at: m) } }
                } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless).help("Delete this outline / 選んだ点の輪郭を消す")
            }
            Button {
                doc.handle = nil
                doc.editSurface(id) { $0.masks = [] }
            } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).disabled(s.masks.isEmpty).help("Clear all outlines / 輪郭を全部消す")
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        note("輪郭の中だけ見せる。3 点以上で効く。点を選んで delete で 1 点消す")
    }

    @ViewBuilder private func screen(_ s: Screen) -> some View {
        let id = s.id
        let displays = Outputs.displays().map { $0.label }
        SectionTitle(text: "SCREEN")
        TextField("Name", text: Binding(get: { s.name }, set: { v in doc.editScreen(id) { $0.name = v } }))
            .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.vertical, 4)
        Picker("Display", selection: Binding(get: { s.display }, set: { v in doc.editScreen(id) { $0.display = v } })) {
            Text("Window").tag(String?.none)
            ForEach(displays, id: \.self) { n in Text(n).tag(String?.some(n)) }
            if let d = s.display, !displays.contains(d), Outputs.display(d) == nil {
                Text("\(d) (not connected)").tag(String?.some(d))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        .help("同じ型のプロジェクターは #1, #2（ディスプレイ設定での左からの順）で区別する")
        if case .screenCorner(let k)? = doc.handle, s.corners.indices.contains(k) {
            HStack {
                Text("Point \(k + 1)").foregroundColor(.secondary)
                Spacer()
                NumberField(value: s.corners[k].x, scale: Double(doc.show.stageW), unit: "px") { v in doc.editScreen(id) { $0.corners[k].x = v } }
                NumberField(value: s.corners[k].y, scale: Double(doc.show.stageH), unit: "px") { v in doc.editScreen(id) { $0.corners[k].y = v } }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        HStack {
            Text("Whole stage").foregroundColor(.secondary)
            Spacer()
            Button { doc.editScreen(id) { $0.corners = [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)] } } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .buttonStyle(.borderless).help("Whole stage / Stage 全体を映す")
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        note("点線の四隅 = このプロジェクターの絵が Stage のどこにかかるか。枠の中をドラッグで全体を動かす")
        Divider()
        SectionTitle(text: "EDGE BLEND", help: "プロジェクターの重なりをなだらかにする")
        let names = ["Left", "Right", "Top", "Bottom"]
        ForEach(0..<4, id: \.self) { k in
            SliderRow(name: names[k], value: s.blend.indices.contains(k) ? s.blend[k] : 0, range: 0...0.5, defaultValue: 0,
                      scale: 100, digits: 1, unit: "%") { v in
                doc.editScreen(id) { if $0.blend.count == 4 { $0.blend[k] = v } }
            }
        }
        SliderRow(name: "Gamma", value: s.gamma, range: 0.5...4, defaultValue: 2.2, digits: 2) { v in doc.editScreen(id) { $0.gamma = v } }
        note("このプロジェクター全体に効く")
    }
}
