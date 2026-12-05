import Foundation

public struct MeshPart: Identifiable, Sendable {
    public let id: Int
    public var name: String
    public var mesh: Mesh
    /// Placement of the part on the plate, for the preview.
    public var transform: Affine
    // Where the mesh lives in the file.
    var file: String
    var objectID: String
    var volumeIndex: Int?     // set when the object is split into volumes by triangle ranges
}

extension Mesh: @unchecked Sendable {}
extension Affine: @unchecked Sendable {}
extension TriAttr: @unchecked Sendable {}

public final class MeshDocument: @unchecked Sendable {
    public enum Format: Sendable { case stlBinary, stlASCII, threeMF }

    public let url: URL
    public let format: Format
    public private(set) var parts: [MeshPart]

    private var zip: ZipArchive?
    private var models: [String: ModelFile] = [:]
    private var configs: [String: ConfigFile] = [:]
    private var stlName = "mesh"

    /// Repair settings suited to the file format.
    public var repairOptions: RepairOptions {
        var o = RepairOptions()
        o.nudgeSplitVertices = format != .threeMF
        o.floatPositions = format != .threeMF
        return o
    }

    public var formatName: String {
        switch format {
        case .stlBinary: return "STL (binary)"
        case .stlASCII: return "STL (ASCII)"
        case .threeMF: return "3MF"
        }
    }

    public init(url: URL) throws {
        self.url = url
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        switch url.pathExtension.lowercased() {
        case "stl":
            let s = try STL.read(data)
            format = s.ascii ? .stlASCII : .stlBinary
            stlName = s.name ?? url.deletingPathExtension().lastPathComponent
            parts = [MeshPart(id: 0, name: url.deletingPathExtension().lastPathComponent, mesh: s.mesh,
                              transform: .identity, file: "", objectID: "")]
        case "3mf":
            format = .threeMF
            parts = []
            try load3MF(data)
        default:
            throw MeshFileError.unsupported("Only STL and 3MF files are supported.")
        }
        if parts.isEmpty || parts.allSatisfy({ $0.mesh.triangles.isEmpty }) {
            throw MeshFileError.unreadable("The file contains no triangles.")
        }
    }

    // MARK: 3MF

    private func mainModelPath(_ z: ZipArchive) -> String {
        if let e = z.entry("_rels/.rels"), let d = try? z.read(e) {
            let s = String(decoding: d, as: UTF8.self)
            // <Relationship Target="/3D/3dmodel.model" ... Type=".../3dmodel"/>
            for rel in s.components(separatedBy: "<Relationship").dropFirst() where rel.contains("3dmodel") {
                if let r = rel.range(of: "Target=\"") {
                    let rest = rel[r.upperBound...]
                    if let end = rest.firstIndex(of: "\"") { return ModelFile.normalize(String(rest[..<end])) }
                }
            }
        }
        return "3D/3dmodel.model"
    }

    private func load3MF(_ data: Data) throws {
        let z = try ZipArchive(data: data)
        zip = z
        let mainPath = mainModelPath(z)
        for e in z.entries where e.name.lowercased().hasSuffix(".model") {
            models[e.name] = ModelFile(path: e.name, bytes: [UInt8](try z.read(e)))
        }
        guard let main = models[mainPath] ?? models.values.first(where: { !$0.items.isEmpty }) else {
            throw MeshFileError.unreadable("The 3MF package has no 3D model.")
        }
        for name in ["Metadata/model_settings.config", "Metadata/Slic3r_PE_model.config"] {
            if let e = z.entry(name), let d = try? z.read(e) { configs[e.name] = ConfigFile(path: e.name, bytes: [UInt8](d)) }
        }
        let slicerConfig = configs["Metadata/model_settings.config"]
        let anyConfig = slicerConfig ?? configs["Metadata/Slic3r_PE_model.config"]

        // Walk build items -> objects -> components to find every mesh object, its name and placement.
        struct Key: Hashable { var file: String; var id: String }
        var seen = Set<Key>()
        var found: [(Key, String, Affine)] = []
        func object(_ k: Key) -> ModelFile.Object? { models[k.file]?.objects.first { $0.id == k.id } }
        func visit(_ k: Key, _ t: Affine, _ name: String, _ depth: Int) {
            guard depth < 16, let o = object(k) else { return }
            if o.mesh != nil {
                if !seen.contains(k) { seen.insert(k); found.append((k, name, t)) }
            }
            let meshComps = o.components.count
            for (i, c) in o.components.enumerated() {
                let ck = Key(file: c.path ?? k.file, id: c.objectID)
                var partName = name
                if meshComps > 1 {
                    let pn = (k.file == main.path ? anyConfig?.objects[k.id]?.partNames[c.objectID] : nil)
                        ?? object(ck)?.name ?? "Part \(i + 1)"
                    partName = "\(name) › \(pn)"
                }
                visit(ck, t.after(c.transform), partName, depth + 1)
            }
        }
        for (i, item) in main.items.enumerated() {
            let k = Key(file: main.path, id: item.objectID)
            let name = anyConfig?.objects[item.objectID]?.name ?? object(k)?.name ?? "Object \(i + 1)"
            visit(k, item.transform, name, 0)
        }
        // Mesh objects not placed on the plate (should not happen, but keep them repairable).
        for (path, mf) in models.sorted(by: { $0.key < $1.key }) {
            for o in mf.objects where o.mesh != nil && !seen.contains(Key(file: path, id: o.id)) {
                seen.insert(Key(file: path, id: o.id))
                found.append((Key(file: path, id: o.id), o.name ?? "Object \(o.id)", .identity))
            }
        }

        var parts: [MeshPart] = []
        for (k, name, t) in found {
            guard let mesh = object(k)?.mesh else { continue }
            // Split by volume triangle ranges when the slicer config defines them for this object.
            if k.file == main.path, let cfg = anyConfig?.objects[k.id], cfg.volumes.count > 0,
               cfg.volumes.allSatisfy({ $0.first <= $0.last && $0.last < mesh.triangles.count }) {
                for (vi, v) in cfg.volumes.enumerated() {
                    var sub = Mesh()
                    sub.triangles = Array(mesh.triangles[v.first...v.last])
                    if mesh.hasAttributes { sub.attributes = Array(mesh.attributes[v.first...v.last]) }
                    sub.positions = mesh.positions
                    sub.compactVertices()
                    let pname = cfg.volumes.count > 1 ? "\(name) › \(v.name ?? "Part \(vi + 1)")" : name
                    parts.append(MeshPart(id: parts.count, name: pname, mesh: sub, transform: t,
                                          file: k.file, objectID: k.id, volumeIndex: vi))
                }
            } else {
                parts.append(MeshPart(id: parts.count, name: name, mesh: mesh, transform: t, file: k.file, objectID: k.id))
            }
        }
        self.parts = parts
    }

