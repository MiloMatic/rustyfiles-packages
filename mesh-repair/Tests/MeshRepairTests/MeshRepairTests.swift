import Foundation
@testable import MeshKit
import XCTest

/// The engine on small broken meshes, saved and read back as STL, as the program does.
final class MeshRepairTests: XCTestCase {
    /// A 10 mm cube, faces pointing out (or in).
    func cube(inward: Bool = false) -> Mesh {
        var m = Mesh()
        for i in 0..<8 { m.positions.append(V3(i & 1 == 0 ? 0 : 10, i & 2 == 0 ? 0 : 10, i & 4 == 0 ? 0 : 10)) }
        for (a, b, c, d) in [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)] {
            let q = [a, b, c, d].map { Int32($0) }
            if inward { m.triangles += [Tri(q[0], q[2], q[1]), Tri(q[0], q[3], q[2])] } else { m.triangles += [Tri(q[0], q[1], q[2]), Tri(q[0], q[2], q[3])] }
        }
        return m
    }

    func roundTrip(_ m: Mesh, _ name: String) throws -> (before: MeshReport, after: MeshReport) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent(name)
        try STL.write(m, ascii: false, name: "test").write(to: url)
        let doc = try MeshDocument(url: url)
        let before = Analyzer.analyze(doc.parts[0].mesh)
        let (fixed, _) = Repairer.repair(doc.parts[0].mesh, options: doc.repairOptions)
        let dest = doc.suggestedRepairURL()
        XCTAssertEqual(dest.lastPathComponent, "\(url.deletingPathExtension().lastPathComponent) (repaired).stl")
        try doc.save(replacing: [doc.parts[0].id: fixed], to: dest)
        let after = Analyzer.analyze(try MeshDocument(url: dest).parts[0].mesh)
        return (before, after)
    }

    func testGoodCubeHasNoIssues() throws {
        let r = Analyzer.analyze(cube())
        XCTAssertEqual(r.totalIssueCount, 0)
        XCTAssertEqual(r.volume, 1000, accuracy: 0.01)
    }

    func testHoleIsFilled() throws {
        var m = cube()
        m.triangles.remove(at: 3)
        let (before, after) = try roundTrip(m, "hole.stl")
        XCTAssertGreaterThan(before.count(.openEdges), 0)
        XCTAssertEqual(after.fixableIssueCount, 0)
        XCTAssertEqual(after.volume, 1000, accuracy: 0.01)
    }

    func testInsideOutIsTurned() throws {
        let (before, after) = try roundTrip(cube(inward: true), "inside out.stl")
        XCTAssertEqual(before.count(.insideOutShells), 1)
        XCTAssertEqual(after.fixableIssueCount, 0)
        XCTAssertGreaterThan(after.volume, 0)
    }

    func testFlippedAndDuplicateFaces() throws {
        var m = cube()
        let t = m.triangles[1]
        m.triangles[1] = Tri(t.x, t.z, t.y)
        m.triangles.append(m.triangles[4])
        let (before, after) = try roundTrip(m, "flipped.stl")
        XCTAssertGreaterThan(before.count(.flippedFaces), 0)
        XCTAssertEqual(before.count(.duplicateFaces), 1)
        XCTAssertEqual(after.fixableIssueCount, 0)
    }

    /// A seam where one side has a vertex in the middle of the other side's edge (a T-junction,
    /// left when a row of zero-area faces is removed): the hole has no area, so no face can
    /// fill it, and the edge is split at the vertex instead.
    func testTJunctionSeamIsClosed() throws {
        var m = cube()
        m.positions.append(V3(5, 0, 10))   // 8: the middle of edge 4–5, used by the top only
        let top = m.triangles.firstIndex(of: Tri(4, 5, 7))!
        m.triangles[top] = Tri(4, 8, 7)
        m.triangles.append(Tri(8, 5, 7))
        let (before, after) = try roundTrip(m, "t-junction.stl")
        XCTAssertEqual(before.count(.openEdges), 3)
        XCTAssertEqual(after.fixableIssueCount, 0)
        XCTAssertEqual(after.volume, 1000, accuracy: 0.01)
    }

    /// A closed shell with no volume (a square, its back made with the other diagonal) inside a
    /// cube: its inside-out-ness is only rounding noise, so it is removed.
    func testFlatShellIsRemoved() {
        var m = cube()
        for (x, y) in [(2.0, 2.0), (8, 2), (8, 8), (2, 8)] { m.positions.append(V3(x, y, 5)) }
        m.triangles += [Tri(8, 9, 10), Tri(8, 10, 11), Tri(9, 8, 11), Tri(9, 11, 10)]
        XCTAssertEqual(Repairer.removeFlatShells(&m), 1)
        XCTAssertEqual(m.triangles.count, 12)
        XCTAssertEqual(Analyzer.analyze(m).totalIssueCount, 0)
    }

    /// A part that is only a flat sheet is left alone rather than removed.
    func testFlatSheetIsKept() {
        var m = Mesh()
        for (x, y) in [(0.0, 0.0), (1, 0), (1, 1), (0, 1)] { m.positions.append(V3(x, y, 0)) }
        m.triangles = [Tri(0, 1, 2), Tri(0, 2, 3), Tri(1, 0, 3), Tri(1, 3, 2)]
        XCTAssertEqual(Repairer.removeFlatShells(&m), 0)
        XCTAssertEqual(m.triangles.count, 4)
    }

    /// For STL the repair works on the coordinates the file can hold, so what it checked is
    /// what is written.
    func testSTLRepairUsesFloatCoordinates() {
        var m = cube()
        m.positions[0] = V3(0.1, 0.1, 0.1)
        m.triangles.remove(at: 3)
        var o = RepairOptions()
        o.nudgeSplitVertices = true
        o.floatPositions = true
        let (fixed, _) = Repairer.repair(m, options: o)
        for p in fixed.positions { XCTAssertEqual(p, V3(SIMD3<Float>(p))) }
    }
}
