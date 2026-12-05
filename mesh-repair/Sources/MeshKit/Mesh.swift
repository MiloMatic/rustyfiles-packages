import Foundation
import simd

public typealias V3 = SIMD3<Double>
public typealias Tri = SIMD3<Int32>

/// Extra attributes of a 3MF <triangle> besides v1/v2/v3, kept verbatim (name, raw XML value).
/// Slicers store painting here (paint_color, paint_supports, slic3rpe:mmu_segmentation ...),
/// the 3MF core spec stores material/color references (pid, p1, p2, p3).
public struct TriAttr {
    public var pairs: [(name: String, value: String)]
    public init(pairs: [(name: String, value: String)]) { self.pairs = pairs }

    /// True when the attributes hold anything besides the core property references.
    public var hasPaint: Bool { pairs.contains { !TriAttr.coreNames.contains($0.name) } }

    static let coreNames: Set<String> = ["pid", "p1", "p2", "p3"]

    /// Attributes for the same triangle with reversed winding: per-vertex properties follow
    /// their vertices (p2 <-> p3); painting data is encoded relative to the vertex order and is dropped.
    public func flipped() -> TriAttr? {
        var out: [(name: String, value: String)] = []
        let p2 = pairs.first { $0.name == "p2" }?.value
        let p3 = pairs.first { $0.name == "p3" }?.value
        for p in pairs where TriAttr.coreNames.contains(p.name) {
            switch p.name {
            case "p2": if let v = p3 { out.append(("p2", v)) }
            case "p3": if let v = p2 { out.append(("p3", v)) }
            default: out.append(p)
            }
        }
        if p2 == nil, let v = p3 { out.append(("p2", v)) }
        if p3 == nil, let v = p2 { out.append(("p3", v)) }
        return out.isEmpty ? nil : TriAttr(pairs: out)
    }

    /// Attributes for a new triangle made next to this one: same material, no painting.
    public func baseOnly() -> TriAttr? {
        let out = pairs.filter { $0.name == "pid" || $0.name == "p1" }
        return out.isEmpty ? nil : TriAttr(pairs: out)
    }
}

public struct Mesh {
    public var positions: [V3]
    public var triangles: [Tri]
    /// Either empty (no triangle has extra attributes) or one entry per triangle.
    public var attributes: [TriAttr?]

    public init(positions: [V3] = [], triangles: [Tri] = [], attributes: [TriAttr?] = []) {
        self.positions = positions
        self.triangles = triangles
        self.attributes = attributes
    }

    public var hasAttributes: Bool { !attributes.isEmpty }

    @inline(__always) public func attr(_ f: Int) -> TriAttr? { attributes.isEmpty ? nil : attributes[f] }

    public var bounds: (min: V3, max: V3) {
        guard var lo = positions.first else { return (V3(repeating: 0), V3(repeating: 0)) }
        var hi = lo
        for p in positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        return (lo, hi)
    }

    public var diagonal: Double { let b = bounds; return simd_length(b.max - b.min) }

    @inline(__always) public func corners(_ f: Int) -> (V3, V3, V3) {
        let t = triangles[f]
        return (positions[Int(t.x)], positions[Int(t.y)], positions[Int(t.z)])
    }

    /// Twice the area vector (unnormalized normal).
    @inline(__always) public func crossVector(_ f: Int) -> V3 {
        let (a, b, c) = corners(f)
        return simd_cross(b - a, c - a)
    }

    @inline(__always) public func isIndexDegenerate(_ f: Int) -> Bool {
        let t = triangles[f]
        return t.x == t.y || t.y == t.z || t.x == t.z
    }

    /// Zero-area triangle: repeated vertex, or all three corners on one line (within double precision noise).
    public func isDegenerate(_ f: Int) -> Bool {
        if isIndexDegenerate(f) { return true }
        let (a, b, c) = corners(f)
        let l = max(simd_length_squared(b - a), simd_length_squared(c - b), simd_length_squared(a - c))
        if l == 0 { return true }
        return simd_length(simd_cross(b - a, c - a)) <= 1e-12 * l
    }

    /// Rounds every coordinate to the nearest 32-bit float, as STL stores them.
    public mutating func roundToFloat() {
        for i in positions.indices { positions[i] = V3(SIMD3<Float>(positions[i])) }
    }