    // MARK: Saving

    /// Write the document with the given replacement meshes (by part id) to `dest`.
    public func save(replacing newMeshes: [Int: Mesh], to dest: URL) throws {
        switch format {
        case .stlASCII, .stlBinary:
            let m = newMeshes[0] ?? parts[0].mesh
            try STL.write(m, ascii: format == .stlASCII, name: stlName).write(to: dest, options: .atomic)
        case .threeMF:
            guard let z = zip else { return }
            var replaced: [String: Data] = [:]
            var modelReps: [String: [(Range<Int>, [UInt8])]] = [:]
            var configReps: [String: [(Range<Int>, [UInt8])]] = [:]
            // group parts by mesh object
            struct Key: Hashable { var file: String; var id: String }
            var groups: [Key: [MeshPart]] = [:]
            for p in parts { groups[Key(file: p.file, id: p.objectID), default: []].append(p) }
            for (k, ps) in groups {
                guard ps.contains(where: { newMeshes[$0.id] != nil }),
                      let mf = models[k.file], let obj = mf.objects.first(where: { $0.id == k.id }),
                      let range = obj.meshRange else { continue }
                var merged: Mesh
                let sorted = ps.sorted { ($0.volumeIndex ?? 0) < ($1.volumeIndex ?? 0) }
                if sorted.count == 1 && sorted[0].volumeIndex == nil {
                    merged = newMeshes[sorted[0].id] ?? sorted[0].mesh
                } else {
                    merged = Mesh()
                    let cfgPath = configs["Metadata/model_settings.config"]?.objects[k.id] != nil
                        ? "Metadata/model_settings.config" : "Metadata/Slic3r_PE_model.config"
                    let cfgObj = configs[cfgPath]?.objects[k.id]
                    for p in sorted {
                        let m = newMeshes[p.id] ?? p.mesh
                        let first = merged.triangles.count
                        let off = Int32(merged.positions.count)
                        merged.positions += m.positions
                        let anyAttr = merged.hasAttributes || m.hasAttributes
                        if anyAttr && !merged.hasAttributes { merged.attributes = [TriAttr?](repeating: nil, count: merged.triangles.count) }
                        merged.triangles += m.triangles.map { $0 &+ Tri(repeating: off) }
                        if anyAttr { merged.attributes += m.hasAttributes ? m.attributes : [TriAttr?](repeating: nil, count: m.triangles.count) }
                        let last = merged.triangles.count - 1
                        if let vi = p.volumeIndex, let v = cfgObj?.volumes[vi] {
                            configReps[cfgPath, default: []].append((v.firstRange, Array(String(first).utf8)))
                            configReps[cfgPath, default: []].append((v.lastRange, Array(String(last).utf8)))
                        }
                    }
                }
                modelReps[k.file, default: []].append((range, ModelFile.meshXML(merged, outer: obj.outerIndent, inner: obj.innerIndent)))
            }
            for (file, reps) in modelReps { replaced[file] = Data(ModelFile.splice(models[file]!.bytes, reps)) }
            for (file, reps) in configReps { replaced[file] = Data(ModelFile.splice(configs[file]!.bytes, reps)) }
            try z.write(replacing: replaced).write(to: dest, options: .atomic)
        }
    }

    /// "Model.stl" -> "Model (repaired).stl", numbered if it already exists.
    public func suggestedRepairURL() -> URL {
        let dir = url.deletingLastPathComponent()
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var candidate = dir.appendingPathComponent("\(base) (repaired)").appendingPathExtension(ext)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) (repaired \(n))").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}
