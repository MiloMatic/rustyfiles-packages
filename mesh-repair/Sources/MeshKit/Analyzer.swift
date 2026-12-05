import Foundation
import simd

public enum IssueKind: String, CaseIterable, Identifiable, Sendable {
    case openEdges
    case nonManifoldEdges
    case nonManifoldVertices
    case flippedFaces
    case insideOutShells
    case degenerateFaces
    case duplicateFaces
    case selfIntersections
    case overlappingShells

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openEdges: return "Open edges (holes)"
        case .nonManifoldEdges: return "Non-manifold edges"
        case .nonManifoldVertices: return "Non-manifold vertices"
        case .flippedFaces: return "Flipped faces"
        case .insideOutShells: return "Inside-out shells"
        case .degenerateFaces: return "Degenerate faces"
        case .duplicateFaces: return "Duplicate faces"
        case .selfIntersections: return "Self-intersecting faces"
        case .overlappingShells: return "Overlapping shells"
        }
    }

    public var explanation: String {
        switch self {
        case .openEdges: return "Edges used by only one face. The surface has gaps, so it does not enclose a solid volume."
        case .nonManifoldEdges: return "Edges shared by more than two faces, e.g. internal walls, fins or bodies touching along an edge."
        case .nonManifoldVertices: return "Points where separate parts of the surface touch in a single vertex."
        case .flippedFaces: return "Faces pointing the wrong way compared with their neighbours."
        case .insideOutShells: return "Closed shells whose faces all point inwards."
        case .degenerateFaces: return "Faces with zero area (collapsed to a line or a point)."
        case .duplicateFaces: return "Faces that exist more than once on top of each other."
        case .selfIntersections: return "Faces of the same shell that cut through each other. Not fixed automatically; slicers usually handle these fine."
        case .overlappingShells: return "Pairs of separate shells that overlap. Usually intended (slicers merge them when slicing), so not changed."
        }
    }

    /// Issues the repair changes. The others are reported for information only.
    public var fixable: Bool {
        switch self {
        case .selfIntersections, .overlappingShells: return false
        default: return true
        }
    }

    /// Used to show the issue in the 3D view.
    public var unitName: String {
        switch self {
        case .openEdges, .nonManifoldEdges: return "edges"
        case .nonManifoldVertices: return "vertices"
        case .insideOutShells: return "shells"
        case .overlappingShells: return "pairs"
        default: return "faces"
        }
    }
}

public struct Highlights: Sendable {
    public var openEdges: [SIMD2<Int32>] = []
    public var nonManifoldEdges: [SIMD2<Int32>] = []
    public var nonManifoldVertices: [Int32] = []
    public var flippedFaces: [Int32] = []
    public var insideOutFaces: [Int32] = []
    public var degenerateFaces: [Int32] = []
    public var duplicateFaces: [Int32] = []
    public var intersectingFaces: [Int32] = []
    public var overlappingFaces: [Int32] = []
}

public struct MeshReport: Sendable {
    public var faces = 0
    public var vertices = 0
    public var shells = 0
    public var holes = 0
    public var volume = 0.0
    public var counts: [IssueKind: Int] = [:]
    public var intersectionsChecked = false
    public var highlights = Highlights()

    public func count(_ k: IssueKind) -> Int { counts[k] ?? 0 }
    public var fixableIssueCount: Int { IssueKind.allCases.filter { $0.fixable }.reduce(0) { $0 + count($1) } }
    public var totalIssueCount: Int { IssueKind.allCases.reduce(0) { $0 + count($1) } }
}

public struct AnalysisOptions: Sendable {
    public var checkIntersections = true
    public var maxHighlights = 300_000
    public init() {}
}

