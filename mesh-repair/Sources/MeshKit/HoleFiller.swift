import Foundation
import simd

/// Closes boundary loops (holes) with new triangles that follow the winding of the surrounding faces.
enum HoleFiller {
    /// Returns (holes filled, faces added, holes skipped).
    static func fill(_ m: inout Mesh, maxEdges: Int) -> (Int, Int, Int) {
        let (loops, skipped) = boundaryLoops(m, maxEdges: maxEdges)
        var filled = 0, added = 0
        for (loop, face) in loops {
            // Fill polygon runs opposite to the boundary half-edges.
            let q = [loop[0]] + loop.dropFirst().reversed()
            let base = m.attr(face)?.baseOnly()
            let tris = q.count <= 80 ? minimumArea(q, m.positions) : earClip(q, m.positions)
            for t in tris { m.appendTriangle(t, attr: base) }
            added += tris.count
            filled += 1
        }
        return (filled, added, skipped)
    }

    /// The closed boundary loops (vertices in the order of the boundary half-edges, and a face on
    /// the loop), and how many open runs could not be followed round or were too long.
    static func boundaryLoops(_ m: Mesh, maxEdges: Int) -> (loops: [(verts: [Int32], face: Int)], skipped: Int) {
        let edges = EdgeTable(mesh: m)
        var outgoing = [Int32: [Int32]]()   // start vertex -> boundary half-edges
        for e in 0..<edges.edgeCount where edges.faceCount(e) == 1 {
            let h = edges.halfedgesOf(e).first!
            outgoing[EdgeTable.from(m, h), default: []].append(h)
        }
        if outgoing.isEmpty { return ([], 0) }
        var used = Set<Int32>()
        var loops: [(verts: [Int32], face: Int)] = []
        var skipped = 0
        for (_, hs) in outgoing.sorted(by: { $0.key < $1.key }) {
            for h0 in hs where !used.contains(h0) {
                var verts: [Int32] = []
                var h = h0
                var ok = false
                while true {
                    used.insert(h)
                    let f = Int(h / 3), k = Int(h % 3)
                    let a = m.triangles[f][k], b = m.triangles[f][(k + 1) % 3]
                    verts.append(a)
                    if b == verts[0] { ok = true; break }
                    guard let next = outgoing[b]?.first(where: { !used.contains($0) }) else { break }
                    h = next
                    if verts.count > maxEdges { break }
                }
                if !ok || verts.count < 3 { if verts.count >= 3 || !ok { skipped += 1 }; continue }
                if verts.count > maxEdges { skipped += 1; continue }
                loops.append((verts, Int(h0 / 3)))
            }
        }
        return (loops, skipped)
    }

    /// Optimal triangulation minimizing total area (Liepa / Barequet), O(n^3).
    static func minimumArea(_ q: [Int32], _ p: [V3]) -> [Tri] {
        let n = q.count
        if n == 3 { return [Tri(q[0], q[1], q[2])] }
        var cost = [Double](repeating: 0, count: n * n)
        var pick = [Int32](repeating: -1, count: n * n)
        func area(_ i: Int, _ j: Int, _ k: Int) -> Double {
            simd_length(simd_cross(p[Int(q[j])] - p[Int(q[i])], p[Int(q[k])] - p[Int(q[i])])) / 2
        }
        if n > 3 {
            for len in 2..<n {
                for i in 0..<(n - len) {
                    let j = i + len
                    var best = Double.infinity, bm = -1
                    for mid in (i + 1)..<j {
                        let c = cost[i * n + mid] + cost[mid * n + j] + area(i, mid, j)
                        if c < best { best = c; bm = mid }
                    }
                    cost[i * n + j] = best
                    pick[i * n + j] = Int32(bm)
                }
            }
        }
        var out: [Tri] = []
        var stack: [(Int, Int)] = [(0, n - 1)]
        while let (i, j) = stack.popLast() {
            if j - i < 2 { continue }
            let mid = Int(pick[i * n + j])
            out.append(Tri(q[i], q[mid], q[j]))
            stack.append((i, mid))
            stack.append((mid, j))
        }
        return out
    }

    /// Repeatedly cut off the sharpest corner. O(n log n) with a lazy heap.
    static func earClip(_ q: [Int32], _ p: [V3]) -> [Tri] {
        let n = q.count
        var normal = V3(repeating: 0)
        for i in 0..<n {
            let a = p[Int(q[i])], b = p[Int(q[(i + 1) % n])]
            normal += V3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
        }
        if simd_length(normal) == 0 { normal = V3(0, 0, 1) }
        normal = simd_normalize(normal)
        var prev = (0..<n).map { ($0 + n - 1) % n }
        var next = (0..<n).map { ($0 + 1) % n }
        var version = [Int](repeating: 0, count: n)
        var alive = [Bool](repeating: true, count: n)
        func angle(_ i: Int) -> Double {
            let c = p[Int(q[i])]
            let u = p[Int(q[prev[i]])] - c, w = p[Int(q[next[i]])] - c
            var a = atan2(simd_dot(normal, simd_cross(w, u)), simd_dot(w, u))
            if a < 0 { a += 2 * .pi }
            return a
        }
        var heap = Heap()
        for i in 0..<n { heap.push((angle(i), i, 0)) }
        var out: [Tri] = []
        var remaining = n
        while remaining > 3, let (_, i, ver) = heap.pop() {
            if !alive[i] || ver != version[i] { continue }
            let a = prev[i], b = next[i]
            out.append(Tri(q[a], q[i], q[b]))
            alive[i] = false
            next[a] = b; prev[b] = a
            remaining -= 1
            version[a] += 1; version[b] += 1
            heap.push((angle(a), a, version[a]))
            heap.push((angle(b), b, version[b]))
        }
        if remaining == 3, let i = (0..<n).first(where: { alive[$0] }) {
            out.append(Tri(q[prev[i]], q[i], q[next[i]]))
        }
        return out
    }

    struct Heap {
        var items: [(Double, Int, Int)] = []
        mutating func push(_ x: (Double, Int, Int)) {
            items.append(x)
            var i = items.count - 1
            while i > 0 {
                let par = (i - 1) / 2
                if items[par].0 <= items[i].0 { break }
                items.swapAt(par, i); i = par
            }
        }
        mutating func pop() -> (Double, Int, Int)? {
            guard !items.isEmpty else { return nil }
            let top = items[0]
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var s = i
                    if l < items.count && items[l].0 < items[s].0 { s = l }
                    if r < items.count && items[r].0 < items[s].0 { s = r }
                    if s == i { break }
                    items.swapAt(s, i); i = s
                }
            }
            return top
        }
    }
}
