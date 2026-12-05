// The "Extension filter" package's program (see marketplace/README.md for the protocol).
// For each folder rustyfiles sends, it answers with the extensions in it, grouped by what they
// are (Images, 3D & CAD, …; see ExtensionKinds), with how many items have each, plus
// "No extension" and "Folders"; for a choice, with the extensions to keep. It ends when
// rustyfiles closes its stdin.
import ExtensionKinds
import Foundation

func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
    FileHandle.standardOutput.write(data + Data("\n".utf8))
}

// the last folder's extensions per kind, for "All" in a later "select"
var extensionsOfKind: [String: [String]] = [:]

while let line = readLine() {
    guard let msg = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
    switch msg["type"] as? String {
    case "folder":
        let entries = (msg["entries"] as? [[String: Any]] ?? []).map {
            Entry(ext: $0["ext"] as? String ?? "", uti: $0["uti"] as? String, isDir: $0["isDir"] as? Bool == true)
        }
        let made = options(for: entries)
        extensionsOfKind = made.extensionsOfKind
        send(["type": "options", "options": made.options])
    case "select":
        let ids = msg["ids"] as? [String] ?? []
        send(["type": "predicate", "extensions": extensionsKept(by: ids, extensionsOfKind: extensionsOfKind)])
    default:
        break
    }
}
