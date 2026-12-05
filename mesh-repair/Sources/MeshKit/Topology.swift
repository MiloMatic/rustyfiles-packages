import Foundation

struct UnionFind {
    var parent: [Int32]
    init(_ n: Int) { parent = (0..<Int32(n)).map { $0 } }

    @inline(__always) mutating func find(_ x: Int32) -> Int32 {
        var r = x
        while parent[Int(r)] != r { r = parent[Int(r)] }
        var c = x
        while parent[Int(c)] != r { let n = parent[Int(c)]; parent[Int(c)] = r; c = n }
        return r
    }

    @inline(__always) mutating func union(_ a: Int32, _ b: Int32) {
        let ra = find(a), rb = find(b)
        if ra != rb { if ra < rb { parent[Int(rb)] = ra } else { parent[Int(ra)] = rb } }
    }
}

/// Undirected edges of a triangle mesh with the half-edges (face * 3 + corner) that use them.
/// Half-edge h of face f goes from triangles[f][k] to triangles[f][(k+1)%3], with h = 3f + k.
/// Faces listed in `skip` (degenerate ones) get no edges.
struct EdgeTable {
    var edgeOfHalfedge: [Int32]      // -1 for skipped faces
    var start: [Int32]               // CSR offsets, count = edges + 1
    var halfedges: [Int32]           // half-edges grouped by edge
    var v0: [Int32]
    var v1: [Int32]

    var edgeCount: Int { v0.count }
    @inline(__always) func faceCount(_ e: Int) -> Int { Int(start[e + 1] - start[e]) }
    @inline(__always) func halfedgesOf(_ e: Int) -> ArraySlice<Int32> { halfedges[Int(start[e])..<Int(start[e + 1])] }

    init(mesh: Mesh, skip: [Bool]? = nil) {
        let tris = mesh.triangles
        struct HK { var k: UInt64; var h: Int32 }
        var keys: [HK] = []
        keys.reserveCapacity(tris.count * 3)
        for f in 0..<tris.count {
            if let s = skip, s[f] { continue }
            let t = tris[f]
            for k in 0..<3 {
                let a = UInt64(UInt32(bitPattern: t[k])), b = UInt64(UInt32(bitPattern: t[(k + 1) % 3]))
                if a == b { continue }
                keys.append(HK(k: a < b ? (a << 32 | b) : (b << 32 | a), h: Int32(f * 3 + k)))
            }
        }
        keys.sort { $0.k < $1.k }
        edgeOfHalfedge = [Int32](repeating: -1, count: tris.count * 3)
        start = []
        halfedges = []
        v0 = []
        v1 = []
        start.reserveCapacity(keys.count / 2 + 1)
        halfedges.reserveCapacity(keys.count)
        var i = 0
        while i < keys.count {
            let k = keys[i].k
            let e = Int32(v0.count)
            start.append(Int32(halfedges.count))
            v0.append(Int32(truncatingIfNeeded: k >> 32))
            v1.append(Int32(truncatingIfNeeded: k & 0xffff_ffff))
            while i < keys.count && keys[i].k == k {
                halfedges.append(keys[i].h)
                edgeOfHalfedge[Int(keys[i].h)] = e
                i += 1
            }
        }
        start.append(Int32(halfedges.count))
    }

    /// Start vertex of a half-edge.
    @inline(__always) static func from(_ mesh: Mesh, _ h: Int32) -> Int32 {
        mesh.triangles[Int(h / 3)][Int(h % 3)]
    }
}

enum Topo {
    /// Union-find over face corners (3f+k) where corners at the same vertex are joined through
    /// manifold edges (exactly two faces). Each root at a vertex is one "fan" of faces.
    static func cornerFans(mesh: Mesh, edges: EdgeTable) -> UnionFind {
        var uf = UnionFind(mesh.triangles.count * 3)
        for e in 0..<edges.edgeCount where edges.faceCount(e) == 2 {
            let hs = edges.halfedgesOf(e)
            let h0 = hs[hs.startIndex], h1 = hs[hs.startIndex + 1]
            let f0 = Int(h0 / 3), f1 = Int(h1 / 3)
            let t0 = mesh.triangles[f0], t1 = mesh.triangles[f1]
            for v in [edges.v0[e], edges.v1[e]] {
                guard let k0 = cornerIndex(t0, v), let k1 = cornerIndex(t1, v) else { continue }
                uf.union(Int32(f0 * 3 + k0), Int32(f1 * 3 + k1))
            }
        }
        return uf
    }

