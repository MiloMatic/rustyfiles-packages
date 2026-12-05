// The "3D Mesh repair" package's program:
//   mesh-repair report <file>   what is wrong with the mesh, as the card's lines
//   mesh-repair repair <file>   saves "Name (repaired).stl/.3mf" beside it; the original is never changed
// Speaks rustyfiles' package protocol (marketplace/README.md): JSON lines on stdout, the reason
// on stderr and a code other than 0 when something failed.
import Foundation
import MeshKit

func say(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

/// Every part's report; the 3D view's highlights are not needed here, so none are kept.
func analyze(_ doc: MeshDocument, intersections: Bool) -> [MeshReport] {
    var o = AnalysisOptions()
    o.maxHighlights = 0
    o.checkIntersections = intersections
    return doc.parts.map { Analyzer.analyze($0.mesh, options: o) }
}

/// The ? beside the issues the repair leaves alone: what they are and why they do not matter.
func help(_ k: IssueKind) -> String {
    switch k {
    case .selfIntersections:
        return "Faces of the same body that cut through each other, for example where two shapes overlap without being merged into one. It does not matter for 3D printing: the slicer fills whatever is inside the surface, so it prints as one solid."
    case .overlappingShells:
        return "Separate bodies that overlap each other. It does not matter for 3D printing: the slicer merges them into one solid when it slices."
    default:
        return k.explanation
    }
}

func report(_ url: URL) {
    let doc: MeshDocument
    do { doc = try MeshDocument(url: url) } catch { fail("The mesh could not be read: \(error.localizedDescription)") }
    let reports = analyze(doc, intersections: true)
    func total(_ k: IssueKind) -> Int { reports.reduce(0) { $0 + $1.count(k) } }
    let fixable = IssueKind.allCases.filter { $0.fixable && total($0) > 0 }
    let info = IssueKind.allCases.filter { !$0.fixable && total($0) > 0 }
    let errors = fixable.reduce(0) { $0 + total($1) }

    if errors > 0 {
        say(["type": "status", "tone": "warning", "text": errors == 1 ? "1 issue found" : "\(errors.formatted()) issues found"])
    } else if !info.isEmpty {
        say(["type": "status", "tone": "ok", "text": "No errors to fix"])
    } else {
        say(["type": "status", "tone": "ok", "text": "No issues found"])
    }
    if !fixable.isEmpty {
        say(["type": "heading", "text": "Errors"])
        for k in fixable {
            say(["type": "row", "label": k.title, "value": total(k).formatted(), "tone": "warning", "detail": k.explanation])
        }
    }
    say(["type": "heading", "text": "Mesh"])
    say(["type": "row", "label": "Format", "value": doc.formatName])
    if doc.parts.count > 1 { say(["type": "row", "label": "Parts", "value": doc.parts.count.formatted()]) }
    say(["type": "row", "label": "Triangles", "value": reports.reduce(0) { $0 + $1.faces }.formatted()])
    say(["type": "row", "label": "Shells (separate bodies)", "value": reports.reduce(0) { $0 + $1.shells }.formatted()])
    let holes = reports.reduce(0) { $0 + $1.holes }
    if holes > 0 { say(["type": "row", "label": "Holes", "value": holes.formatted()]) }
    // what the repair leaves alone describes the mesh, with a ? that says why it is no error
    for k in info { say(["type": "row", "label": k.title, "value": total(k).formatted(), "help": help(k)]) }
    let volume = reports.reduce(0.0) { $0 + $1.volume }
    // STL and 3MF are in millimetres
    say(["type": "row", "label": "Volume", "value": volume > 0 ? String(format: "%.2f cm³", volume / 1000) : "—"])
    if errors > 0 {
        say(["type": "text", "text": "Fix issues saves a repaired copy beside the file, or repairs the file itself when Replace file is ticked. In a 3MF only the meshes change; plates and settings are kept."])
    }
    say(["type": "button", "enabled": errors > 0])
}

/// The file being written, removed if the run is stopped (rustyfiles' card ends it with SIGTERM).
nonisolated(unsafe) var writing: URL?
nonisolated(unsafe) var stopSource: DispatchSourceSignal?

/// `replace`: the repaired mesh takes the file's place (Replace file in the card) instead of
/// going beside it; it is written next to it first, so a failed or stopped run leaves the file.
func repair(_ url: URL, replace: Bool) {
    signal(SIGTERM, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
    source.setEventHandler {
        if let w = writing { try? FileManager.default.removeItem(at: w) }
        exit(143)
    }
    source.resume()
    stopSource = source

    let doc: MeshDocument
    do { doc = try MeshDocument(url: url) } catch { fail("The mesh could not be read: \(error.localizedDescription)") }
    // self-intersections are only reported, so the repair does not look for them
    let reports = analyze(doc, intersections: false)
    let toFix = doc.parts.indices.filter { reports[$0].fixableIssueCount > 0 }
    guard !toFix.isEmpty else { fail("There is nothing to fix in this mesh.") }
    var meshes: [Int: Mesh] = [:]
    for (i, index) in toFix.enumerated() {
        let part = doc.parts[index]
        let (m, _) = Repairer.repair(part.mesh, options: doc.repairOptions) { f in
            say(["type": "progress", "done": Int((Double(i) + f) * 1000), "total": toFix.count * 1000 + 100])
        }
        meshes[part.id] = m
    }
    let dest = replace
        ? url.deletingLastPathComponent().appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent).repairing.\(url.pathExtension)")
        : doc.suggestedRepairURL()
    writing = dest
    do { try doc.save(replacing: meshes, to: dest) } catch {
        try? FileManager.default.removeItem(at: dest)
        fail("The repaired mesh could not be saved: \(error.localizedDescription)")
    }
    if replace {
        do { _ = try FileManager.default.replaceItemAt(url, withItemAt: dest) } catch {
            try? FileManager.default.removeItem(at: dest)
            fail("The file could not be replaced: \(error.localizedDescription)")
        }
    }
    writing = nil
    say(["type": "created", "path": replace ? url.path : dest.path])
    say(["type": "progress", "done": 1, "total": 1])
}

var args = Array(CommandLine.arguments.dropFirst())
let replace = args.count == 3 && args[0] == "repair" && args[1] == "--replace"
if replace { args.remove(at: 1) }
guard args.count == 2, ["report", "repair"].contains(args[0]) else {
    fail("usage: mesh-repair report <file> | mesh-repair repair [--replace] <file>  (STL or 3MF)", code: 2)
}
let url = URL(fileURLWithPath: args[1])
if args[0] == "report" { report(url) } else { repair(url, replace: replace) }
