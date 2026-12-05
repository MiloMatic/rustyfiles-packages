// The "Image converter" package's program: image-converter convert <preset id> <file>…
// Makes a new picture beside each one (the original is never changed), with ImageIO, the Mac's
// own image reader and writer. Speaks rustyfiles' package protocol (marketplace/README.md):
// {"type":"progress"} and {"type":"created"} lines on stdout, the reason on stderr and a code
// other than 0 when something failed.
import AppKit
import CoreGraphics
import ConverterCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

func say(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

/// The file being written, removed if the run is stopped (rustyfiles' card ends it with SIGTERM).
nonisolated(unsafe) var writing: URL?
nonisolated(unsafe) var stopSource: DispatchSourceSignal?

func handleStop() {
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    source.setEventHandler {
        if let w = writing { try? FileManager.default.removeItem(at: w) }
        exit(143)
    }
    source.resume()
    stopSource = source
}

func type(_ f: Format) -> UTType {
    switch f {
    case .jpeg: return .jpeg
    case .png: return .png
    case .heic: return .heic
    case .avif: return UTType("public.avif") ?? .heic
    }
}

/// A picture to draw: its size once upright, a way to get it upright at a size, and its details.
struct Source {
    let shown: CGSize
    let image: (_ maxPixels: Int) -> CGImage?
    let props: [CFString: Any]
}

func open(_ input: URL) throws -> Source {
    if let src = CGImageSourceCreateWithURL(input as CFURL, nil), CGImageSourceGetCount(src) > 0,
       let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
       let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 {
        // 5…8: stored on its side (a phone held upright), shown turned a quarter
        let orientation = props[kCGImagePropertyOrientation] as? Int ?? 1
        let shown = orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        // decoded upright and no larger than it is drawn: a 48-megapixel photo for a 1080 post is
        // read at about 1080, which is quicker and takes a fraction of the memory
        return Source(shown: shown, image: { n in
            CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: min(n, Int(max(shown.width, shown.height))),
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }, props: props)
    }
    // ImageIO does not read SVG, which rustyfiles shows and macOS draws (NSImage): drawn at the
    // size it is needed, it stays sharp, since it is made of lines rather than pixels
    if let ns = NSImage(contentsOf: input), ns.size.width > 0, ns.size.height > 0 {
        let shown = ns.size
        return Source(shown: shown, image: { n in
            let scale = CGFloat(n) / max(shown.width, shown.height)
            var rect = CGRect(x: 0, y: 0, width: (shown.width * scale).rounded(), height: (shown.height * scale).rounded())
            return ns.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        }, props: [:])
    }
    throw Failure("macOS cannot read this picture.")
}

/// The new picture for `input` as the file's bytes.
func convert(_ input: URL, _ p: Preset) throws -> Data {
    let source = try open(input)
    let props = source.props
    let shown = source.shown
    let render = renderSize(shown, p.frame)
    let rect = drawRect(shown, render: render, frame: p.frame)
    guard let image = source.image(Int(max(rect.width, rect.height).rounded(.up))) else {
        throw Failure("macOS cannot read this picture.")
    }

    // a platform shows sRGB; a format conversion keeps the picture's own colours (Display P3 from a phone)
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    var space = srgb
    if !p.forSharing, let own = image.colorSpace, own.model == .rgb, own.supportsOutput { space = own }
    // a 16-bit picture stays 16-bit as PNG
    let deep = !p.forSharing && p.format == .png && image.bitsPerComponent > 8
    let alpha: CGImageAlphaInfo = p.keepsTransparency ? .premultipliedLast : .noneSkipLast
    let info = alpha.rawValue | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
    guard let ctx = CGContext(data: nil, width: Int(render.width), height: Int(render.height), bitsPerComponent: deep ? 16 : 8,
                              bytesPerRow: 0, space: space, bitmapInfo: info)
    else { throw Failure("The picture is too large.") }
    if !p.keepsTransparency {
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: render))
    }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: rect)
    guard let out = ctx.makeImage() else { throw Failure("The picture is too large.") }

    // the pixels are upright now, so every orientation tag says so
    var meta: [CFString: Any] = [kCGImagePropertyOrientation: 1]
    if !p.forSharing {
        for key in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary, kCGImagePropertyIPTCDictionary] {
            if let d = props[key] { meta[key] = d }
        }
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            meta[kCGImagePropertyTIFFDictionary] = tiff
        }
    }

    var data = Data()
    for q in qualities(p) {
        let buffer = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(buffer, type(p.format).identifier as CFString, 1, nil) else {
            throw Failure("This Mac cannot write \(p.format.rawValue.uppercased()) pictures.")
        }
        var options = meta
        if p.isLossy { options[kCGImageDestinationLossyCompressionQuality] = q }
        CGImageDestinationAddImage(dest, out, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("The picture could not be written.") }
        data = buffer as Data
        if p.maxBytes == 0 || data.count <= p.maxBytes { break }
    }
    return data
}

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3, args[0] == "convert", let p = preset(args[1]) else {
    FileHandle.standardError.write(Data("usage: image-converter convert <\(presets.map(\.id).joined(separator: "|"))> <file>…\n".utf8))
    exit(2)
}
handleStop()
let files = args.dropFirst(2).map { URL(fileURLWithPath: $0) }
var failed: [String] = []
let fm = FileManager.default

for (i, input) in files.enumerated() {
    say(["type": "progress", "done": i, "total": files.count])
    let dir = input.deletingLastPathComponent()
    let target = freeName(for: input, suffix: p.suffix, ext: p.fileExtension, in: dir) { fm.fileExists(atPath: $0.path) }
    // written under a hidden name and renamed once complete, so the folder never shows half a file
    let part = dir.appendingPathComponent(".\(target.lastPathComponent).converting")
    do {
        let data = try autoreleasepool { try convert(input, p) }
        writing = part
        try data.write(to: part)
        try fm.moveItem(at: part, to: target)
        say(["type": "created", "path": target.path])
    } catch {
        try? fm.removeItem(at: part)
        failed.append("\(input.lastPathComponent): \(error)")
    }
    writing = nil
}
say(["type": "progress", "done": files.count, "total": files.count])

if !failed.isEmpty {
    FileHandle.standardError.write(Data((failed.joined(separator: "\n") + "\n").utf8))
    exit(1)
}