    /// Merge vertices with identical coordinates. Returns the number of vertices removed.
    @discardableResult
    public mutating func weldExact() -> Int {
        var map = [V3: Int32](minimumCapacity: positions.count)
        var newPos: [V3] = []
        newPos.reserveCapacity(positions.count)
        var remap = [Int32](repeating: 0, count: positions.count)
        for (i, p) in positions.enumerated() {
            if let j = map[p] { remap[i] = j } else {
                let j = Int32(newPos.count)
                map[p] = j
                newPos.append(p)
                remap[i] = j
            }
        }
        let removed = positions.count - newPos.count
        if removed > 0 {
            positions = newPos
            for f in triangles.indices {
                let t = triangles[f]
                triangles[f] = Tri(remap[Int(t.x)], remap[Int(t.y)], remap[Int(t.z)])
            }
        }
        return removed
    }

    /// Drop vertices that no triangle uses.
    public mutating func compactVertices() {
        var used = [Int32](repeating: -1, count: positions.count)
        var newPos: [V3] = []
        newPos.reserveCapacity(positions.count)
        for f in triangles.indices {
            var t = triangles[f]
            for k in 0..<3 {
                let v = Int(t[k])
                if used[v] < 0 { used[v] = Int32(newPos.count); newPos.append(positions[v]) }
                t[k] = used[v]
            }
            triangles[f] = t
        }
        positions = newPos
    }

    /// Keep only the triangles where keep[f] is true.
    public mutating func filterTriangles(_ keep: [Bool]) {
        var nt: [Tri] = []
        nt.reserveCapacity(triangles.count)
        var na: [TriAttr?] = []
        if hasAttributes { na.reserveCapacity(triangles.count) }
        for f in triangles.indices where keep[f] {
            nt.append(triangles[f])
            if hasAttributes { na.append(attributes[f]) }
        }
        triangles = nt
        attributes = na
    }

    public mutating func appendTriangle(_ t: Tri, attr: TriAttr?) {
        triangles.append(t)
        if hasAttributes {
            attributes.append(attr)
        } else if attr != nil {
            attributes = [TriAttr?](repeating: nil, count: triangles.count - 1)
            attributes.append(attr)
        }
    }

    public mutating func setAttr(_ f: Int, _ a: TriAttr?) {
        if hasAttributes { attributes[f] = a }
        else if a != nil {
            attributes = [TriAttr?](repeating: nil, count: triangles.count)
            attributes[f] = a
        }
    }

    public mutating func flipTriangle(_ f: Int) {
        let t = triangles[f]
        triangles[f] = Tri(t.x, t.z, t.y)
        if hasAttributes, let a = attributes[f] { attributes[f] = a.flipped() }
    }

    public func signedVolume(of faces: [Int32]) -> Double {
        var v = 0.0
        for f in faces {
            let (a, b, c) = corners(Int(f))
            v += simd_dot(a, simd_cross(b, c))
        }
        return v / 6
    }
}

/// 3MF style affine transform (row-vector convention: p' = p * M).
public struct Affine {
    public var m: simd_double4x4  // column-vector convention internally
    public static let identity = Affine(m: matrix_identity_double4x4)
    public init(m: simd_double4x4) { self.m = m }

    /// From the 12 numbers of a 3MF transform attribute: m00 m01 m02 m10 m11 m12 m20 m21 m22 m30 m31 m32.
    public init?(threeMF s: String) {
        let v = s.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).compactMap { Double($0) }
        guard v.count == 12 else { return nil }
        // x' = m00 x + m10 y + m20 z + m30 ...
        m = simd_double4x4(columns: (
            SIMD4(v[0], v[1], v[2], 0),
            SIMD4(v[3], v[4], v[5], 0),
            SIMD4(v[6], v[7], v[8], 0),
            SIMD4(v[9], v[10], v[11], 1)))
    }

    public func apply(_ p: V3) -> V3 {
        let r = m * SIMD4(p.x, p.y, p.z, 1)
        return V3(r.x, r.y, r.z)
    }

    /// self applied after `inner`.
    public func after(_ inner: Affine) -> Affine { Affine(m: m * inner.m) }
}
