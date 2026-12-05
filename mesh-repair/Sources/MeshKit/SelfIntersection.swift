import Foundation
import simd

/// Finds pairs of triangles that cut through each other, using a bounding volume hierarchy.
/// Triangles sharing a vertex are not tested (they touch by construction).
enum SelfIntersection {
    struct Result {
        var selfFaces: [Int32] = []          // faces intersecting a face of the same shell
        var overlapFaces: [Int32] = []       // faces intersecting another shell
        var overlappingShellPairs = 0
        var cancelled = false
    }

    struct Box { var lo: SIMD3<Float>; var hi: SIMD3<Float> }

    struct Node {
        var lo: SIMD3<Float>
        var hi: SIMD3<Float>
        var left: Int32     // child index, or -1 for a leaf
        var right: Int32
        var first: Int32    // leaf range into order[]
        var count: Int32
    }

    static func find(mesh: Mesh, skip: [Bool], shellOf: [Int32], cap: Int,
                     progress: ((Double) -> Void)?, cancelled: (() -> Bool)?) -> Result {
        let n = mesh.triangles.count
        var faces: [Int32] = []
        faces.reserveCapacity(n)
        for f in 0..<n where !skip[f] { faces.append(Int32(f)) }
        if faces.count < 2 { return Result() }

        // Triangle boxes, slightly inflated.
        let diag = Float(mesh.diagonal)
        let pad = max(diag * 1e-7, 1e-9)
        var boxes = [Box](repeating: Box(lo: .zero, hi: .zero), count: n)
        var centers = [SIMD3<Float>](repeating: .zero, count: n)
        for f in faces {
            let (a, b, c) = mesh.corners(Int(f))
            let fa = SIMD3<Float>(a), fb = SIMD3<Float>(b), fc = SIMD3<Float>(c)
            let lo = simd_min(simd_min(fa, fb), fc) - pad, hi = simd_max(simd_max(fa, fb), fc) + pad
            boxes[Int(f)] = Box(lo: lo, hi: hi)
            centers[Int(f)] = (lo + hi) * 0.5
        }

        // Build BVH (median split on longest axis).
        var order = faces
        var nodes: [Node] = []
        nodes.reserveCapacity(2 * faces.count / 4 + 2)
        func build(_ lo: Int, _ hi: Int) -> Int32 {
            var bl = boxes[Int(order[lo])].lo, bh = boxes[Int(order[lo])].hi
            var cl = centers[Int(order[lo])], ch = cl
            for i in lo..<hi {
                let b = boxes[Int(order[i])]
                bl = simd_min(bl, b.lo); bh = simd_max(bh, b.hi)
                let c = centers[Int(order[i])]
                cl = simd_min(cl, c); ch = simd_max(ch, c)
            }
            let idx = Int32(nodes.count)
            nodes.append(Node(lo: bl, hi: bh, left: -1, right: -1, first: Int32(lo), count: Int32(hi - lo)))
            if hi - lo <= 4 { return idx }
            let ext = ch - cl
            let axis = ext.x >= ext.y && ext.x >= ext.z ? 0 : (ext.y >= ext.z ? 1 : 2)
            let mid = (lo + hi) / 2
            order[lo..<hi].sort { centers[Int($0)][axis] < centers[Int($1)][axis] }
            let l = build(lo, mid)
            let r = build(mid, hi)
            nodes[Int(idx)].left = l
            nodes[Int(idx)].right = r
            return idx
        }
        _ = build(0, order.count)

        // Query every face against the tree in parallel chunks.
        let chunk = 2048
        let chunks = (faces.count + chunk - 1) / chunk
        final class Box2<T>: @unchecked Sendable { var v: T; init(_ v: T) { self.v = v } }
        let results = Box2([[SIMD2<Int32>]](repeating: [], count: chunks))
        let lock = NSLock()
        let done = Box2(0)
        let stop = Box2(false)
        let tris = mesh.triangles
        let pos = mesh.positions
        let nodesC = nodes, orderC = order, boxesC = boxes, facesC = faces

        DispatchQueue.concurrentPerform(iterations: chunks) { ci in
            if stop.v { return }
            var local: [SIMD2<Int32>] = []
            var stack: [Int32] = []
            stack.reserveCapacity(64)
            let end = min((ci + 1) * chunk, facesC.count)
            for i in (ci * chunk)..<end {
                let f = facesC[i]
                let bf = boxesC[Int(f)]
                let tf = tris[Int(f)]
                stack.removeAll(keepingCapacity: true)
                stack.append(0)
                while let ni = stack.popLast() {
                    let nd = nodesC[Int(ni)]
                    if any(nd.lo .> bf.hi) || any(nd.hi .< bf.lo) { continue }
                    if nd.left >= 0 { stack.append(nd.left); stack.append(nd.right); continue }
                    for j in Int(nd.first)..<Int(nd.first + nd.count) {
                        let g = orderC[j]
                        if g <= f { continue }
                        let bg = boxesC[Int(g)]
                        if any(bg.lo .> bf.hi) || any(bg.hi .< bf.lo) { continue }
                        let tg = tris[Int(g)]
                        if shares(tf, tg) { continue }
                        if intersects(pos, tf, tg) { local.append(SIMD2(f, g)) }
                    }
                }
            }
            lock.lock()
            results.v[ci] = local
            done.v += 1
            let d = done.v
            if let c = cancelled, c() { stop.v = true }
            lock.unlock()
            if ci % 8 == 0 { progress?(Double(d) / Double(chunks)) }
        }

        var res = Result()
        res.cancelled = stop.v
        var selfSet = Set<Int32>(), overlapSet = Set<Int32>()
        var shellPairs = Set<SIMD2<Int32>>()
        for list in results.v {
            for p in list {
                let sa = shellOf[Int(p.x)], sb = shellOf[Int(p.y)]
                if sa == sb {
                    selfSet.insert(p.x); selfSet.insert(p.y)
                } else {
                    overlapSet.insert(p.x); overlapSet.insert(p.y)
                    shellPairs.insert(SIMD2(min(sa, sb), max(sa, sb)))
                }
            }
        }
        res.selfFaces = Array(selfSet).sorted()
        res.overlapFaces = Array(overlapSet).sorted()
        res.overlappingShellPairs = shellPairs.count
        return res
    }

