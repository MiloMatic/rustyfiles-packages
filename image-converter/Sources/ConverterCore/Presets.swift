// What each choice in the "Convert image" section makes, and the size arithmetic behind it.
// package.json lists the same ids for the dropdown; a test checks that the two agree.
import CoreGraphics
import Foundation

public enum Format: String, Sendable { case jpeg, png, heic, avif }

public enum Frame: Sendable, Equatable {
    /// The picture's own shape, made smaller to fit within long × short (never larger);
    /// 0 × 0 keeps the size.
    case keep(long: Int, short: Int)
    /// Exactly width × height: the picture is scaled to cover it and the middle is kept
    /// (the sides or top and bottom are cut off), as the platforms do with a picture of another shape.
    case fill(width: Int, height: Int)
}

public struct Preset: Sendable {
    public let id: String
    /// Put in the new file's name: "Holiday (Instagram 4x5).jpg".
    public let suffix: String
    public let format: Format
    public let frame: Frame
    /// 0…1 for JPEG, HEIC and AVIF
    public let quality: Double
    /// The largest file the platform takes (bytes); the quality is lowered until it fits. 0: no limit.
    public let maxBytes: Int
    /// For a platform: sRGB, and the camera's details (place, device) left out, since the platforms
    /// show sRGB only and the place would be published with the picture. A format conversion keeps
    /// the picture's own colours and details.
    public let forSharing: Bool
}

private func share(_ id: String, _ suffix: String, _ frame: Frame, maxBytes: Int = 0) -> Preset {
    // the platforms compress again anyway; 85 % keeps that second pass from showing
    Preset(id: id, suffix: suffix, format: .jpeg, frame: frame, quality: 0.85, maxBytes: maxBytes, forSharing: true)
}

private func convert(_ id: String, _ suffix: String, _ format: Format, quality: Double) -> Preset {
    Preset(id: id, suffix: suffix, format: format, frame: .keep(long: 0, short: 0), quality: quality, maxBytes: 0, forSharing: false)
}

private let vertical = Frame.fill(width: 1080, height: 1920)
// Facebook shows a picture up to 2048 pixels on its long side and makes a larger one smaller itself
private let large = Frame.keep(long: 2048, short: 2048)

public let presets: [Preset] = [
    // social media in general
    share("social", "Social", large),
    share("social-9x16", "9x16", vertical),
    share("social-4x5", "4x5", .fill(width: 1080, height: 1350)),
    share("social-1x1", "1x1", .fill(width: 1080, height: 1080)),
    share("social-16x9", "16x9", .fill(width: 1920, height: 1080)),
    // the platforms (their recommended sizes, 2026)
    share("facebook-post", "Facebook", large),
    share("facebook-story", "Facebook Story", vertical),
    share("facebook-cover", "Facebook cover", .fill(width: 1640, height: 624)),
    share("instagram-3x4", "Instagram 3x4", .fill(width: 1080, height: 1440)),
    share("instagram-4x5", "Instagram 4x5", .fill(width: 1080, height: 1350)),
    share("instagram-1x1", "Instagram 1x1", .fill(width: 1080, height: 1080)),
    share("instagram-story", "Instagram Story", vertical),
    share("linkedin-post", "LinkedIn", .fill(width: 1200, height: 1200)),
    share("linkedin-banner", "LinkedIn banner", .fill(width: 1584, height: 396)),
    share("x-post", "X", .fill(width: 1600, height: 900), maxBytes: 5_000_000),
    share("x-header", "X header", .fill(width: 1500, height: 500)),
    share("youtube-thumbnail", "YouTube thumbnail", .fill(width: 1280, height: 720), maxBytes: 2_000_000),
    share("youtube-banner", "YouTube banner", .fill(width: 2560, height: 1440), maxBytes: 6_000_000),
    // web and mail
    share("link-preview", "Link preview", .fill(width: 1200, height: 630)),
    share("web", "Web", .keep(long: 2560, short: 2560)),
    Preset(id: "mail", suffix: "Small", format: .jpeg, frame: .keep(long: 1600, short: 1600), quality: 0.8,
           maxBytes: 1_000_000, forSharing: true),
    // formats, same size
    convert("jpeg", "JPEG", .jpeg, quality: 0.9),
    convert("png", "PNG", .png, quality: 1),
    convert("heic", "HEIC", .heic, quality: 0.8),
    convert("avif", "AVIF", .avif, quality: 0.75),
]

public func preset(_ id: String) -> Preset? { presets.first { $0.id == id } }

extension Preset {
    public var fileExtension: String {
        switch format {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .avif: return "avif"
        }
    }

    /// JPEG has no transparency: what is see-through is put on white, as a browser shows it.
    public var keepsTransparency: Bool { format != .jpeg }

    public var isLossy: Bool { format != .png }
}

/// The size of the new picture for one that shows `shown` (its size once turned upright).
public func renderSize(_ shown: CGSize, _ frame: Frame) -> CGSize {
    switch frame {
    case let .fill(w, h):
        return CGSize(width: w, height: h)
    case let .keep(long, short):
        let w = Double(shown.width), h = Double(shown.height)
        guard w > 0, h > 0 else { return .zero }
        guard long > 0, short > 0 else { return CGSize(width: w.rounded(), height: h.rounded()) }
        let (maxW, maxH) = w >= h ? (Double(long), Double(short)) : (Double(short), Double(long))
        let scale = min(1, maxW / w, maxH / h)
        return CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
    }
}

/// Where the upright picture is drawn in `render`: scaled to fit (keep) or cover (fill) and centred.
public func drawRect(_ shown: CGSize, render: CGSize, frame: Frame) -> CGRect {
    let sx = render.width / shown.width, sy = render.height / shown.height
    let scale: CGFloat
    switch frame {
    case .fill: scale = max(sx, sy)
    case .keep: scale = min(sx, sy)
    }
    let w = shown.width * scale, h = shown.height * scale
    return CGRect(x: (render.width - w) / 2, y: (render.height - h) / 2, width: w, height: h)
}

/// The qualities to try, highest first, until the file is no larger than the preset allows.
/// Below 0.4 a picture shows its blocks, so that is the last one tried.
public func qualities(_ p: Preset) -> [Double] {
    guard p.isLossy else { return [1] }
    guard p.maxBytes > 0 else { return [p.quality] }
    var q = [p.quality]
    while let last = q.last, last - 0.1 >= 0.4 - 1e-9 { q.append(((last - 0.1) * 100).rounded() / 100) }
    return q
}

/// A name in `dir` that is not taken: "Holiday (Instagram 4x5).jpg", then "… 2", "… 3".
public func freeName(for input: URL, suffix: String, ext: String, in dir: URL, exists: (URL) -> Bool) -> URL {
    let stem = input.deletingPathExtension().lastPathComponent
    var n = 1
    while true {
        let name = n == 1 ? "\(stem) (\(suffix)).\(ext)" : "\(stem) (\(suffix)) \(n).\(ext)"
        let u = dir.appendingPathComponent(name)
        if !exists(u) { return u }
        n += 1
    }
}
