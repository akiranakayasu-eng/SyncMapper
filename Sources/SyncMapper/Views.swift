import AppKit
import SwiftUI
import MetalKit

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

/// A number shown in blue; click to type a new value (Return sets, Esc cancels). AE style.
struct NumberField: View {
    let value: Double
    var scale: Double = 1      // shown = value * scale
    var digits: Int = 0
    var unit: String = ""
    let set: (Double) -> Void
    @State private var editing = false
    @State private var text = ""

    var body: some View {
        if editing {
            TextField("", text: $text, onCommit: {
                if let v = Double(text.replacingOccurrences(of: ",", with: "")) { set(v / scale) }
                editing = false
            })
            .textFieldStyle(.roundedBorder).frame(width: 70)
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
            List(selection: Binding(get: { doc.selSurface }, set: { doc.selSurface = $0; doc.handle = nil })) {
                ForEach(Array(doc.show.surfaces.enumerated()), id: \.element.id) { n, s in
                    HStack(spacing: 8) {
                        Text("\(n + 1)").foregroundColor(.secondary).frame(width: 18, alignment: .trailing)
                        Button {
                            if let i = doc.show.surfaces.firstIndex(where: { $0.id == s.id }) { doc.show.surfaces[i].visible.toggle() }
                        } label: { Image(systemName: s.visible ? "eye" : "eye.slash") }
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
            List(selection: Binding(get: { doc.selScreen }, set: { doc.selScreen = $0; doc.handle = nil })) {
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
            SectionTitle(text: "FOOTAGE", help: "右クリックで選んだ面に貼る")
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(doc.show.footage) { f in
                        HStack {
                            Image(systemName: icon(f.kind)).frame(width: 18)
                            Text(f.name).lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 12).padding(.vertical, 3)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { assign(f) }
                        .contextMenu {
                            Button("Use on selected surface") { assign(f) }
                            Button("Delete") { doc.deleteFootage(f.id) }
                        }
                    }
                }
            }
            .frame(height: 170)
            HStack {
                Button { doc.addFootageFiles() } label: { Image(systemName: "plus") }.help("Add movies or images / 素材を足す")
                Spacer()
            }
            .buttonStyle(.borderless).padding(8)
        }
    }

    private func assign(_ f: Footage) {
        if let i = doc.surfaceIndex { doc.show.surfaces[i].footageID = f.id }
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
            HStack {
                Text("Stage \(doc.show.stageW)×\(doc.show.stageH)").foregroundColor(.secondary)
                if doc.target == .surfaces, doc.surfaceIndex != nil {
                    Toggle(isOn: $doc.maskEdit) { Label("Mask", systemImage: "scissors") }
                        .toggleStyle(.button)
                        .help("押してから面の上をクリックすると、マスクの点を足す")
                    if doc.maskEdit {
                        Button("New outline") {
                            if let i = doc.surfaceIndex { doc.show.surfaces[i].masks.append([]) }
                        }
                    }
                }
                Spacer()
                Text("点を選んで ←→↑↓ 1px / ⇧ 10px").font(.caption).foregroundColor(.secondary)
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
    @State private var dragStart: [P2]?
    @State private var dragFrom: CGPoint?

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

    var body: some View {
        Canvas { ctx, _ in
            ctx.stroke(Path(rect), with: .color(.gray.opacity(0.5)), lineWidth: 1)
            if doc.target == .surfaces {
                for s in doc.show.surfaces where s.visible {
                    let sel = s.id == doc.selSurface
                    ctx.stroke(outline(s), with: .color(sel ? UI.accent : .gray.opacity(0.7)), lineWidth: sel ? 2 : 1)
                    if sel { drawHandles(&ctx, s) }
                }
            } else {
                for s in doc.show.screens {
                    let sel = s.id == doc.selScreen
                    var p = Path()
                    let pts = s.corners.map { toView($0.simd) }
                    p.addLines(pts); p.closeSubpath()
                    ctx.stroke(p, with: .color(sel ? .orange : .gray), style: StrokeStyle(lineWidth: sel ? 2 : 1, dash: [6, 4]))
                    ctx.draw(Text(s.name).foregroundColor(sel ? .orange : .gray), at: CGPoint(x: pts[0].x + 40, y: pts[0].y + 12))
                    if sel {
                        for (k, q) in pts.enumerated() { dot(&ctx, q, filled: doc.handle != .screenCorner(k), color: .orange) }
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged(drag).onEnded { _ in dragStart = nil; dragFrom = nil })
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
        guard let i = doc.surfaceIndex else { return nil }
        let s = doc.show.surfaces[i]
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

    /// Topmost visible surface containing the Stage point (by its four corners).
    func surfaceAt(_ q: SIMD2<Double>) -> UUID? {
        for s in doc.show.surfaces where s.visible {
            if let uv = s.homography.unmap(q.x, q.y), (0...1).contains(uv.x), (0...1).contains(uv.y) { return s.id }
        }
        return nil
    }

    func drag(_ v: DragGesture.Value) {
        let q = toStage(v.location)
        if dragFrom == nil {
            // Press: pick a handle, add a mask point, or pick / start moving a surface.
            dragFrom = v.startLocation
            if let h = hit(v.startLocation) {
                doc.handle = h
                return
            }
            if doc.target == .surfaces, doc.maskEdit, let i = doc.surfaceIndex,
               let uv = doc.show.surfaces[i].homography.unmap(q.x, q.y) {
                if doc.show.surfaces[i].masks.isEmpty { doc.show.surfaces[i].masks.append([]) }
                let m = doc.show.surfaces[i].masks.count - 1
                doc.show.surfaces[i].masks[m].append(P2(min(1, max(0, uv.x)), min(1, max(0, uv.y))))
                doc.handle = .maskPoint(m, doc.show.surfaces[i].masks[m].count - 1)
                return
            }
            doc.handle = nil
            if doc.target == .surfaces, let id = surfaceAt(q) {
                doc.selSurface = id
                if let i = doc.surfaceIndex { dragStart = doc.show.surfaces[i].corners }
            }
            return
        }
        let d = SIMD2(Double(v.translation.width) / Double(max(1, rect.width)), Double(v.translation.height) / Double(max(1, rect.height)))
        switch doc.handle {
        case .corner(let k)?:
            if let i = doc.surfaceIndex { doc.show.surfaces[i].corners[k] = P2(q) }
        case .node(let k)?:
            if let i = doc.surfaceIndex {
                let s = doc.show.surfaces[i]
                let ii = k % (s.meshCols + 1), j = k / (s.meshCols + 1)
                let base = s.homography.map(Double(ii) / Double(s.meshCols), Double(j) / Double(s.meshRows))
                doc.show.surfaces[i].mesh[k] = P2(q - base)
            }
        case .screenCorner(let k)?:
            if let i = doc.screenIndex { doc.show.screens[i].corners[k] = P2(q) }
        case .maskPoint(let m, let p)?:
            if let i = doc.surfaceIndex, let uv = doc.show.surfaces[i].homography.unmap(q.x, q.y) {
                doc.show.surfaces[i].masks[m][p] = P2(min(1, max(0, uv.x)), min(1, max(0, uv.y)))
            }
        case nil:
            // Drag inside a surface: move the whole surface.
            if let start = dragStart, let i = doc.surfaceIndex {
                doc.show.surfaces[i].corners = start.map { P2($0.simd + d) }
            }
        }
    }
}

struct PropertiesPanel: View {
    @EnvironmentObject var doc: Doc
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if doc.target == .surfaces, let i = doc.surfaceIndex { surface(i) } else if doc.target == .screens, let i = doc.screenIndex { screen(i) } else {
                    Text("Nothing selected").foregroundColor(.secondary).padding(12)
                }
                Divider().padding(.top, 8)
                SectionTitle(text: "STAGE", help: "面を描く平面。全部のプロジェクターに共通")
                HStack {
                    Text("Size").foregroundColor(.secondary)
                    Spacer()
                    NumberField(value: Double(doc.show.stageW)) { doc.show.stageW = max(64, min(8192, Int($0))) }
                    Text("×")
                    NumberField(value: Double(doc.show.stageH)) { doc.show.stageH = max(64, min(8192, Int($0))) }
                    Text("px").foregroundColor(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 4)
            }
        }
    }

    private func note(_ s: String) -> some View {
        Text(s).font(.caption).foregroundColor(.secondary).padding(.horizontal, 12).padding(.bottom, 6)
    }

    @ViewBuilder private func surface(_ i: Int) -> some View {
        let s = doc.show.surfaces[i]
        SectionTitle(text: "SURFACE")
        TextField("Name", text: Binding(get: { doc.show.surfaces[i].name }, set: { doc.show.surfaces[i].name = $0 }))
            .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.vertical, 4)
        Picker("Source", selection: Binding(get: { doc.show.surfaces[i].footageID }, set: { doc.show.surfaces[i].footageID = $0 })) {
            Text("None").tag(UUID?.none)
            ForEach(doc.show.footage) { f in Text(f.name).tag(UUID?.some(f.id)) }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        SliderRow(name: "Opacity", value: s.opacity, range: 0...1, defaultValue: 1, scale: 100, unit: "%") { doc.show.surfaces[i].opacity = $0 }
        HStack {
            Text("Mesh").foregroundColor(.secondary)
            Spacer()
            Stepper(value: Binding(get: { s.meshCols }, set: { doc.show.surfaces[i].setMesh(cols: $0, rows: s.meshRows) }), in: 1...16) {
                NumberField(value: Double(s.meshCols)) { doc.show.surfaces[i].setMesh(cols: Int($0), rows: s.meshRows) }
            }
            Text("×")
            Stepper(value: Binding(get: { s.meshRows }, set: { doc.show.surfaces[i].setMesh(cols: s.meshCols, rows: $0) }), in: 1...16) {
                NumberField(value: Double(s.meshRows)) { doc.show.surfaces[i].setMesh(cols: s.meshCols, rows: Int($0)) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        if let k = cornerIndex {
            HStack {
                Text("Point \(k + 1)").foregroundColor(.secondary)
                Spacer()
                NumberField(value: s.corners[k].x, scale: Double(doc.show.stageW), unit: "px") { doc.show.surfaces[i].corners[k].x = $0 }
                NumberField(value: s.corners[k].y, scale: Double(doc.show.stageH), unit: "px") { doc.show.surfaces[i].corners[k].y = $0 }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
        }
        Button("Reset mesh") { doc.show.surfaces[i].setMesh(cols: s.meshCols, rows: s.meshRows) }
            .padding(.horizontal, 12).disabled(!s.hasMesh)
        note("この面にだけ効く。メッシュの数を変えると点の位置は戻る")

        Divider()
        SectionTitle(text: "CROP", help: "素材のどこを面に貼るか")
        let names = ["Left", "Top", "Right", "Bottom"]
        ForEach(0..<4, id: \.self) { k in
            SliderRow(name: names[k], value: s.crop[k], range: 0...1, defaultValue: k < 2 ? 0 : 1, scale: 100, unit: "%") { v in
                doc.show.surfaces[i].crop[k] = v
            }
        }
        note("素材の一部だけを貼る（0〜100%）")

        Divider()
        SectionTitle(text: "MASK", help: "上の Mask を押して面をクリックすると点を足す")
        Toggle("Invert (hide inside)", isOn: Binding(get: { s.maskInvert }, set: { doc.show.surfaces[i].maskInvert = $0 }))
            .padding(.horizontal, 12).padding(.vertical, 4)
        HStack {
            Text("\(s.masks.filter { $0.count >= 3 }.count) outline(s)").foregroundColor(.secondary)
            Spacer()
            Button("Clear") { doc.show.surfaces[i].masks = []; doc.handle = nil }.disabled(s.masks.isEmpty)
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        note("輪郭の中だけ見せる。3 点以上で効く")
    }

    private var cornerIndex: Int? { if case .corner(let k)? = doc.handle { return k }; return nil }

    @ViewBuilder private func screen(_ i: Int) -> some View {
        let s = doc.show.screens[i]
        SectionTitle(text: "SCREEN")
        TextField("Name", text: Binding(get: { doc.show.screens[i].name }, set: { doc.show.screens[i].name = $0 }))
            .textFieldStyle(.roundedBorder).padding(.horizontal, 12).padding(.vertical, 4)
        Picker("Display", selection: Binding(get: { doc.show.screens[i].display }, set: { doc.show.screens[i].display = $0 })) {
            Text("Window").tag(String?.none)
            ForEach(NSScreen.screens.map { $0.localizedName }, id: \.self) { n in Text(n).tag(String?.some(n)) }
        }
        .padding(.horizontal, 12).padding(.vertical, 4)
        Button("Whole stage") { doc.show.screens[i].corners = [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)] }
            .padding(.horizontal, 12).padding(.vertical, 4)
        note("点線の四隅 = このプロジェクターの絵が Stage のどこにかかるか")
        Divider()
        SectionTitle(text: "EDGE BLEND", help: "プロジェクターの重なりをなだらかにする")
        let names = ["Left", "Right", "Top", "Bottom"]
        ForEach(0..<4, id: \.self) { k in
            SliderRow(name: names[k], value: s.blend[k], range: 0...0.5, defaultValue: 0, scale: 100, digits: 1, unit: "%") { v in
                doc.show.screens[i].blend[k] = v
            }
        }
        SliderRow(name: "Gamma", value: s.gamma, range: 0.5...4, defaultValue: 2.2, digits: 2) { doc.show.screens[i].gamma = $0 }
        note("このプロジェクター全体に効く")
    }
}
