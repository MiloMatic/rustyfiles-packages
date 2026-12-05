// What kind of file an extension is (Images, 3D & CAD, Code, …), and the dropdown's options
// built from a folder's extensions.
//
// An extension is looked up in each kind's own list first. Only an extension in no list falls
// back to its system type (UTType), and one that is in neither goes to Other, so every
// extension lands in a group. The lists come first because the system type is not enough:
// types that apps declare often have no parent type at all (3MF from a slicer, STEP, F3D,
// Blender files), so they conform to nothing; some extensions mean something else to macOS
// than in practice (.ts is an MPEG transport stream to it, TypeScript in almost every folder);
// and many extensions (SCAD, SKP, SLDPRT, IGES) have no type at all.
//
// An extension with two common meanings goes where it is met most on a Mac: .mts with
// Videos (AVCHD camera files, not TypeScript modules), .key with Presentations (Keynote, not
// private keys).
import Foundation
import UniformTypeIdentifiers

public struct Kind {
    public let id: String
    public let label: String
    /// extensions in lower case, without the dot
    public let extensions: Set<String>
    /// system types for extensions not in any list
    public let types: [UTType]
}

private func t(_ identifier: String) -> UTType? { UTType(identifier) }

/// The kinds in the order the dropdown has no use for (it sorts by count), but the order
/// `types` are tried in: a type that conforms to several (an XLSB is a spreadsheet and a zip;
/// glTF is 3D and JSON; HTML is text) gets the first, so the specific kinds come before the
/// broad ones (Text, Apps & installers, Archives).
public let kinds: [Kind] = [
    Kind(id: "spreadsheet", label: "Spreadsheets",
         extensions: ["xls", "xlsx", "xlsm", "xlsb", "xltx", "numbers", "ods", "csv", "tsv"],
         types: [.spreadsheet, .commaSeparatedText, .tabSeparatedText]),
    Kind(id: "presentation", label: "Presentations",
         extensions: ["key", "ppt", "pptx", "pptm", "pps", "ppsx", "potx", "odp"],
         types: [.presentation]),
    Kind(id: "document", label: "Documents",
         extensions: ["pdf", "doc", "docx", "docm", "dot", "dotx", "pages", "odt", "rtf", "rtfd", "wpd",
                      "epub", "mobi", "azw", "azw3", "djvu", "xps", "oxps"],
         types: [.pdf, .rtf, .rtfd, .epub, .compositeContent]),
    Kind(id: "image", label: "Images",
         extensions: ["jpg", "jpeg", "jpe", "jfif", "png", "apng", "gif", "webp", "heic", "heif", "avif", "jxl",
                      "jp2", "tif", "tiff", "bmp", "ico", "icns", "tga", "exr", "hdr", "dds",
                      "svg", "svgz", "eps", "ai", "psd", "psb", "xcf", "kra", "sketch", "fig", "xd",
                      "afdesign", "afphoto", "excalidraw",
                      "raw", "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "orf", "rw2", "raf",
                      "pef", "srw", "x3f", "3fr", "iiq"],
         types: [.image]),
    Kind(id: "video", label: "Videos",
         extensions: ["mp4", "m4v", "mov", "qt", "avi", "mkv", "webm", "wmv", "flv", "f4v", "mpg", "mpeg",
                      "m2v", "mts", "m2ts", "3gp", "3g2", "ogv", "vob", "mxf", "yuv", "y4m", "braw", "r3d",
                      "srt", "vtt", "ass", "ssa", "llc"],
         types: [.movie, .video]),
    Kind(id: "audio", label: "Audio",
         extensions: ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "aifc", "flac", "ogg", "oga", "opus",
                      "wma", "alac", "caf", "mid", "midi", "amr", "ape", "dsf", "m3u", "m3u8", "pls",
                      "logicx", "band", "als"],
         types: [.audio, .playlist]),
    Kind(id: "3d", label: "3D & CAD",
         extensions: [
            // meshes and scenes
            "stl", "3mf", "obj", "mtl", "glb", "gltf", "fbx", "dae", "ply", "usd", "usda", "usdc", "usdz",
            "abc", "x3d", "wrl", "vrml", "3ds", "max", "ma", "mb", "c4d", "lwo", "lws", "blend", "drc",
            "mtlx", "mdl", "tres", "tscn", "mix", "model", "ztl", "zpr", "spp", "sbsar", "bumpmesh",
            // CAD
            "step", "stp", "iges", "igs", "f3d", "f3z", "fcstd", "fcbak", "scad", "scadtest", "csg", "sldprt", "sldasm",
            "slddrw", "ipt", "iam", "idw", "prt", "asm", "catpart", "catproduct", "x_t", "x_b", "sat",
            "brep", "3dm", "skp", "ifc", "dwg", "dxf", "dgn", "shapr", "sc", "adsklib",
            // printing, laser and CNC
            "gcode", "gco", "gc", "bgcode", "bbscfg", "bbsflmt", "bbsprc", "orca_printer", "orca_filament", "ufp", "ctb", "cbddlp", "goo", "hfp", "ckb", "lbrn", "lbrn2", "clb",
            "fds", "xcs", "beam", "nc", "tap", "cura"],
         types: [.threeDContent]),
    Kind(id: "font", label: "Fonts",
         extensions: ["ttf", "otf", "ttc", "otc", "woff", "woff2", "dfont", "fon", "fnt", "pfb", "pfm"],
         types: [.font]),
    Kind(id: "web", label: "Web pages",
         extensions: ["html", "htm", "xhtml", "shtml", "mht", "mhtml", "webarchive", "webloc", "url"],
         types: [.html, .webArchive, .internetLocation]),
    Kind(id: "code", label: "Code",
         extensions: [
            "swift", "rs", "go", "py", "pyw", "rb", "php", "pl", "pm", "lua", "r", "jl", "dart", "kt", "kts",
            "java", "scala", "groovy", "gradle", "cs", "fs", "vb", "c", "h", "cc", "cpp", "cxx", "hpp", "hh",
            "m", "mm", "zig", "nim", "hs", "ex", "exs", "erl", "clj", "elm", "ml", "sol",
            "js", "mjs", "cjs", "jsx", "ts", "cts", "tsx", "vue", "svelte", "astro",
            "css", "scss", "sass", "less", "styl",
            "sh", "bash", "zsh", "fish", "command", "tool", "cmd", "bat", "ps1", "psm1", "applescript", "scpt",
            "sql", "graphql", "gql", "proto", "wasm", "wat", "ipynb", "patch", "diff", "cmake", "mk",
            "scons", "gd", "glsl", "hlsl", "metal", "shader", "wgsl"],
         types: [.sourceCode, .script, .shellScript]),
    Kind(id: "data", label: "Data & config",
         extensions: [
            "json", "jsonl", "ndjson", "json5", "geojson", "yaml", "yml", "toml", "xml", "plist", "ini", "cfg",
            "conf", "config", "properties", "env", "lock", "manifest", "rels", "types", "strings",
            "xcstrings", "entitlements", "xcconfig", "pbxproj", "sublime-project", "sublime-workspace",
            "gitignore", "gitattributes", "gitmodules", "editorconfig", "clang-format", "clangd",
            "pvsconfig", "pvsoptions", "db", "sqlite", "sqlite3", "parquet", "arrow", "avro", "npy", "npz",
            "pkl", "pickle", "h5", "hdf5", "mat", "sav", "dta", "kml", "kmz", "gpx", "ics", "vcf"],
         types: [.json, .xml, .yaml, .propertyList, .database]),
    Kind(id: "text", label: "Text",
         extensions: ["txt", "text", "md", "markdown", "mdx", "rst", "adoc", "org", "tex", "bib", "log", "nfo", "readme"],
         types: [.text]),
    Kind(id: "app", label: "Apps & installers",
         extensions: ["app", "dmg", "pkg", "mpkg", "iso", "img", "toast", "exe", "msi", "msix", "appx", "apk",
                      "apkm", "xapk", "aab", "ipa", "deb", "rpm", "appimage", "flatpakref", "snap",
                      "prefpane", "saver", "qlgenerator", "kext", "mobileconfig", "safariextz", "crx", "xpi", "vsix"],
         // not .executable: libraries (.dylib) and scripts are executables to macOS too
         types: [.application, .applicationBundle, .diskImage] + [t("com.apple.installer-package-archive")].compactMap { $0 }),
    Kind(id: "key", label: "Keys & certificates",
         extensions: ["p8", "p12", "pfx", "pem", "cer", "crt", "der", "pub", "csr", "mobileprovision",
                      "provisionprofile", "gpg", "pgp", "asc", "sig", "keychain"],
         types: [.x509Certificate, .pkcs12]),
    Kind(id: "archive", label: "Archives",
         extensions: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst", "lz",
                      "lz4", "lzma", "br", "z", "sit", "sitx", "cab", "arj", "cpio", "xar", "zipx"],
         types: [.archive]),
]

