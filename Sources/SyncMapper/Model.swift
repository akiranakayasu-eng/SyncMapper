import Foundation
import simd

// SyncMapper stage 1: one Mac, surfaces drawn on a Stage, each Screen (projector) shows part of it.
// Coordinates: the Stage is the unit square, x to the right, y DOWN (as on screen).
// A Surface's own coordinates (u, v) are also the unit square, (0,0) = its top-left corner.

struct P2: Codable, Equatable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    var simd: SIMD2<Double> { SIMD2(x, y) }
    init(_ s: SIMD2<Double>) { x = s.x; y = s.y }
}

enum FootageKind: String, Codable { case movie, image, grid, solid }

struct Footage: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var kind: FootageKind
    var path: String?
    /// RGBA 0...1 for .solid
    var color: [Double]?
}

struct Surface: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var visible = true
    var footageID: UUID?
    var opacity = 1.0
    /// Top-left, top-right, bottom-right, bottom-left, on the Stage.
    var corners: [P2]
    var meshCols = 1
    var meshRows = 1
    /// Offsets of the mesh nodes from where the four corners put them, (cols+1)*(rows+1), on the Stage.
    var mesh: [P2] = Array(repeating: P2(0, 0), count: 4)
    /// The part of the footage shown: u0, v0, u1, v1 (0...1 of the footage).
    var crop: [Double] = [0, 0, 1, 1]
    /// Mask outlines in the surface's (u, v). Inside shows (or hides when maskInvert).
    var masks: [[P2]] = []
    var maskInvert = false

    static func quad(_ name: String, center c: P2, size s: Double, mesh: (Int, Int) = (1, 1)) -> Surface {
        let h = s / 2
        var x = Surface(name: name, corners: [P2(c.x - h, c.y - h * 0.75), P2(c.x + h, c.y - h * 0.75),
                                               P2(c.x + h, c.y + h * 0.75), P2(c.x - h, c.y + h * 0.75)])
        x.setMesh(cols: mesh.0, rows: mesh.1)
        return x
    }

    mutating func setMesh(cols: Int, rows: Int) {
        meshCols = max(1, min(16, cols))
        meshRows = max(1, min(16, rows))
        mesh = Array(repeating: P2(0, 0), count: (meshCols + 1) * (meshRows + 1))
    }

    var homography: Homography { Homography(corners.map { $0.simd }) }

    /// Where the surface point (u, v) lands on the Stage.
    func stagePoint(_ u: Double, _ v: Double) -> SIMD2<Double> {
        homography.map(u, v) + meshOffset(u, v)
    }

    func nodePosition(_ i: Int, _ j: Int) -> SIMD2<Double> {
        let k = j * (meshCols + 1) + i
        return homography.map(Double(i) / Double(meshCols), Double(j) / Double(meshRows)) + mesh[k].simd
    }

    var hasMesh: Bool { meshCols > 1 || meshRows > 1 }

    private static func catmull(_ p0: Double, _ p1: Double, _ p2: Double, _ p3: Double, _ t: Double) -> Double {
        let t2 = t * t, t3 = t2 * t
        return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
    }

    /// Smooth (Catmull-Rom) mesh offset at (u, v), as in SyncPlayer's Warp.
    func meshOffset(_ u: Double, _ v: Double) -> SIMD2<Double> {
        let cols = meshCols, rows = meshRows
        guard mesh.count == (cols + 1) * (rows + 1), mesh.contains(where: { $0.x != 0 || $0.y != 0 }) else { return .zero }
        let fx = u * Double(cols), fy = v * Double(rows)
        let ix = min(cols - 1, max(0, Int(floor(fx)))), iy = min(rows - 1, max(0, Int(floor(fy))))
        let tx = fx - Double(ix), ty = fy - Double(iy)
        func node(_ i: Int, _ j: Int) -> SIMD2<Double> {
            mesh[min(rows, max(0, j)) * (cols + 1) + min(cols, max(0, i))].simd
        }
        var out = SIMD2<Double>(0, 0)
        for k in 0..<2 {
            var col = [Double](repeating: 0, count: 4)
            for r in 0..<4 {
                let j = iy - 1 + r
                col[r] = Surface.catmull(node(ix - 1, j)[k], node(ix, j)[k], node(ix + 1, j)[k], node(ix + 2, j)[k], tx)
            }
            out[k] = Surface.catmull(col[0], col[1], col[2], col[3], ty)
        }
        return out
    }
}

