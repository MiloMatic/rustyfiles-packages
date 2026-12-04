// The "Extension filter" package's program (see marketplace/README.md for the protocol).
// For each folder rustyfiles sends, it answers with one option per extension in it, with how
// many items have it, plus "No extension" and "Folders"; for a choice, with the extensions to
// keep. It ends when rustyfiles closes its stdin.
import Foundation

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

// option ids: "ext:<extension>", "none" (no extension), "folders"
func extensionKept(by id: String) -> String? {
    switch id {
    case "folders": return "/"
    case "none": return ""
    default: return id.hasPrefix("ext:") ? String(id.dropFirst(4)) : nil
    }
}

while let line = readLine() {
    guard let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    switch msg["type"] as? String {
    case "folder":
        var counts: [String: Int] = [:]
        var none = 0, folders = 0
        for e in msg["entries"] as? [[String: Any]] ?? [] {
            if e["isDir"] as? Bool == true {
                folders += 1
            } else if let ext = (e["ext"] as? String)?.lowercased(), !ext.isEmpty {
                counts[ext, default: 0] += 1
            } else {
                none += 1
            }
        }
        // the commonest first, then by name
        var options: [[String: Any]] = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { ["id": "ext:\($0.key)", "label": ".\($0.key)", "count": $0.value] }
        if none > 0 { options.append(["id": "none", "label": "No extension", "count": none]) }
        if folders > 0 { options.append(["id": "folders", "label": "Folders", "count": folders]) }
        send(["type": "options", "options": options])
    case "select":
        let ids = msg["ids"] as? [String] ?? []
        send(["type": "predicate", "extensions": ids.compactMap(extensionKept)])
    default:
        break
    }
}