/// Every extension that is in no kind's list and has no system type that places it, and these,
/// whose system type would place them wrongly: .bin is a MacBinary archive to macOS but almost
/// always raw data (a glTF's buffers, firmware); libraries are executables to it.
public let otherKind = Kind(id: "other", label: "Other",
                            extensions: ["bin", "dat", "data", "bak", "old", "orig", "tmp", "temp", "swp", "part",
                                         "crdownload", "download", "torrent", "dylib", "so", "dll", "a", "o", "lib"],
                            types: [])

private let kindOfExtension: [String: String] = {
    var map: [String: String] = [:]
    for k in kinds + [otherKind] { for e in k.extensions { map[e] = k.id } }
    return map
}()

private let labels: [String: String] = Dictionary(uniqueKeysWithValues: (kinds + [otherKind]).map { ($0.id, $0.label) })

/// The kind an extension belongs to; never nil: what nothing places is Other.
/// - uti: the type rustyfiles reports for it, if any (it may be dynamic, "dyn.…", which places nothing)
public func kind(of ext: String, uti: String? = nil) -> String {
    let ext = ext.lowercased()
    if let id = kindOfExtension[ext] { return id }
    let type = uti.flatMap(UTType.init).flatMap { $0.isDynamic ? nil : $0 }
        ?? UTType(filenameExtension: ext).flatMap { $0.isDynamic ? nil : $0 }
    if let type, let k = kinds.first(where: { $0.types.contains { type.conforms(to: $0) } }) { return k.id }
    return otherKind.id
}

