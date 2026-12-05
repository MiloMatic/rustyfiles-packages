import Foundation
import ResizerCore
import XCTest

final class ResizerCoreTests: XCTestCase {
    func testScaledRoundsAndNeverReachesZero() {
        XCTAssertTrue(scaled(width: 4000, height: 3000, percent: 50) == (2000, 1500))
        XCTAssertTrue(scaled(width: 3, height: 1, percent: 33) == (1, 1))
        // outside 1…100 is held to it
        XCTAssertTrue(scaled(width: 100, height: 50, percent: 250) == (100, 50))
        XCTAssertTrue(scaled(width: 100, height: 50, percent: 0) == (1, 1))
    }

    func testEstimateIsTheCropsBytesPerPixel() {
        // four 256 × 256 pieces of 20 000 bytes each, a header of 600 in every one
        let e = estimate(crops: [20_600, 20_600, 20_600, 20_600], cropPixels: 256 * 256, pixels: 1024 * 1024)
        XCTAssertEqual(e, 600 + 20_000 * 16)
        XCTAssertEqual(estimate(crops: [], cropPixels: 10, pixels: 10), 0)
    }

    func testExtrapolateCarriesTheGrowthOn() {
        // 4 times the pixels gave 4 times the bytes (k = 1): 4 times more gives 4 times more
        XCTAssertEqual(extrapolate(low: (1_000, 100), high: (4_000, 400), pixels: 1_600), 16_000)
        // 4 times the pixels gave 8 times the bytes (k = 1.5)
        XCTAssertEqual(extrapolate(low: (1_000, 100), high: (8_000, 400), pixels: 1_600), 64_000)
        // a growth beyond 1.5 is held to it
        XCTAssertEqual(extrapolate(low: (1_000, 100), high: (64_000, 400), pixels: 1_600), 512_000)
    }

    func testFreeNameNeverTakesAnExistingFile() {
        let input = URL(fileURLWithPath: "/x/Holiday.HEIC")
        var taken: Set<String> = ["/x/Holiday (50 %).jpg", "/x/Holiday (50 %) 2.jpg"]
        XCTAssertEqual(freeName(for: input, percent: 50, format: .jpeg) { taken.contains($0.path) }.path, "/x/Holiday (50 %) 3.jpg")
        taken = []
        XCTAssertEqual(freeName(for: input, percent: 25, format: .png) { taken.contains($0.path) }.lastPathComponent, "Holiday (25 %).png")
    }

    /// The panel's segmented control (in the program) offers exactly these.
    func testFormats() {
        XCTAssertEqual(Format.allCases.map(\.rawValue), ["jpeg", "png", "heic"])
        XCTAssertFalse(Format.png.isLossy)
    }
}
