import Foundation
import simd

public struct RepairOptions: Sendable {
    /// Holes whose boundary has more edges than this are left open.
    public var maxHoleEdges = 20_000
    /// STL stores no vertex indices, so a vertex split into two copies at the same spot would be
    /// merged again when the file is loaded. With this on, copies move 1 µm into their own fan.
    public var nudgeSplitVertices = false
    /// STL keeps coordinates as 32-bit floats: with this on, the repair works on the coordinates
    /// as they will be written, so a face that only has area in more precise numbers (or a
    /// nudge smaller than a float step) is dealt with here instead of turning up in the file.
    public var floatPositions = false
    public init() {}
}

public struct RepairLog: Sendable {
    public var removedDegenerate = 0
    public var splitSlivers = 0
    public var removedDuplicates = 0
    public var stitchedVertices = 0
    public var splitVertices = 0
    public var removedFinFaces = 0
    public var flippedFaces = 0
    public var zippedSeams = 0
    public var removedFlatShells = 0
    public var filledHoles = 0
    public var addedFaces = 0
    public var skippedHoles = 0
    public var paintLostFaces = 0

    public var lines: [String] {
        var l: [String] = []
        if removedDegenerate > 0 { l.append("Removed \(removedDegenerate) degenerate faces") }
        if splitSlivers > 0 { l.append("Collapsed \(splitSlivers) zero-area slivers") }
        if removedDuplicates > 0 { l.append("Removed \(removedDuplicates) duplicate faces") }
        if stitchedVertices > 0 { l.append("Stitched \(stitchedVertices) vertices across small gaps") }
        if splitVertices > 0 { l.append("Separated \(splitVertices) non-manifold vertices") }
        if removedFinFaces > 0 { l.append("Removed \(removedFinFaces) faces from internal walls/fins") }
        if removedFlatShells > 0 { l.append("Removed \(removedFlatShells) closed shells with no volume") }
        if zippedSeams > 0 { l.append("Closed \(zippedSeams) zero-width seams") }
        if flippedFaces > 0 { l.append("Flipped \(flippedFaces) faces") }
        if filledHoles > 0 { l.append("Filled \(filledHoles) holes with \(addedFaces) new faces") }
        if skippedHoles > 0 { l.append("Left \(skippedHoles) very large openings unfilled") }
        if paintLostFaces > 0 { l.append("Painting removed from \(paintLostFaces) changed faces") }
        return l
    }
}

