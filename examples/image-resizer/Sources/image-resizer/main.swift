// The "Image resizer" panel (README: "Panels"). rustyfiles starts this program when the panel is
// shown for selected pictures and talks to it in JSON lines: it is told what is selected and what
// the user does with the controls, and answers with the panel's controls and small updates to
// them. It does nothing while nothing happens, and ends when its stdin closes.
//
// The new file size is estimated, not measured: a copy of the first picture at most 2560 pixels
// wide is made once, and as the sliders move four 256-pixel pieces of it are drawn at the new
// size and encoded in the chosen format and quality (a few milliseconds); their bytes per pixel
// give the whole (ResizerCore.estimate). A small copy of the whole picture would not do: it loses
// the grain and detail that take most of the bytes. Saving writes a new file beside each
// picture and never changes the original.
import CoreGraphics
import Foundation
import ImageIO
import ResizerCore
import UniformTypeIdentifiers

setvbuf(stdout, nil, _IOLBF, 0)

/// Writes one message; from any thread.
let outLock = NSLock()
func send(_ m: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: m) else { return }
    outLock.lock(); defer { outLock.unlock() }
    FileHandle.standardOutput.write(data + Data([0x0A]))
}

// MARK: the state, kept on one queue

let queue = DispatchQueue(label: "image-resizer.state")
var pictures: [URL] = []
var original = (width: 0, height: 0)
var percent = 50.0
var quality = 80.0
var format = Format.jpeg
/// The first picture, 2560 pixels at most (26 MB decoded), for the estimate; made once per picture.
var base: CGImage?
var baseFor: URL?
/// Slider moves that come while an estimate is made become one estimate, with the latest values.
var estimateQueued = false

func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

/// The picture's size as it is seen (a portrait photo stored on its side counts as portrait).
func size(of url: URL) -> (width: Int, height: Int)? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
          let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
    let o = (p[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    return o >= 5 ? (h, w) : (w, h)
}

/// A copy of `url` whose longer side is `maxPixels`, turned the way it is seen.
func thumbnail(_ url: URL, maxPixels: Int) -> CGImage? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                 kCGImageSourceCreateThumbnailWithTransform: true,
                                 kCGImageSourceShouldCacheImmediately: true,
                                 kCGImageSourceThumbnailMaxPixelSize: maxPixels]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
}

/// The bytes `image` takes in the chosen format and quality.
func bytes(_ image: CGImage) -> Int? {
    let data = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(data, format.uti as CFString, 1, nil) else { return nil }
    var props: [CFString: Any] = [:]
    if format.isLossy { props[kCGImageDestinationLossyCompressionQuality] = quality / 100 }
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    return CGImageDestinationFinalize(dest) ? data.length : nil
}

/// A `size`-pixel square of `image` as it would be at `target` (width, height), centred on
/// (`cx`, `cy`), fractions of the picture; smaller if the picture is.
func crop(_ image: CGImage, target: (width: Int, height: Int), size: Int, cx: Double, cy: Double) -> CGImage? {
    let w = min(size, target.width), h = min(size, target.height)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high
    // the whole picture drawn at the new size, moved so the piece's centre is in the middle
    let x = Double(w) / 2 - cx * Double(target.width), y = Double(h) / 2 - (1 - cy) * Double(target.height)
    ctx.draw(image, in: CGRect(x: x, y: y, width: Double(target.width), height: Double(target.height)))
    return ctx.makeImage()
}

func newSizeText() -> String {
    let s = scaled(width: original.width, height: original.height, percent: percent)
    return "\(s.width) × \(s.height)"
}

func view() {
    guard !pictures.isEmpty else {
        send(["type": "view", "body": [["type": "text", "text": "Select one or more pictures.", "style": "secondary"]]])
        return
    }
    let several = pictures.count > 1
    send(["type": "view", "body": [
        ["type": "keyValue", "id": "original", "label": several ? "First picture" : "Original", "value": "\(original.width) × \(original.height)"],
        ["type": "slider", "id": "size", "label": "Size", "min": 5, "max": 100, "step": 1, "value": percent, "format": "{value} %", "live": true],
        ["type": "segmented", "id": "format", "value": format.rawValue,
         "options": [["id": "jpeg", "title": "JPEG"], ["id": "png", "title": "PNG"], ["id": "heic", "title": "HEIC"]]],
        ["type": "slider", "id": "quality", "label": "Quality", "min": 10, "max": 100, "step": 1, "value": quality,
         "format": "{value} %", "live": true, "enabled": format.isLossy],
        ["type": "divider"],
        ["type": "keyValue", "id": "newSize", "label": "New size", "value": newSizeText()],
        ["type": "keyValue", "id": "fileSize", "label": several ? "File size, first" : "File size", "value": "…",
         "help": "Estimated from four pieces of the picture at the new size, so it can be some percent off."],
        ["type": "row", "children": [
            ["type": "spacer"],
            ["type": "button", "id": "save", "title": several ? "Save \(pictures.count) copies" : "Save copy", "style": "primary"],
        ]],
    ]])
    estimate()
}

/// Works out the file size again, soon, on the state queue.
func estimate() {
    guard !estimateQueued else { return }
    estimateQueued = true
    queue.async {
        estimateQueued = false
        estimateNow()
    }
}

