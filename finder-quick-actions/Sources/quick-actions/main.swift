// The "Finder Quick Actions" package's program (see marketplace/README.md for the protocol):
//   quick-actions remove-bg <image>…
//   quick-actions rotate left|right <image>…
//   quick-actions convert png|jpeg|heic <image>…
//   quick-actions pdf <image>…
// Every result is a new file beside its original, never the original itself, with " 2", " 3"…
// when the name is taken. Progress and the files made go to stdout as JSON lines; what failed
// goes to stderr, and the exit code is 1 when anything failed (2 for a wrong command line).
import AppKit
import CoreImage
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

func say(_ object: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: object)
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

func fail(_ s: String) {
    FileHandle.standardError.write(Data((s + "\n").utf8))
}

/// `<stem><suffix>.<ext>` beside `original`, numbered when taken.
func output(for original: URL, suffix: String, ext: String, in dir: URL? = nil) -> URL {
    let dir = dir ?? original.deletingLastPathComponent()
    let stem = original.deletingPathExtension().lastPathComponent + suffix
    var url = dir.appendingPathComponent(stem).appendingPathExtension(ext)
    var n = 2
    while FileManager.default.fileExists(atPath: url.path) {
        url = dir.appendingPathComponent("\(stem) \(n)").appendingPathExtension(ext)
        n += 1
    }
    return url
}

let context = CIContext()

/// The picture upright (its EXIF orientation applied).
func load(_ url: URL) throws -> CIImage {
    guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
        throw Failure("\(url.lastPathComponent) is not a picture that can be read.")
    }
    return image
}

/// Writes `image` as `type`, refusing to replace anything (the name was chosen free).
func write(_ image: CIImage, as type: UTType, to url: URL) throws {
    guard let cg = context.createCGImage(image, from: image.extent) else { throw Failure("\(url.lastPathComponent) could not be drawn.") }
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        throw Failure("\(fileExtension(type)) files cannot be written on this Mac.")
    }
    let options: [CFString: Any] = type == .png ? [:] : [kCGImageDestinationLossyCompressionQuality: 0.9]
    CGImageDestinationAddImage(dest, cg, options as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw Failure("\(url.lastPathComponent) could not be written.") }
}

/// The type a file is written back as, and its extension: its own when ImageIO can write it
/// (so a .jpg stays .jpg), PNG otherwise.
func writableType(of url: URL) -> (UTType, String) {
    let own = UTType(filenameExtension: url.pathExtension)
    let writable = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
    if let own, writable.contains(own.identifier) { return (own, url.pathExtension) }
    return (.png, "png")
}

/// The extension a converted file gets: the one people use (.jpg rather than .jpeg).
func fileExtension(_ type: UTType) -> String {
    type == .jpeg ? "jpg" : type.preferredFilenameExtension ?? "img"
}

func removeBackground(_ url: URL) throws -> URL {
    guard #available(macOS 14, *) else { throw Failure("Remove Background needs macOS 14 or later.") }
    let image = try load(url)
    let handler = VNImageRequestHandler(ciImage: image)
    let request = VNGenerateForegroundInstanceMaskRequest()
    try handler.perform([request])
    guard let result = request.results?.first, !result.allInstances.isEmpty else {
        throw Failure("No subject was found in \(url.lastPathComponent).")
    }
    let masked = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
    let out = output(for: url, suffix: "-nobg", ext: "png")
    try write(CIImage(cvPixelBuffer: masked), as: .png, to: out)
    return out
}

func rotate(_ url: URL, left: Bool) throws -> URL {
    // .left / .right orientations turn the picture a quarter counter-clockwise / clockwise
    let image = try load(url).oriented(left ? .left : .right)
    let (type, ext) = writableType(of: url)
    let out = output(for: url, suffix: left ? "-left" : "-right", ext: ext)
    try write(image, as: type, to: out)
    return out
}

func convert(_ url: URL, to type: UTType) throws -> URL {
    let image = try load(url)
    let out = output(for: url, suffix: "", ext: fileExtension(type))
    try write(image, as: type, to: out)
    return out
}

func makePDF(_ urls: [URL]) throws -> URL {
    let doc = PDFDocument()
    for u in urls {
        guard let image = NSImage(contentsOf: u), let page = PDFPage(image: image) else {
            throw Failure("\(u.lastPathComponent) is not a picture that can be read.")
        }
        doc.insert(page, at: doc.pageCount)
    }
    // one picture: named after it; several: after their folder
    let dir = urls[0].deletingLastPathComponent()
    let base = urls.count == 1 ? urls[0] : dir.appendingPathComponent(dir.lastPathComponent)
    let out = output(for: base, suffix: "", ext: "pdf", in: dir)
    guard doc.write(to: out) else { throw Failure("\(out.lastPathComponent) could not be written.") }
    return out
}

var args = Array(CommandLine.arguments.dropFirst())
let usage = "usage: quick-actions remove-bg|rotate left|right|convert png|jpeg|heic|pdf <file>…"
guard !args.isEmpty else { fail(usage); exit(2) }
let command = args.removeFirst()
var job: ((URL) throws -> URL)?
switch command {
case "remove-bg":
    job = removeBackground
case "rotate":
    guard let side = args.first, ["left", "right"].contains(side) else { fail(usage); exit(2) }
    args.removeFirst()
    job = { try rotate($0, left: side == "left") }
case "convert":
    let types: [String: UTType] = ["png": .png, "jpeg": .jpeg, "jpg": .jpeg, "heic": .heic]
    guard let name = args.first, let type = types[name] else { fail(usage); exit(2) }
    args.removeFirst()
    job = { try convert($0, to: type) }
case "pdf":
    break
default:
    fail(usage); exit(2)
}
let files = args.map { URL(fileURLWithPath: $0) }
guard !files.isEmpty else { fail(usage); exit(2) }

var failed = 0
if let job {
    for (i, f) in files.enumerated() {
        say(["type": "progress", "done": i, "total": files.count])
        do {
            say(["type": "created", "path": try job(f).path])
        } catch {
            failed += 1
            fail("\(error)")
        }
    }
    say(["type": "progress", "done": files.count, "total": files.count])
} else {
    do { say(["type": "created", "path": try makePDF(files).path]) } catch { failed = 1; fail("\(error)") }
}
exit(failed == 0 ? 0 : 1)