public enum Repairer {
    public static func repair(_ input: Mesh, options: RepairOptions = RepairOptions(),
                              progress: ((Double) -> Void)? = nil) -> (Mesh, RepairLog) {
        var m = input
        if options.floatPositions { m.roundToFloat() }
        var log = RepairLog()
        let paintedBefore = countPainted(m)

        m.weldExact()
        progress?(0.05)

        log.splitSlivers = collapseSlivers(&m)
        log.removedDegenerate = removeDegenerate(&m)
        log.removedDuplicates = removeDuplicates(&m)
        progress?(0.15)

        log.stitchedVertices = stitchBoundary(&m)
        if log.stitchedVertices > 0 {
            log.removedDegenerate += removeDegenerate(&m)
            log.removedDuplicates += removeDuplicates(&m)
        }
        progress?(0.25)

        // Non-manifold geometry: split vertices into fans, then remove small patches that keep
        // edges shared by more than two faces (fins, internal walls), and split again.
        for _ in 0..<8 {
            let removed = removeFins(&m)
            if removed > 0 {
                log.removedFinFaces += removed
                log.removedDegenerate += removeDegenerate(&m)
            }
            log.splitVertices += splitNonManifoldVertices(&m, nudge: options.nudgeSplitVertices)
            if removed == 0 { break }
        }
        // Separating the sheets that met at a non-manifold edge can leave a seam of no width
        // whose two sides lie on each other: no face can fill it, so it is zipped shut instead
        // (in one 3MF, a body touching another along a line left 40 open edges).
        let zipped = zipSeams(&m)
        if zipped > 0 {
            log.zippedSeams = zipped
            log.removedDegenerate += removeDegenerate(&m)
            log.removedDuplicates += removeDuplicates(&m)
            log.splitVertices += splitNonManifoldVertices(&m, nudge: options.nudgeSplitVertices)
        }
        progress?(0.45)

        log.removedFlatShells += removeFlatShells(&m)
        log.flippedFaces += fixOrientation(&m)
        progress?(0.55)

        // Filling can make faces that lie on others (a loose triangle's hole is the triangle
        // itself) or have no area (a hole along a straight line); removing those opens the
        // surface again, so fill, clean up and zip until nothing changes.
        for round in 0..<4 {
            let (filled, added, skipped) = HoleFiller.fill(&m, maxEdges: options.maxHoleEdges)
            log.filledHoles += filled
            log.addedFaces += added
            if round == 0 { log.skippedHoles = skipped }
            if filled == 0 { break }
            // a loose triangle or a flat sheet has nothing left once its pairs are removed:
            // then the filled version is the best there is
            let before = m
            let degenerate = removeDegenerate(&m), duplicates = removeDuplicates(&m)
            log.removedDegenerate += degenerate
            log.removedDuplicates += duplicates
            if m.triangles.isEmpty { m = before; break }
            log.zippedSeams += zipSeams(&m)
            log.splitVertices += splitNonManifoldVertices(&m, nudge: options.nudgeSplitVertices)
            // The new faces follow the boundary, but closed shells may now be decidable inside/out.
            log.removedFlatShells += removeFlatShells(&m)
            log.flippedFaces += fixOrientation(&m)
            if degenerate == 0 && duplicates == 0 { break }
        }
        progress?(0.8)

        // An STL is welded by position when it is read: copies of a vertex at the same spot that
        // the nudge did not reach would join again and leave the fans touching at a point.
        if options.nudgeSplitVertices {
            m.weldExact()
            log.splitVertices += splitNonManifoldVertices(&m, nudge: true)
        }
        // Orientation last, on the shells as they are written: which shell lies inside which
        // can change with every step above.
        log.removedFlatShells += removeFlatShells(&m)
        log.flippedFaces += fixOrientation(&m)
        m.compactVertices()
        log.paintLostFaces = max(0, paintedBefore - countPainted(m))
        progress?(1)
        return (m, log)
    }

    static func countPainted(_ m: Mesh) -> Int {
        m.attributes.reduce(0) { $0 + (($1?.hasPaint ?? false) ? 1 : 0) }
    }

    // MARK: - Steps

    @discardableResult
    static func removeDegenerate(_ m: inout Mesh) -> Int {
        var keep = [Bool](repeating: true, count: m.triangles.count)
        var removed = 0
        for f in m.triangles.indices where m.isDegenerate(f) { keep[f] = false; removed += 1 }
        if removed > 0 { m.filterTriangles(keep) }
        return removed
    }

    /// Zero-area triangles whose third vertex lies on the long edge ("caps"): split the neighbour
    /// across the long edge at that vertex and drop the cap. Keeps the surface closed.
    static func collapseSlivers(_ m: inout Mesh) -> Int {
        var total = 0
        for _ in 0..<4 {
            let n = m.triangles.count
            var caps: [Int] = []
            for f in 0..<n where !m.isIndexDegenerate(f) && m.isDegenerate(f) { caps.append(f) }
            if caps.isEmpty { break }
            let edges = EdgeTable(mesh: m)
            var touched = [Bool](repeating: false, count: n)
            var keep = [Bool](repeating: true, count: n)
            var newTris: [(Tri, TriAttr?)] = []
            var done = 0
            for f in caps where !touched[f] {
                let t = m.triangles[f]
                // longest edge k: from t[k] to t[k+1], opposite vertex t[k+2]
                var best = 0, bestLen = -1.0
                for k in 0..<3 {
                    let l = simd_length_squared(m.positions[Int(t[(k + 1) % 3])] - m.positions[Int(t[k])])
                    if l > bestLen { bestLen = l; best = k }
                }
                let a = t[best], b = t[(best + 1) % 3], c = t[(best + 2) % 3]
                let pa = m.positions[Int(a)], pb = m.positions[Int(b)], pc = m.positions[Int(c)]
                let s = simd_dot(pc - pa, pb - pa) / bestLen
                if !(s > 1e-9 && s < 1 - 1e-9) { continue }   // a needle, not a cap
                let e = Int(edges.edgeOfHalfedge[f * 3 + best])
                if e < 0 || edges.faceCount(e) != 2 { continue }
                let hs = edges.halfedgesOf(e)
                let ho = Int(hs[hs.startIndex] == Int32(f * 3 + best) ? hs[hs.startIndex + 1] : hs[hs.startIndex])
                let g = ho / 3
                if touched[g] || g == f { continue }
                let tg = m.triangles[g]
                let kx = ho % 3
                let x = tg[kx], y = tg[(kx + 1) % 3], d = tg[(kx + 2) % 3]
                if d == c { continue }
                touched[f] = true; touched[g] = true
                keep[f] = false; keep[g] = false
                let base = m.attr(g)?.baseOnly()
                newTris.append((Tri(x, c, d), base))
                newTris.append((Tri(c, y, d), base))
                done += 1
            }
            if done == 0 { break }
            m.filterTriangles(keep)
            for (t, a) in newTris { m.appendTriangle(t, attr: a) }
            total += done
        }
        return total
    }

