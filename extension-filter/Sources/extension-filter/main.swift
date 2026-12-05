// The "Extension filter" package's program (see marketplace/README.md for the protocol).
// For each folder rustyfiles sends, it answers with the extensions in it, grouped by what they
// are (Images, Videos, …), with how many items have each, plus "No extension" and "Folders";
// for a choice, with the extensions to keep. It ends when rustyfiles closes its stdin.
//
// A kind with several extensions in the folder is a submenu: Images ▸ All, JPG, PNG. A kind
// with one, or an extension of no kind here, is a plain option (HTML).
import Foundation
import UniformTypeIdentifiers

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

/// The kinds, in the order an extension is tried against them: the first a type conforms to
/// wins, so the narrower ones (Web pages, Code) come before the broad Text.
let kinds: [(id: String, label: String, types: [UTType])] = [
    ("image", "Images", [.image]),
    ("video", "Videos", [.movie, .video]),
    ("audio", "Audio", [.audio]),
    ("web", "Web pages", [.html, .xml]),
    ("code", "Code", [.sourceCode, .script, .json, .propertyList]),
    ("document", "Documents", [.pdf, .rtf, .presentation, .spreadsheet, .compositeContent, .epub]),
    ("text", "Text", [.text]),
    ("archive", "Archives", [.archive, .diskImage]),
    ("font", "Fonts", [.font]),
    ("app", "Apps", [.application, .applicationBundle]),
]

func kind(of ext: String, uti: String?) -> String? {
    guard let type = uti.flatMap(UTType.init) ?? UTType(filenameExtension: ext) else { return nil }
    return kinds.first { $0.types.contains { type.conforms(to: $0) } }?.id
}

// option ids: "ext:<extension>", "kind:<kind>" (every extension of that kind in the folder),
// "none" (no extension), "folders"
var extensionsOfKind: [String: [String]] = [:]

func extensionsKept(by id: String) -> [String] {
    switch id {
    case "folders": return ["/"]
    case "none": return [""]
    default:
        if id.hasPrefix("ext:") { return [String(id.dropFirst(4))] }
        if id.hasPrefix("kind:") { return extensionsOfKind[String(id.dropFirst(5))] ?? [] }
        return []
    }
}

func extOption(_ ext: String, _ count: Int) -> [String: Any] {
    ["id": "ext:\(ext)", "label": ext.uppercased(), "count": count]
}

while let line = readLine() {
    guard let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    switch msg["type"] as? String {
    case "folder":
        var counts: [String: Int] = [:], utis: [String: String] = [:]
        var none = 0, folders = 0
        for e in msg["entries"] as? [[String: Any]] ?? [] {
            if e["isDir"] as? Bool == true {
                folders += 1
            } else if let ext = (e["ext"] as? String)?.lowercased(), !ext.isEmpty {
                counts[ext, default: 0] += 1
                if utis[ext] == nil { utis[ext] = e["uti"] as? String }
            } else {
                none += 1
            }
        }
        // the commonest first, then by name
        let byCount = { (a: (key: String, value: Int), b: (key: String, value: Int)) in a.value != b.value ? a.value > b.value : a.key < b.key }
        var grouped: [String: [String: Int]] = [:], loose: [String: Int] = [:]
        for (ext, n) in counts {
            if let k = kind(of: ext, uti: utis[ext]) { grouped[k, default: [:]][ext] = n } else { loose[ext] = n }
        }
        extensionsOfKind = grouped.mapValues { Array($0.keys) }

        var entries: [(count: Int, label: String, option: [String: Any])] = []
        for k in kinds {
            guard let exts = grouped[k.id] else { continue }
            let total = exts.values.reduce(0, +)
            let sorted = exts.sorted(by: byCount)
            if sorted.count == 1 {
                entries.append((total, sorted[0].key, extOption(sorted[0].key, total)))
            } else {
                let children = [["id": "kind:\(k.id)", "label": "All", "count": total] as [String: Any]]
                    + sorted.map { extOption($0.key, $0.value) }
                entries.append((total, k.label, ["id": "group:\(k.id)", "label": k.label, "count": total, "children": children]))
            }
        }
        for (ext, n) in loose { entries.append((n, ext, extOption(ext, n))) }
        var options = entries.sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }.map(\.option)
        if none > 0 { options.append(["id": "none", "label": "No extension", "count": none]) }
        if folders > 0 { options.append(["id": "folders", "label": "Folders", "count": folders]) }
        send(["type": "options", "options": options])
    case "select":
        let ids = msg["ids"] as? [String] ?? []
        var kept: [String] = []
        for e in ids.flatMap(extensionsKept) where !kept.contains(e) { kept.append(e) }
        send(["type": "predicate", "extensions": kept])
    default:
        break
    }
}