    @inline(__always) static func shares(_ a: Tri, _ b: Tri) -> Bool {
        a.x == b.x || a.x == b.y || a.x == b.z ||
        a.y == b.x || a.y == b.y || a.y == b.z ||
        a.z == b.x || a.z == b.y || a.z == b.z
    }

    /// True when an edge of one triangle passes through the interior of the other.
    @inline(__always) static func intersects(_ p: [V3], _ ta: Tri, _ tb: Tri) -> Bool {
        let a0 = p[Int(ta.x)], a1 = p[Int(ta.y)], a2 = p[Int(ta.z)]
        let b0 = p[Int(tb.x)], b1 = p[Int(tb.y)], b2 = p[Int(tb.z)]
        return segmentHits(a0, a1, b0, b1, b2) || segmentHits(a1, a2, b0, b1, b2) || segmentHits(a2, a0, b0, b1, b2) ||
               segmentHits(b0, b1, a0, a1, a2) || segmentHits(b1, b2, a0, a1, a2) || segmentHits(b2, b0, a0, a1, a2)
    }

    @inline(__always) static func segmentHits(_ s0: V3, _ s1: V3, _ a: V3, _ b: V3, _ c: V3) -> Bool {
        let d = s1 - s0
        let e1 = b - a, e2 = c - a
        let pv = simd_cross(d, e2)
        let det = simd_dot(e1, pv)
        let scale = simd_length(d) * simd_length(e1) * simd_length(e2)
        if abs(det) <= 1e-12 * scale { return false }   // parallel / coplanar: not counted
        let inv = 1 / det
        let s = s0 - a
        let u = simd_dot(s, pv) * inv
        // Inclusive on the triangle (a segment through a shared diagonal still counts),
        // exclusive on the segment ends (touching is not crossing).
        let eps = 1e-9
        if u < -eps || u > 1 + eps { return false }
        let q = simd_cross(s, e1)
        let v = simd_dot(d, q) * inv
        if v < -eps || u + v > 1 + eps { return false }
        let t = simd_dot(e2, q) * inv
        return t > eps && t < 1 - eps
    }
}
