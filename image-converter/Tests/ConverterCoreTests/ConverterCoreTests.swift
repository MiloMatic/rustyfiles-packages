import CoreGraphics
import ConverterCore
import Foundation
import XCTest

final class ConverterCoreTests: XCTestCase {
    /// The dropdown's ids (package.json) and the program's presets are the same set.
    func testManifestMatchesPresets() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("package.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let sections = (json["contributes"] as! [String: Any])["detailSections"] as! [[String: Any]]
        let groups = sections[0]["choices"] as! [[String: Any]]
        let ids = groups.flatMap { ($0["options"] as! [[String: Any]]).map { $0["id"] as! String } }
        XCTAssertEqual(ids.count, Set(ids).count, "an id is listed twice")
        XCTAssertEqual(Set(ids), Set(presets.map(\.id)))
    }

    func testKeepNeverEnlarges() {
        let f = Frame.keep(long: 2048, short: 2048)
        XCTAssertEqual(renderSize(CGSize(width: 8064, height: 6048), f), CGSize(width: 2048, height: 1536))
        XCTAssertEqual(renderSize(CGSize(width: 3024, height: 4032), f), CGSize(width: 1536, height: 2048))
        XCTAssertEqual(renderSize(CGSize(width: 800, height: 600), f), CGSize(width: 800, height: 600))
        // 0 × 0: the same size
        XCTAssertEqual(renderSize(CGSize(width: 8064, height: 6048), .keep(long: 0, short: 0)), CGSize(width: 8064, height: 6048))
    }

    func testFillCoversAndCentres() {
        let r = drawRect(CGSize(width: 4032, height: 3024), render: CGSize(width: 1080, height: 1350), frame: .fill(width: 1080, height: 1350))
        XCTAssertEqual(r.height, 1350, accuracy: 0.5)
        XCTAssertEqual(r.midX, 540, accuracy: 0.5)
        XCTAssertEqual(r.midY, 675, accuracy: 0.5)
        XCTAssertLessThan(r.minX, 0)
        // keep fills the render exactly
        let k = drawRect(CGSize(width: 4032, height: 3024), render: CGSize(width: 2048, height: 1536), frame: .keep(long: 2048, short: 2048))
        XCTAssertEqual(k.width, 2048, accuracy: 0.5)
        XCTAssertEqual(k.minX, 0, accuracy: 0.5)
    }

    func testQualitiesStepDownOnlyWithALimit() {
        XCTAssertEqual(qualities(preset("social")!), [0.85])
        XCTAssertEqual(qualities(preset("png")!), [1])
        XCTAssertEqual(qualities(preset("mail")!), [0.8, 0.7, 0.6, 0.5, 0.4])
        XCTAssertEqual(qualities(preset("youtube-thumbnail")!).last, 0.45)
    }

    func testFreeName() {
        let dir = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/IMG_1 (Instagram 4x5).jpg"]
        let u = freeName(for: dir.appendingPathComponent("IMG_1.HEIC"), suffix: "Instagram 4x5", ext: "jpg", in: dir) { taken.contains($0.path) }
        XCTAssertEqual(u.lastPathComponent, "IMG_1 (Instagram 4x5) 2.jpg")
    }
}