    /// Duplicates with the same winding are reduced to one face; a pair with opposite
    /// winding (an internal double wall) is removed completely.
    static func removeDuplicates(_ m: inout Mesh) -> Int {
        var groups = [SIMD3<Int32>: [Int32]]()
        for f in m.triangles.indices {
            groups[Analyzer.sortedKey(m.triangles[f]), default: []].append(Int32(f))
        }
        var keep = [Bool](repeating: true, count: m.triangles.count)
        var removed = 0
        for (_, fs) in groups where fs.count > 1 {
            var pos: [Int32] = [], neg: [Int32] = []
            let ref = m.triangles[Int(fs[0])]
            for f in fs { (sameWinding(m.triangles[Int(f)], ref) ? (pos.append(f)) : (neg.append(f))) }
            let pairs = min(pos.count, neg.count)
            var kill: [Int32] = Array(pos.prefix(pairs)) + Array(neg.prefix(pairs))
            let restP = pos.dropFirst(pairs), restN = neg.dropFirst(pairs)
            kill += Array(restP.dropFirst()) + Array(restN.dropFirst())
            for f in kill { keep[Int(f)] = false; removed += 1 }
        }
        if removed > 0 { m.filterTriangles(keep) }
        return removed
    }

    @inline(__always) static func sameWinding(_ a: Tri, _ b: Tri) -> Bool {
        (a.x == b.x && a.y == b.y) || (a.x == b.y && a.y == b.z) || (a.x == b.z && a.y == b.x)
    }

    /// Merge boundary vertices that lie within a tiny distance of each other (cracks from rounding).
    static func stitchBoundary(_ m: inout Mesh) -> Int {
        let edges = EdgeTable(mesh: m)
        var isB = [Bool](repeating: false, count: m.positions.count)
        var any = false
        for e in 0..<edges.edgeCount where edges.faceCount(e) == 1 {
            isB[Int(edges.v0[e])] = true; isB[Int(edges.v1[e])] = true; any = true
        }
        if !any { return 0 }
        let diag = m.diagonal
        let eps = max(diag * 1e-6, 1e-7)
        // Never merge across more than a fraction of the shortest boundary edge.
        var minEdge = Double.infinity
        for e in 0..<edges.edgeCount where edges.faceCount(e) == 1 {
            let l = simd_length(m.positions[Int(edges.v0[e])] - m.positions[Int(edges.v1[e])])
            if l > 0 { minEdge = min(minEdge, l) }
        }
        let tol = min(eps, minEdge * 0.25)
        if tol <= 0 { return 0 }
        struct Cell: Hashable { var x: Int64, y: Int64, z: Int64 }
        func cell(_ p: V3) -> Cell { Cell(x: Int64((p.x / tol).rounded(.down)), y: Int64((p.y / tol).rounded(.down)), z: Int64((p.z / tol).rounded(.down))) }
        var grid = [Cell: [Int32]]()
        var remap = (0..<Int32(m.positions.count)).map { $0 }
        var merged = 0
        for v in 0..<m.positions.count where isB[v] {
            let p = m.positions[v]
            let c = cell(p)
            var target: Int32 = -1
            outer: for dx in -1...1 { for dy in -1...1 { for dz in -1...1 {
                if let list = grid[Cell(x: c.x + Int64(dx), y: c.y + Int64(dy), z: c.z + Int64(dz))] {
                    for w in list where simd_length(m.positions[Int(w)] - p) <= tol { target = w; break outer }
                }
            } } }
            if target >= 0 { remap[v] = target; merged += 1 } else { grid[c, default: []].append(Int32(v)) }
        }
        if merged == 0 { return 0 }
        for f in m.triangles.indices {
            let t = m.triangles[f]
            m.triangles[f] = Tri(remap[Int(t.x)], remap[Int(t.y)], remap[Int(t.z)])
        }
        return merged
    }

