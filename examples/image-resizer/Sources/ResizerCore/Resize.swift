import Foundation

/// The formats the panel offers: the segmented control's ids.
public enum Format: String, CaseIterable, Sendable {
    case jpeg, png, heic

    public var ext: String { self == .jpeg ? "jpg" : rawValue }
    public var uti: String { self == .jpeg ? "public.jpeg" : self == .png ? "public.png" : "public.heic" }
    /// PNG keeps every pixel, so the quality slider means nothing for it.
    public var isLossy: Bool { self != .png }
}

/// The size a picture of `width` × `height` gets at `percent` of it: rounded, never below 1.
public func scaled(width: Int, height: Int, percent: Double) -> (width: Int, height: Int) {
    let f = min(max(percent, 1), 100) / 100
    return (max(1, Int((Double(width) * f).rounded())), max(1, Int((Double(height) * f).rounded())))
}

/// The file size of the whole picture, from pieces of it cut at the new size and encoded on their
/// own (`crops`, the bytes of each, every one `cropPixels` big): their bytes per pixel times the
/// new picture's pixels. Each piece carries a header of its own, which the whole picture has
/// once.
public func estimate(crops: [Int], cropPixels: Int, pixels: Int, header: Int = 600) -> Int {
    guard !crops.isEmpty, cropPixels > 0 else { return 0 }
    let body = crops.reduce(0) { $0 + max($1 - header, 0) }
    return header + Int((Double(body) / Double(crops.count * cropPixels) * Double(pixels)).rounded())
}

/// The file size at `pixels`, larger than the largest size pieces could be cut at (`high`): the
/// bytes at `low` and at `high` say how bytes grow with pixels (bytes = a × pixels^k; grain and
/// detail make k larger than 1, smooth areas smaller), and that growth is carried on. k is kept
/// between 0.5 and 1.5.
public func extrapolate(low: (bytes: Int, pixels: Int), high: (bytes: Int, pixels: Int), pixels: Int) -> Int {
    guard low.bytes > 0, high.bytes > 0, high.pixels > low.pixels else { return high.bytes }
    let k = min(max(log(Double(high.bytes) / Double(low.bytes)) / log(Double(high.pixels) / Double(low.pixels)), 0.5), 1.5)
    return Int((Double(high.bytes) * pow(Double(pixels) / Double(high.pixels), k)).rounded())
}

/// Where the pieces for the estimate are cut, as fractions of the picture: four, away from the
/// edges, so one plain corner or one busy middle does not decide it.
public let cropCentres: [(x: Double, y: Double)] = [(0.3, 0.3), (0.7, 0.3), (0.3, 0.7), (0.7, 0.7)]

/// "240 KB", "1.4 MB": as Finder says it.
public func readable(_ bytes: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
}

/// A name beside `input` that is not taken: "Holiday (50 %).jpg", then "… 2", "… 3". The
/// original is never written over.
public func freeName(for input: URL, percent: Int, format: Format, exists: (URL) -> Bool) -> URL {
    let dir = input.deletingLastPathComponent()
    let stem = input.deletingPathExtension().lastPathComponent
    var n = 1
    while true {
        let name = n == 1 ? "\(stem) (\(percent) %).\(format.ext)" : "\(stem) (\(percent) %) \(n).\(format.ext)"
        let u = dir.appendingPathComponent(name)
        if !exists(u) { return u }
        n += 1
    }
}