public enum Analyzer {
    public static func analyze(_ mesh: Mesh, options: AnalysisOptions = AnalysisOptions(),
                               progress: ((Double) -> Void)? = nil,
                               cancelled: (() -> Bool)? = nil) -> MeshReport {
        var r = MeshReport()
        let n = mesh.triangles.count
        r.faces = n
        r.vertices = mesh.positions.count
        let cap = options.maxHighlights

        // Degenerate faces
        // `skip`: faces without usable edges (repeated vertex). Zero-area faces with three distinct
        // vertices still connect their neighbours, so they stay in the edge analysis.
        var skip = [Bool](repeating: false, count: n)
        var zeroArea = [Bool](repeating: false, count: n)
        for f in 0..<n where mesh.isDegenerate(f) {
            zeroArea[f] = true
            if mesh.isIndexDegenerate(f) { skip[f] = true }
            if r.highlights.degenerateFaces.count < cap { r.highlights.degenerateFaces.append(Int32(f)) }
            r.counts[.degenerateFaces, default: 0] += 1
        }

        // Duplicate faces (same three vertices, any winding)
        var seen = [SIMD3<Int32>: Int32](minimumCapacity: n)
        for f in 0..<n where !skip[f] {
            let key = sortedKey(mesh.triangles[f])
            if seen[key] != nil {
                r.counts[.duplicateFaces, default: 0] += 1
                if r.highlights.duplicateFaces.count < cap { r.highlights.duplicateFaces.append(Int32(f)) }
            } else { seen[key] = Int32(f) }
        }
        seen = [:]
        progress?(0.1)

        let edges = EdgeTable(mesh: mesh, skip: skip)
        progress?(0.25)

        // Open and non-manifold edges
        var boundaryUF = UnionFind(mesh.positions.count)
        var boundaryVerts = Set<Int32>()
        for e in 0..<edges.edgeCount {
            let c = edges.faceCount(e)
            if c == 1 {
                r.counts[.openEdges, default: 0] += 1
                if r.highlights.openEdges.count < cap { r.highlights.openEdges.append(SIMD2(edges.v0[e], edges.v1[e])) }
                boundaryUF.union(edges.v0[e], edges.v1[e])
                boundaryVerts.insert(edges.v0[e])
            } else if c > 2 {
                r.counts[.nonManifoldEdges, default: 0] += 1
                if r.highlights.nonManifoldEdges.count < cap { r.highlights.nonManifoldEdges.append(SIMD2(edges.v0[e], edges.v1[e])) }
            }
        }
        r.holes = Set(boundaryVerts.map { boundaryUF.find($0) }).count

        // Non-manifold vertices: more than one fan of faces around the vertex
        var fans = Topo.cornerFans(mesh: mesh, edges: edges)
        var firstRoot = [Int32](repeating: -1, count: mesh.positions.count)
        var isNM = [Bool](repeating: false, count: mesh.positions.count)
        for f in 0..<n where !skip[f] {
            let t = mesh.triangles[f]
            for k in 0..<3 {
                let v = Int(t[k])
                let root = fans.find(Int32(f * 3 + k))
                if firstRoot[v] < 0 { firstRoot[v] = root } else if firstRoot[v] != root && !isNM[v] {
                    isNM[v] = true
                    r.counts[.nonManifoldVertices, default: 0] += 1
                    if r.highlights.nonManifoldVertices.count < cap { r.highlights.nonManifoldVertices.append(Int32(v)) }
                }
            }
        }
        progress?(0.4)

        // Orientation
        let o = Orientation.decide(mesh: mesh, edges: edges, skip: skip)
        r.counts[.flippedFaces] = o.flippedFaces.count
        r.counts[.insideOutShells] = o.insideOutPatches
        r.highlights.flippedFaces = Array(o.flippedFaces.prefix(cap))
        r.highlights.insideOutFaces = Array(o.insideOutFaces.prefix(cap))
        r.volume = o.volume

        let sh = Topo.shells(mesh: mesh, edges: edges, skip: skip)
        r.shells = sh.count
        progress?(0.5)

        if options.checkIntersections && !(cancelled?() ?? false) {
            let res = SelfIntersection.find(mesh: mesh, skip: zeroArea, shellOf: sh.ids, cap: cap,
                                            progress: { progress?(0.5 + 0.5 * $0) }, cancelled: cancelled)
            r.counts[.selfIntersections] = res.selfFaces.count
            r.counts[.overlappingShells] = res.overlappingShellPairs
            r.highlights.intersectingFaces = Array(res.selfFaces.prefix(cap))
            r.highlights.overlappingFaces = Array(res.overlapFaces.prefix(cap))
            r.intersectionsChecked = !res.cancelled
        }
        progress?(1)
        return r
    }