    /// Give every separate fan of faces around a vertex its own copy of the vertex.
    static func splitNonManifoldVertices(_ m: inout Mesh, nudge: Bool = false) -> Int {
        let edges = EdgeTable(mesh: m)
        let originalCount = m.positions.count
        var fans = Topo.cornerFans(mesh: m, edges: edges)
        var rootVertex = [Int32: Int32]()   // fan root -> vertex index used for it
        var used = [Bool](repeating: false, count: m.positions.count)
        var split = 0
        var splitVerts = Set<Int32>()
        for f in m.triangles.indices {
            var t = m.triangles[f]
            for k in 0..<3 {
                let v = t[k]
                let root = fans.find(Int32(f * 3 + k))
                if let nv = rootVertex[root] { t[k] = nv; continue }
                if !used[Int(v)] {
                    used[Int(v)] = true
                    rootVertex[root] = v
                } else {
                    let nv = Int32(m.positions.count)
                    m.positions.append(m.positions[Int(v)])
                    used.append(true)
                    rootVertex[root] = nv
                    t[k] = nv
                    split += 1
                    splitVerts.insert(v)
                }
            }
            m.triangles[f] = t
        }
        if nudge && m.positions.count > originalCount {
            let diag = m.diagonal
            let delta = diag < 1 ? diag * 1e-4 : 0.001
            var dir = [V3](repeating: .zero, count: m.positions.count - originalCount)
            for t in m.triangles {
                for k in 0..<3 where Int(t[k]) >= originalCount {
                    let p = m.positions[Int(t[k])]
                    dir[Int(t[k]) - originalCount] += (m.positions[Int(t[(k + 1) % 3])] + m.positions[Int(t[(k + 2) % 3])]) / 2 - p
                }
            }
            for (i, d) in dir.enumerated() where simd_length(d) > 0 {
                m.positions[originalCount + i] += simd_normalize(d) * delta
            }
            m.roundToFloat()
        }
        return splitVerts.count
    }

    /// Remove the smallest open patches (faces connected through 2-face edges) that hang on edges
    /// shared by more than two faces: fins and internal walls.
    static func removeFins(_ m: inout Mesh) -> Int {
        let edges = EdgeTable(mesh: m)
        var nmCount = [Int: Int]()
        for e in 0..<edges.edgeCount where edges.faceCount(e) > 2 { nmCount[e] = edges.faceCount(e) }
        if nmCount.isEmpty { return 0 }
        var uf = UnionFind(m.triangles.count)
        for e in 0..<edges.edgeCount where edges.faceCount(e) == 2 {
            let hs = edges.halfedgesOf(e)
            uf.union(hs[hs.startIndex] / 3, hs[hs.startIndex + 1] / 3)
        }
        let (patch, pc) = Topo.label(&uf, count: m.triangles.count, skip: nil)
        var area = [Double](repeating: 0, count: pc)
        var facesOf = [[Int32]](repeating: [], count: pc)
        for f in m.triangles.indices {
            area[Int(patch[f])] += simd_length(m.crossVector(f)) / 2
            facesOf[Int(patch[f])].append(Int32(f))
        }
        // nm edges of each patch (how many of the patch's faces sit on each nm edge)
        var patchEdges = [Int32: [Int: Int]]()
        for (e, _) in nmCount {
            for h in edges.halfedgesOf(e) { patchEdges[patch[Int(h / 3)], default: [:]][e, default: 0] += 1 }
        }
        let candidates = patchEdges.keys.sorted { area[Int($0)] < area[Int($1)] }
        var keep = [Bool](repeating: true, count: m.triangles.count)
        var removed = 0
        for p in candidates {
            guard let es = patchEdges[p] else { continue }
            // remove only if every nm edge of this patch keeps at least two faces afterwards,
            // and at least one of them still needs a removal
            // A patch that uses two faces on every such edge is a closed body touching another
            // one; it is separated by splitting vertices instead of being removed.
            var needed = false, allowed = true, open = false
            for (e, c) in es {
                let cur = nmCount[e]!
                if cur > 2 { needed = true }
                if cur - c < 2 { allowed = false }
                if c == 1 { open = true }
            }
            if !open { continue }
            if !needed || !allowed { continue }
            for (e, c) in es { nmCount[e]! -= c }
            for f in facesOf[Int(p)] { keep[Int(f)] = false; removed += 1 }
        }
        if removed > 0 { m.filterTriangles(keep) }
        return removed
    }

