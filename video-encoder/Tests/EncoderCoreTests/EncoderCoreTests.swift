import CoreGraphics
import EncoderCore
import Foundation
import XCTest

final class EncoderCoreTests: XCTestCase {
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

    func testKeepNeverEnlargesAndStaysEven() {
        let f = Frame.keep(long: 1920, short: 1080)
        XCTAssertEqual(renderSize(CGSize(width: 3840, height: 2160), f), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(renderSize(CGSize(width: 2160, height: 3840), f), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(renderSize(CGSize(width: 1280, height: 720), f), CGSize(width: 1280, height: 720))
        let odd = renderSize(CGSize(width: 1001, height: 563), f)
        XCTAssertEqual(Int(odd.width) % 2, 0)
        XCTAssertEqual(Int(odd.height) % 2, 0)
        // an ultra-wide one is limited by its width
        XCTAssertEqual(renderSize(CGSize(width: 4000, height: 1000), f), CGSize(width: 1920, height: 480))
    }

    func testFillCoversAndCentres() {
        let frame = Frame.fill(width: 1080, height: 1920)
        let t = placement(natural: CGSize(width: 1920, height: 1080), preferred: .identity, render: CGSize(width: 1080, height: 1920), frame: frame)
        let r = CGRect(x: 0, y: 0, width: 1920, height: 1080).applying(t)
        XCTAssertEqual(r.height, 1920, accuracy: 0.5)
        XCTAssertEqual(r.midX, 540, accuracy: 0.5)
        XCTAssertEqual(r.midY, 960, accuracy: 0.5)
        XCTAssertLessThanOrEqual(r.minX, 0)
    }

    /// A phone's portrait video is stored landscape with a quarter turn.
    func testTurnedVideoIsUpright() {
        let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let natural = CGSize(width: 1920, height: 1080)
        let shown = CGRect(origin: .zero, size: natural).applying(turn).size
        let render = renderSize(CGSize(width: abs(shown.width), height: abs(shown.height)), .keep(long: 1920, short: 1080))
        XCTAssertEqual(render, CGSize(width: 1080, height: 1920))
        let r = CGRect(origin: .zero, size: natural).applying(placement(natural: natural, preferred: turn, render: render, frame: .keep(long: 1920, short: 1080)))
        XCTAssertEqual(r.minX, 0, accuracy: 0.5)
        XCTAssertEqual(r.minY, 0, accuracy: 0.5)
        XCTAssertEqual(r.width, 1080, accuracy: 0.5)
        XCTAssertEqual(r.height, 1920, accuracy: 0.5)
    }

    func testBitRate() {
        let p = preset("social-9x16")!
        let render = CGSize(width: 1080, height: 1920)
        // about 10 Mbit/s at 30 fps when the source has more
        XCTAssertEqual(Double(videoBitRate(p, render: render, fps: 30, source: render, sourceRate: 50_000_000)), 9_953_280, accuracy: 1)
        // never far above a source that had less
        XCTAssertEqual(videoBitRate(p, render: render, fps: 30, source: render, sourceRate: 3_000_000), 3_600_000)
        // and never above the preset's ceiling
        XCTAssertEqual(videoBitRate(p, render: render, fps: 60, source: render, sourceRate: 0), 16_000_000)
    }

    func testFrameRate() {
        XCTAssertEqual(frameRate(source: 59.94, maxFPS: 60), 59.94)
        XCTAssertEqual(frameRate(source: 120, maxFPS: 60), 60)
        XCTAssertEqual(frameRate(source: 0, maxFPS: 60), 30)
    }

    func testFreeName() {
        let taken: Set<String> = ["/v/Holiday (TikTok).mp4", "/v/Holiday (TikTok) 2.mp4"]
        let u = freeName(for: URL(fileURLWithPath: "/v/Holiday.mov"), suffix: "TikTok", ext: "mp4", in: URL(fileURLWithPath: "/v")) { taken.contains($0.path) }
        XCTAssertEqual(u.lastPathComponent, "Holiday (TikTok) 3.mp4")
    }
}