public func label(ofKind id: String) -> String { labels[id] ?? id }

/// One file in the folder, as rustyfiles sends it.
public struct Entry {
    public let ext: String
    public let uti: String?
    public let isDir: Bool
    public init(ext: String, uti: String? = nil, isDir: Bool = false) { self.ext = ext; self.uti = uti; self.isDir = isDir }
}

/// The dropdown's options for a folder, and for each kind the extensions its "All" keeps.
///
/// Option ids: "ext:<extension>", "kind:<kind>" (every extension of that kind in the folder),
/// "group:<kind>" (a submenu's own id, never chosen), "none" (no extension), "folders".
/// A kind with several extensions is a submenu (Images ▸ All, JPG, PNG); a kind with one is
/// just that extension, so a lone HTML needs no submenu. The kinds come by how many items they
/// have, Other last; within one, the extensions likewise; "No extension" and "Folders" at the end.
public func options(for entries: [Entry]) -> (options: [[String: Any]], extensionsOfKind: [String: [String]]) {
    var counts: [String: Int] = [:], utis: [String: String] = [:]
    var none = 0, folders = 0
    for e in entries {
        if e.isDir {
            folders += 1
        } else if !e.ext.isEmpty {
            let ext = e.ext.lowercased()
            counts[ext, default: 0] += 1
            if utis[ext] == nil, let u = e.uti { utis[ext] = u }
        } else {
            none += 1
        }
    }
    var grouped: [String: [String: Int]] = [:]
    for (ext, n) in counts { grouped[kind(of: ext, uti: utis[ext]), default: [:]][ext] = n }

    let byCount = { (a: (key: String, value: Int), b: (key: String, value: Int)) in a.value != b.value ? a.value > b.value : a.key < b.key }
    var rows: [(count: Int, label: String, other: Bool, option: [String: Any])] = []
    var extensionsOfKind: [String: [String]] = [:]
    for (id, exts) in grouped {
        let sorted = exts.sorted(by: byCount)
        let total = exts.values.reduce(0, +)
        extensionsOfKind[id] = sorted.map(\.key)
        let option: [String: Any]
        if sorted.count == 1 {
            option = extOption(sorted[0].key, total)
        } else {
            let children = [["id": "kind:\(id)", "label": "All", "count": total] as [String: Any]]
                + sorted.map { extOption($0.key, $0.value) }
            option = ["id": "group:\(id)", "label": label(ofKind: id), "count": total, "children": children]
        }
        // sorted by the label the menu shows: the kind's, or a lone extension's own
        rows.append((total, sorted.count == 1 ? sorted[0].key.uppercased() : label(ofKind: id), id == otherKind.id, option))
    }
    var options = rows.sorted {
        if $0.other != $1.other { return $1.other }
        return $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label
    }.map(\.option)
    if none > 0 { options.append(["id": "none", "label": "No extension", "count": none]) }
    if folders > 0 { options.append(["id": "folders", "label": "Folders", "count": folders]) }
    return (options, extensionsOfKind)
}

private func extOption(_ ext: String, _ count: Int) -> [String: Any] {
    ["id": "ext:\(ext)", "label": ext.uppercased(), "count": count]
}

/// The extensions the chosen option ids keep, each once, in the order chosen
/// ("" = no extension, "/" = folders, as rustyfiles reads them).
public func extensionsKept(by ids: [String], extensionsOfKind: [String: [String]]) -> [String] {
    var kept: [String] = []
    for id in ids {
        let exts: [String]
        switch id {
        case "folders": exts = ["/"]
        case "none": exts = [""]
        default:
            if id.hasPrefix("ext:") { exts = [String(id.dropFirst(4))] }
            else if id.hasPrefix("kind:") { exts = extensionsOfKind[String(id.dropFirst(5))] ?? [] }
            else { exts = [] }
        }
        for e in exts where !kept.contains(e) { kept.append(e) }
    }
    return kept
}