/// A projector. Its picture covers the quad `corners` of the Stage (TL, TR, BR, BL of the projector frame).
/// One projector: the whole Stage. Several: each covers its part, the overlaps are blended.
struct Screen: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// NSScreen.localizedName of the display it goes to; nil = a normal window (for trying without a projector).
    var display: String?
    var corners: [P2] = [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)]
    /// Edge blend widths as a fraction of the output: left, right, top, bottom.
    var blend: [Double] = [0, 0, 0, 0]
    var gamma = 2.2
    var homography: Homography { Homography(corners.map { $0.simd }) }
}

struct MapShow: Codable, Equatable {
    var version = 1
    var stageW = 1920
    var stageH = 1080
    var footage: [Footage]
    /// Front first (1 = front, as in the list).
    var surfaces: [Surface]
    var screens: [Screen]

    static func starter() -> MapShow {
        let grid = Footage(name: "Test Grid", kind: .grid)
        let white = Footage(name: "White", kind: .solid, color: [1, 1, 1, 1])
        var s1 = Surface.quad("Surface 1", center: P2(0.3, 0.5), size: 0.3)
        s1.footageID = grid.id
        var s2 = Surface.quad("Surface 2", center: P2(0.7, 0.5), size: 0.3, mesh: (4, 3))
        s2.footageID = grid.id
        return MapShow(footage: [grid, white], surfaces: [s1, s2], screens: [Screen(name: "Screen 1")])
    }

    func footage(_ id: UUID?) -> Footage? { footage.first { $0.id == id } }
}

/// Projective map of the unit square onto a quad (Heckbert), corners in the order
/// (0,0) (1,0) (1,1) (0,1). Same maths as SyncPlayer's Warp.Homography.
struct Homography {
    let a, b, c, d, e, f, g, h: Double
    init(_ q: [SIMD2<Double>]) {
        let x0 = q[0].x, y0 = q[0].y, x1 = q[1].x, y1 = q[1].y, x2 = q[2].x, y2 = q[2].y, x3 = q[3].x, y3 = q[3].y
        let dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3
        let dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3
        let den = dx1 * dy2 - dx2 * dy1
        if (abs(dx3) < 1e-12 && abs(dy3) < 1e-12) || abs(den) < 1e-12 {
            a = x1 - x0; b = x3 - x0; c = x0
            d = y1 - y0; e = y3 - y0; f = y0
            g = 0; h = 0
        } else {
            g = (dx3 * dy2 - dx2 * dy3) / den
            h = (dx1 * dy3 - dx3 * dy1) / den
            a = x1 - x0 + g * x1; b = x3 - x0 + h * x3; c = x0
            d = y1 - y0 + g * y1; e = y3 - y0 + h * y3; f = y0
        }
    }
    func map(_ u: Double, _ v: Double) -> SIMD2<Double> {
        let w = g * u + h * v + 1
        return SIMD2((a * u + b * v + c) / w, (d * u + e * v + f) / w)
    }
    func unmap(_ x: Double, _ y: Double) -> SIMD2<Double>? {
        let a11 = a - g * x, a12 = b - h * x, b1 = x - c
        let a21 = d - g * y, a22 = e - h * y, b2 = y - f
        let det = a11 * a22 - a12 * a21
        guard abs(det) > 1e-12 else { return nil }
        return SIMD2((b1 * a22 - a12 * b2) / det, (a11 * b2 - a21 * b1) / det)
    }
    /// Column-major 3x3 for the shader: (u, v, 1) -> (x*w, y*w, w).
    var matrix: simd_float3x3 {
        simd_float3x3(columns: (SIMD3(Float(a), Float(d), Float(g)),
                                SIMD3(Float(b), Float(e), Float(h)),
                                SIMD3(Float(c), Float(f), 1)))
    }
}