    @inline(__always) static func sortedKey(_ t: Tri) -> SIMD3<Int32> {
        var a = t.x, b = t.y, c = t.z
        if a > b { swap(&a, &b) }
        if b > c { swap(&b, &c) }
        if a > b { swap(&a, &b) }
        return SIMD3(a, b, c)
    }
}

/// Decides which faces must be flipped so that every shell is consistently oriented with
/// normals pointing out of the solid (and into cavities). Shared by analysis and repair.
struct Orientation {
    var flip: [Bool]
    var flippedFaces: [Int32] = []
    var insideOutFaces: [Int32] = []
    var insideOutPatches = 0
    var volume = 0.0

    static func decide(mesh: Mesh, edges: EdgeTable, skip: [Bool]?) -> Orientation {
        var o = Topo.orient(mesh: mesh, edges: edges, skip: skip)
        let n = mesh.triangles.count
        var facesOf = [[Int32]](repeating: [], count: o.patchCount)
        for f in 0..<n where o.patch[f] >= 0 { facesOf[Int(o.patch[f])].append(Int32(f)) }

        // Signed volume of each closed patch with the BFS orientation applied.
        // Measured from a corner of the shell: from the origin, a tiny shell far away gets a
        // volume made of rounding errors, and its sign changes each time it is flipped.
        func volume(_ p: Int) -> Double {
            var v = 0.0
            guard let first = facesOf[p].first else { return 0 }
            let c0 = mesh.corners(Int(first)).0
            for f in facesOf[p] {
                let (a, b, c) = mesh.corners(Int(f))
                let s = simd_dot(a - c0, simd_cross(b - c0, c - c0))
                v += o.flip[Int(f)] ? -s : s
            }
            return v / 6
        }

        let closedPatches = (0..<o.patchCount).filter { o.closed[$0] && facesOf[$0].count >= 4 }
        let checkNesting = closedPatches.count > 1 && closedPatches.count <= 64
        var total = 0.0
        for p in 0..<o.patchCount {
            let faces = facesOf[p]
            var invert = false
            if o.closed[p] && faces.count >= 4 {
                let v = volume(p)
                var depth = 0
                if checkNesting {
                    let (a, b, c) = mesh.corners(Int(faces[0]))
                    let pt = (a + b + c) / 3
                    for q in closedPatches where q != p && Topo.contains(mesh: mesh, faces: facesOf[q], point: pt) { depth += 1 }
                }
                let wantPositive = depth % 2 == 0
                if v != 0 && (v > 0) != wantPositive { invert = true }
                total += abs(v) * (wantPositive ? 1 : -1)
            } else {
                let flipped = faces.reduce(0) { $0 + (o.flip[Int($1)] ? 1 : 0) }
                if flipped * 2 > faces.count { invert = true }
            }
            if invert { for f in faces { o.flip[Int(f)].toggle() } }
        }

        var res = Orientation(flip: o.flip)
        res.volume = total
        for p in 0..<o.patchCount {
            let faces = facesOf[p]
            let flipped = faces.filter { o.flip[Int($0)] }
            if flipped.isEmpty { continue }
            if flipped.count == faces.count && o.closed[p] {
                res.insideOutPatches += 1
                res.insideOutFaces.append(contentsOf: flipped)
            } else {
                res.flippedFaces.append(contentsOf: flipped)
            }
        }
        return res
    }
}