    /// Boundary loops that enclose no area (a seam whose two sides lie on each other) are zipped
    /// shut from a tip, a vertex where the two sides meet, along the seam. Where the next vertices
    /// of the two sides are at the same spot they become one vertex; where one is nearer, it lies
    /// on the other side's edge, and that edge's face is split there (a T-junction, as left by a
    /// strip of zero-area faces along a straight line). Two seams on top of each other stay two.
    /// Returns the number of seams closed.
    static func zipSeams(_ m: inout Mesh) -> Int {
        let (loops, _) = HoleFiller.boundaryLoops(m, maxEdges: 100_000)
        if loops.isEmpty { return 0 }
        var parent = [Int32: Int32]()
        func find(_ v: Int32) -> Int32 {
            var v = v
            while let p = parent[v], p != v { v = p }
            return v
        }
        // the face on each boundary half-edge, kept up to date as faces are split
        struct Key: Hashable { var a: Int32, b: Int32 }
        var owner = [Key: Int]()
        do {
            let edges = EdgeTable(mesh: m)
            for e in 0..<edges.edgeCount where edges.faceCount(e) == 1 {
                let h = Int(edges.halfedgesOf(e).first!)
                let t = m.triangles[h / 3]
                owner[Key(a: t[h % 3], b: t[(h + 1) % 3])] = h / 3
            }
        }
        /// Splits the face on boundary half-edge a→b at vertex v (which lies on it): a→v, v→b.
        func split(_ a: Int32, _ b: Int32, at v: Int32) -> Bool {
            guard let f = owner[Key(a: a, b: b)] else { return false }
            let t0 = m.triangles[f]; let t = [find(t0.x), find(t0.y), find(t0.z)]
            guard let k = (0..<3).first(where: { t[$0] == a && t[($0 + 1) % 3] == b }) else { return false }
            let o = t[(k + 2) % 3]
            m.triangles[f] = Tri(a, v, o)
            m.appendTriangle(Tri(v, b, o), attr: m.attr(f)?.baseOnly())
            owner[Key(a: a, b: b)] = nil
            owner[Key(a: a, b: v)] = f
            owner[Key(a: v, b: b)] = m.triangles.count - 1
            return true
        }
        var zipped = 0
        for (loop, _) in loops {
            let n = loop.count
            var perimeter = 0.0
            var area = V3.zero
            for i in 0..<n {
                let a = m.positions[Int(loop[i])], b = m.positions[Int(loop[(i + 1) % n])]
                perimeter += simd_length(b - a)
                area += simd_cross(a, b)
            }
            // a real hole has an area of about its perimeter squared over 4π; a seam has none
            guard perimeter > 0, simd_length(area) / 2 <= 1e-6 * perimeter * perimeter else { continue }
            var prev = (0..<n).map { ($0 + n - 1) % n }, next = (0..<n).map { ($0 + 1) % n }
            var alive = [Bool](repeating: true, count: n)
            var left = n
            var stack = Array(0..<n)
            var closed = false
            var guardSteps = 4 * n + 16
            while left > 2, let i = stack.popLast(), guardSteps > 0 {
                guardSteps -= 1
                guard alive[i] else { continue }
                let p = prev[i], q = next[i]
                let vi = find(loop[i]), vp = find(loop[p]), vq = find(loop[q])
                let pi = m.positions[Int(vi)], pp = m.positions[Int(vp)], pq = m.positions[Int(vq)]
                if vp == vq || pp == pq {
                    if vp != vq { parent[vq] = vp }
                    // edges p→i and i→q now close on each other: i and q leave the loop
                    alive[i] = false; alive[q] = false
                    left -= 2
                    let r = next[q]
                    next[p] = r; prev[r] = p
                    stack.append(p)
                    closed = true
                    continue
                }
                // a T-junction: the nearer of p and q lies on the other's edge from i
                let dp = simd_length(pp - pi), dq = simd_length(pq - pi)
                let (near, far) = dq < dp ? (pq, pp) : (pp, pq)
                let along = simd_dot(near - pi, far - pi) / simd_length_squared(far - pi)
                let off = simd_length(pi + (far - pi) * along - near)
                guard along > 1e-9, along < 1 - 1e-9, off <= 1e-7 * simd_length(far - pi) + 1e-12 else { continue }
                if dq < dp {
                    // p→i becomes p→q→i; q→i closes with i→q
                    guard split(vp, vi, at: vq) else { continue }
                    alive[i] = false
                    left -= 1
                    next[p] = q; prev[q] = p
                    stack.append(q)
                } else {
                    // i→q becomes i→p→q; p→i closes with i→p
                    guard split(vi, vq, at: vp) else { continue }
                    alive[i] = false
                    left -= 1
                    next[p] = q; prev[q] = p
                    stack.append(p)
                }
                closed = true
            }
            if closed { zipped += 1 }
        }
        if !parent.isEmpty {
            for f in m.triangles.indices {
                let t = m.triangles[f]
                m.triangles[f] = Tri(find(t.x), find(t.y), find(t.z))
            }
        }
        return zipped
    }