/// The file size at `t` (no larger than `base`), from four pieces of it.
func estimateAt(_ t: (width: Int, height: Int), from base: CGImage) -> Int? {
    let pieces = cropCentres.compactMap { crop(base, target: t, size: 256, cx: $0.x, cy: $0.y) }
    let sizes = pieces.compactMap(bytes)
    guard let p = pieces.first, sizes.count == pieces.count else { return nil }
    return estimate(crops: sizes, cropPixels: p.width * p.height, pixels: t.width * t.height)
}

func estimateNow() {
    guard let first = pictures.first else { return }
    if baseFor != first {
        base = thumbnail(first, maxPixels: 2560)
        baseFor = first
    }
    var text = "–"
    if let base {
        let t = scaled(width: original.width, height: original.height, percent: percent)
        if t.width <= base.width {
            text = estimateAt(t, from: base).map { "about " + readable($0) } ?? "–"
        } else if let high = estimateAt((base.width, base.height), from: base),
                  let low = estimateAt((base.width / 2, base.height / 2), from: base) {
            // larger than the copy: how the bytes grew from half the copy to the whole of it
            // is carried on (ResizerCore.extrapolate)
            let e = extrapolate(low: (low, base.width / 2 * (base.height / 2)), high: (high, base.width * base.height), pixels: t.width * t.height)
            text = "about " + readable(e)
        }
    }
    send(["type": "update", "id": "fileSize", "props": ["value": text]])
}

func context(_ m: [String: Any]) {
    let sel = (m["selection"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
    let pics = sel.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    guard pics != pictures else { return }
    pictures = pics
    original = pics.first.flatMap(size(of:)) ?? (0, 0)
    view()
}

func event(_ m: [String: Any]) {
    switch m["id"] as? String {
    case "size":
        if let v = number(m["value"]) { percent = v }
        send(["type": "update", "id": "newSize", "props": ["value": newSizeText()]])
        estimate()
    case "quality":
        if let v = number(m["value"]) { quality = v }
        estimate()
    case "format":
        if let v = m["value"] as? String, let f = Format(rawValue: v) { format = f }
        send(["type": "update", "id": "quality", "props": ["enabled": format.isLossy]])
        estimate()
    case "save":
        save(pictures, percent: percent, quality: quality, format: format)
    case let id? where id.hasPrefix("save-") && m["kind"] as? String == "cancel":
        cancelled.insert(id)
    default:
        break
    }
}

// MARK: saving, on a queue of its own so the panel keeps answering

let work = DispatchQueue(label: "image-resizer.save")
var saves = 0
/// Tasks the user stopped (read and written on the state queue).
var cancelled: Set<String> = []
/// The file being written, removed if rustyfiles ends the program halfway.
let partialLock = NSLock()
var partial: URL?

func save(_ pics: [URL], percent: Double, quality q: Double, format f: Format) {
    guard !pics.isEmpty else { return }
    saves += 1
    let task = "save-\(saves)"
    send(["type": "task", "id": task, "title": pics.count == 1 ? "Saving a resized copy" : "Saving \(pics.count) resized copies"])
    work.async {
        var failed: String?
        for (i, url) in pics.enumerated() {
            if queue.sync(execute: { cancelled.contains(task) }) {
                send(["type": "task", "id": task, "end": "cancelled"])
                return
            }
            guard let s = size(of: url) else { failed = "\(url.lastPathComponent) could not be read."; continue }
            let n = scaled(width: s.width, height: s.height, percent: percent)
            let out = freeName(for: url, percent: Int(percent.rounded()), format: f) { FileManager.default.fileExists(atPath: $0.path) }
            // written under a hidden name and renamed when complete, so a half-written picture
            // is never left under the real name
            let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(out.lastPathComponent).\(getpid()).tmp")
            partialLock.lock(); partial = tmp; partialLock.unlock()
            var ok = false
            if let img = thumbnail(url, maxPixels: max(n.width, n.height)),
               let dest = CGImageDestinationCreateWithURL(tmp as CFURL, f.uti as CFString, 1, nil) {
                var props: [CFString: Any] = [:]
                if f.isLossy { props[kCGImageDestinationLossyCompressionQuality] = q / 100 }
                CGImageDestinationAddImage(dest, img, props as CFDictionary)
                ok = CGImageDestinationFinalize(dest) && (try? FileManager.default.moveItem(at: tmp, to: out)) != nil
            }
            partialLock.lock(); partial = nil; partialLock.unlock()
            if ok {
                send(["type": "created", "path": out.path])
            } else {
                try? FileManager.default.removeItem(at: tmp)
                failed = "\(url.lastPathComponent) could not be saved as \(f.rawValue.uppercased())."
            }
            send(["type": "task", "id": task, "done": i + 1, "total": pics.count])
        }
        if let failed {
            send(["type": "task", "id": task, "end": "error", "message": failed])
        } else {
            send(["type": "task", "id": task, "end": "ok"])
        }
    }
}

// MARK: the loop

// rustyfiles ends a panel's program with SIGTERM after closing its stdin: a half-written file is
// removed first
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
term.setEventHandler {
    partialLock.lock()
    if let partial { try? FileManager.default.removeItem(at: partial) }
    exit(0)
}
term.resume()

queue.async { view() }
while let line = readLine() {
    guard let m = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    switch m["type"] as? String {
    case "context": queue.async { context(m) }
    case "event": queue.async { event(m) }
    default: break
    }
}
// stdin closed: what the state queue still has to send, and a save under way, are finished first
queue.sync {}
work.sync {}
