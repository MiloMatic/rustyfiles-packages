// What each choice in the "Encode video" section makes, and the frame arithmetic behind it.
// package.json lists the same ids for the dropdown; a test checks that the two agree.
import CoreGraphics
import Foundation

public enum Codec: String, Sendable { case h264, hevc, prores }

public enum Output: Sendable, Equatable {
    /// a video file (.mp4 for H.264/HEVC, .mov for ProRes)
    case video(Codec)
    /// the sound only, AAC in .m4a
    case audio
    /// an animated GIF
    case gif(width: Int, fps: Int, maxSeconds: Double)
}

public enum Frame: Sendable, Equatable {
    /// The video's own shape, made smaller to fit within long × short (never larger).
    case keep(long: Int, short: Int)
    /// Exactly width × height: the video is scaled to cover it and the middle is kept
    /// (the sides or top and bottom are cut off), as the apps do with a video of another shape.
    case fill(width: Int, height: Int)
}

public struct Preset: Sendable {
    public let id: String
    /// Put in the new file's name: "Holiday (Instagram Reel).mp4".
    public let suffix: String
    public let output: Output
    public let frame: Frame
    /// frames per second at most; a video with fewer keeps its own
    public let maxFPS: Double
    /// video bits per pixel per frame: the bit rate grows with the size and the frame rate
    public let bitsPerPixel: Double
    /// the largest video bit rate (bits/s), whatever the size
    public let maxBitRate: Int
    public let audioBitRate: Int
}

private func social(_ id: String, _ suffix: String, _ frame: Frame, bpp: Double = 0.16, max: Int = 16_000_000) -> Preset {
    // what the platforms ask for (2026): H.264 High, AAC 48 kHz, at most 60 fps, about 10 Mbit/s
    // for 1080p at 30 fps; they encode again anyway, so more only makes the upload slower
    Preset(id: id, suffix: suffix, output: .video(.h264), frame: frame, maxFPS: 60, bitsPerPixel: bpp,
           maxBitRate: max, audioBitRate: 128_000)
}

private let vertical = Frame.fill(width: 1080, height: 1920)
private let fullHD = Frame.keep(long: 1920, short: 1080)

public let presets: [Preset] = [
    // social media in general
    social("social", "Social", fullHD),
    social("social-9x16", "9x16", vertical),
    social("social-4x5", "4x5", .fill(width: 1080, height: 1350)),
    social("social-1x1", "1x1", .fill(width: 1080, height: 1080)),
    social("social-16x9", "16x9", .fill(width: 1920, height: 1080)),
    // the platforms
    social("facebook-feed", "Facebook", fullHD),
    social("facebook-reel", "Facebook Reel", vertical),
    social("instagram-reel", "Instagram Reel", vertical),
    social("instagram-feed", "Instagram 4x5", .fill(width: 1080, height: 1350)),
    social("instagram-square", "Instagram 1x1", .fill(width: 1080, height: 1080)),
    social("tiktok", "TikTok", vertical),
    social("youtube-shorts", "YouTube Shorts", vertical),
    Preset(id: "youtube-1080", suffix: "YouTube 1080p", output: .video(.h264), frame: fullHD, maxFPS: 60,
           bitsPerPixel: 0.25, maxBitRate: 24_000_000, audioBitRate: 192_000),
    Preset(id: "youtube-4k", suffix: "YouTube 4K", output: .video(.h264), frame: .keep(long: 3840, short: 2160), maxFPS: 60,
           bitsPerPixel: 0.18, maxBitRate: 68_000_000, audioBitRate: 192_000),
    social("linkedin", "LinkedIn", fullHD),
    social("x", "X", .keep(long: 1920, short: 1200)),
    // formats
    Preset(id: "mp4-h264", suffix: "H.264", output: .video(.h264), frame: .keep(long: 3840, short: 2160), maxFPS: 120,
           bitsPerPixel: 0.12, maxBitRate: 60_000_000, audioBitRate: 192_000),
    Preset(id: "mp4-hevc", suffix: "HEVC", output: .video(.hevc), frame: .keep(long: 7680, short: 4320), maxFPS: 120,
           bitsPerPixel: 0.07, maxBitRate: 60_000_000, audioBitRate: 192_000),
    Preset(id: "mp4-720p", suffix: "720p", output: .video(.h264), frame: .keep(long: 1280, short: 720), maxFPS: 30,
           bitsPerPixel: 0.1, maxBitRate: 4_000_000, audioBitRate: 128_000),
    Preset(id: "mov-prores", suffix: "ProRes", output: .video(.prores), frame: .keep(long: 7680, short: 4320), maxFPS: 120,
           bitsPerPixel: 0, maxBitRate: 0, audioBitRate: 0),
    Preset(id: "m4a", suffix: "Audio", output: .audio, frame: .keep(long: 0, short: 0), maxFPS: 0,
           bitsPerPixel: 0, maxBitRate: 0, audioBitRate: 192_000),
    Preset(id: "gif", suffix: "GIF", output: .gif(width: 480, fps: 10, maxSeconds: 15), frame: .keep(long: 480, short: 480), maxFPS: 10,
           bitsPerPixel: 0, maxBitRate: 0, audioBitRate: 0),
]