    /// Closed shells that enclose nothing (two flat faces folded onto two others, left where
    /// bodies touched): their volume is only rounding noise, so whether they are inside out
    /// changes each time they are flipped. They hold no material, so they are removed.
    static func removeFlatShells(_ m: inout Mesh) -> Int {
        let edges = EdgeTable(mesh: m)
        let t = Topo.orient(mesh: m, edges: edges, skip: nil)
        var volume = [Double](repeating: 0, count: t.patchCount)
        var area = [Double](repeating: 0, count: t.patchCount)
        // measured from a corner of the shell itself: a tiny shell far from the origin would
        // otherwise get a volume made of rounding errors
        var origin = [V3?](repeating: nil, count: t.patchCount)
        for f in m.triangles.indices where t.patch[f] >= 0 {
            let p = Int(t.patch[f])
            if origin[p] == nil { origin[p] = m.corners(f).0 }
            let o = origin[p]!
            let (a, b, c) = m.corners(f)
            let s = simd_dot(a - o, simd_cross(b - o, c - o)) / 6
            volume[p] += t.flip[f] ? -s : s
            area[p] += simd_length(simd_cross(b - a, c - a)) / 2
        }
        var flat = [Bool](repeating: false, count: t.patchCount)
        var removed = 0
        for p in 0..<t.patchCount where t.closed[p] && area[p] > 0 {
            // a sphere has volume ≈ 0.09·area^1.5; a millionth of that is no volume at all
            if abs(volume[p]) <= 1e-7 * pow(area[p], 1.5) { flat[p] = true; removed += 1 }
        }
        if removed == 0 { return 0 }
        var keep = [Bool](repeating: true, count: m.triangles.count)
        for f in m.triangles.indices where t.patch[f] >= 0 && flat[Int(t.patch[f])] { keep[f] = false }
        // a part that is only a flat sheet (filled from both sides) is left as it is
        if !keep.contains(true) { return 0 }
        m.filterTriangles(keep)
        return removed
    }

    static func fixOrientation(_ m: inout Mesh) -> Int {
        let edges = EdgeTable(mesh: m)
        let o = Orientation.decide(mesh: m, edges: edges, skip: nil)
        var n = 0
        for f in m.triangles.indices where o.flip[f] { m.flipTriangle(f); n += 1 }
        return n
    }
}