    @inline(__always) static func cornerIndex(_ t: Tri, _ v: Int32) -> Int? {
        t.x == v ? 0 : (t.y == v ? 1 : (t.z == v ? 2 : nil))
    }

    /// Faces connected through any shared edge (shells / bodies). Returns component id per face (-1 for skipped).
    static func shells(mesh: Mesh, edges: EdgeTable, skip: [Bool]?) -> (ids: [Int32], count: Int) {
        var uf = UnionFind(mesh.triangles.count)
        for e in 0..<edges.edgeCount {
            let hs = edges.halfedgesOf(e)
            let f0 = hs[hs.startIndex] / 3
            for h in hs.dropFirst() { uf.union(f0, h / 3) }
        }
        return label(&uf, count: mesh.triangles.count, skip: skip)
    }

    static func label(_ uf: inout UnionFind, count: Int, skip: [Bool]?) -> (ids: [Int32], count: Int) {
        var ids = [Int32](repeating: -1, count: count)
        var map = [Int32: Int32]()
        for f in 0..<count {
            if let s = skip, s[f] { continue }
            let r = uf.find(Int32(f))
            if let id = map[r] { ids[f] = id } else { let id = Int32(map.count); map[r] = id; ids[f] = id }
        }
        return (ids, map.count)
    }

    /// Consistent orientation through manifold edges. Returns per-face flip bit and patch id
    /// (faces connected through 2-face edges), plus whether each patch is closed (all its edges have 2 faces).
    struct Orientation {
        var flip: [Bool]
        var patch: [Int32]
        var patchCount: Int
        var closed: [Bool]
        var conflicts: Int   // non-orientable spots
    }

    static func orient(mesh: Mesh, edges: EdgeTable, skip: [Bool]?) -> Orientation {
        let n = mesh.triangles.count
        var flip = [Bool](repeating: false, count: n)
        var patch = [Int32](repeating: -1, count: n)
        var closed: [Bool] = []
        var conflicts = 0
        var stack: [Int32] = []
        var pc: Int32 = 0
        for seed in 0..<n {
            if patch[seed] >= 0 { continue }
            if let s = skip, s[seed] { continue }
            patch[seed] = pc
            var isClosed = true
            stack.append(Int32(seed))
            while let f = stack.popLast() {
                for k in 0..<3 {
                    let h = Int(f) * 3 + k
                    let e = Int(edges.edgeOfHalfedge[h])
                    if e < 0 { continue }
                    if edges.faceCount(e) != 2 { isClosed = false; continue }
                    let hs = edges.halfedgesOf(e)
                    let o = Int(hs[hs.startIndex] == Int32(h) ? hs[hs.startIndex + 1] : hs[hs.startIndex])
                    let g = o / 3
                    // same direction means the two faces wind inconsistently
                    let same = EdgeTable.from(mesh, Int32(h)) == EdgeTable.from(mesh, Int32(o))
                    let want = flip[Int(f)] != same
                    if patch[g] < 0 {
                        patch[g] = pc
                        flip[g] = want
                        stack.append(Int32(g))
                    } else if patch[g] == pc && flip[g] != want {
                        conflicts += 1
                    }
                }
            }
            closed.append(isClosed)
            pc += 1
        }
        return Orientation(flip: flip, patch: patch, patchCount: Int(pc), closed: closed, conflicts: conflicts / 2)
    }

    /// Ray parity test: is point p inside the closed surface made of `faces`?
    static func contains(mesh: Mesh, faces: [Int32], point p: V3) -> Bool {
        let d = simd_normalize(V3(0.5772156649, 0.6513197, 0.4925611))
        var hits = 0
        for f in faces {
            let (a, b, c) = mesh.corners(Int(f))
            if let t = Geo.rayTriangle(origin: p, dir: d, a, b, c), t > 1e-12 { hits += 1 }
        }
        return hits % 2 == 1
    }
}

import simd

enum Geo {
    /// Möller–Trumbore ray / triangle, returns t.
    @inline(__always)
    static func rayTriangle(origin o: V3, dir d: V3, _ a: V3, _ b: V3, _ c: V3) -> Double? {
        let e1 = b - a, e2 = c - a
        let p = simd_cross(d, e2)
        let det = simd_dot(e1, p)
        if abs(det) < 1e-18 { return nil }
        let inv = 1 / det
        let s = o - a
        let u = simd_dot(s, p) * inv
        if u < 0 || u > 1 { return nil }
        let q = simd_cross(s, e1)
        let v = simd_dot(d, q) * inv
        if v < 0 || u + v > 1 { return nil }
        return simd_dot(e2, q) * inv
    }
}