public func preset(_ id: String) -> Preset? { presets.first { $0.id == id } }

extension Preset {
    public var fileExtension: String {
        switch output {
        case .video(.prores): return "mov"
        case .video: return "mp4"
        case .audio: return "m4a"
        case .gif: return "gif"
        }
    }
}

private func even(_ x: Double) -> Int { max(2, Int((x / 2).rounded()) * 2) }

/// The size of the new video for a source that shows `shown` (its size once turned upright).
/// Always even, as the encoders want.
public func renderSize(_ shown: CGSize, _ frame: Frame) -> CGSize {
    switch frame {
    case let .fill(w, h):
        return CGSize(width: w, height: h)
    case let .keep(long, short):
        let w = Double(shown.width), h = Double(shown.height)
        guard w > 0, h > 0 else { return .zero }
        let (maxW, maxH) = w >= h ? (Double(long), Double(short)) : (Double(short), Double(long))
        let scale = min(1, maxW / w, maxH / h)
        return CGSize(width: even(w * scale), height: even(h * scale))
    }
}

/// How the source's pictures are put into `render`: `preferred` (the track's own transform,
/// which turns a phone's video upright) first, then scaled to fit (keep) or cover (fill) and
/// centred.
public func placement(natural: CGSize, preferred: CGAffineTransform, render: CGSize, frame: Frame) -> CGAffineTransform {
    let upright = CGRect(origin: .zero, size: natural).applying(preferred)
    // the turned picture may lie left of or above the origin: move it back to (0, 0)
    var t = preferred.concatenating(CGAffineTransform(translationX: -upright.minX, y: -upright.minY))
    let sx = render.width / upright.width, sy = render.height / upright.height
    let scale: CGFloat
    switch frame {
    case .fill: scale = max(sx, sy)
    case .keep: scale = min(sx, sy)
    }
    t = t.concatenating(CGAffineTransform(scaleX: scale, y: scale))
    let dx = (render.width - upright.width * scale) / 2, dy = (render.height - upright.height * scale) / 2
    return t.concatenating(CGAffineTransform(translationX: dx, y: dy))
}

/// The video bit rate for `render` at `fps`: the preset's rule, but never much more than the
/// source had for the same number of pixels (more bits than the source cannot add detail,
/// only size). `sourceRate` 0: unknown.
public func videoBitRate(_ p: Preset, render: CGSize, fps: Double, source: CGSize, sourceRate: Double) -> Int {
    var rate = Double(render.width * render.height) * fps * p.bitsPerPixel
    if sourceRate > 0, source.width > 0, source.height > 0 {
        let pixels = Double(render.width * render.height) / Double(source.width * source.height)
        rate = min(rate, sourceRate * 1.2 * max(1, pixels))
    }
    return max(1_000_000, min(Int(rate), p.maxBitRate))
}

/// The frame rate of the new video: the source's, no more than the preset allows; 30 when
/// the source does not say.
public func frameRate(source: Double, maxFPS: Double) -> Double {
    let s = source.isFinite && source > 1 ? source : 30
    return min(s, maxFPS)
}

/// A name in `dir` that is not taken: "Holiday (Instagram Reel).mp4", then "… 2", "… 3".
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
