import Foundation

/// One 3MF model file (3D/3dmodel.model or a sub-model such as 3D/Objects/object_1.model).
struct ModelFile {
    struct Component { var path: String?; var objectID: String; var transform: Affine }
    struct Object {
        var id: String
        var name: String?
        var mesh: Mesh?
        var components: [Component] = []
        /// Bytes to replace when the mesh changes: from '<vertices' to the end of '</triangles>'.
        var meshRange: Range<Int>?
        var outerIndent = "\n    "   // before <vertices>, </vertices>, <triangles>, </triangles>
        var innerIndent = "\n     "   // before <vertex> and <triangle>
    }
    struct Item { var objectID: String; var transform: Affine }

    var path: String
    var bytes: [UInt8]
    var objects: [Object] = []
    var items: [Item] = []

    init(path: String, bytes: [UInt8]) {
        self.path = path
        self.bytes = bytes
        parse()
    }

    private mutating func parse() {
        var objects: [Object] = []
        var items: [Item] = []
        bytes.withUnsafeBufferPointer { buf in
            var sc = XMLScanner(buf)
            var cur: Object?
            var pos: [V3] = []
            var tris: [Tri] = []
            var attrs: [TriAttr?] = []
            var anyAttr = false
            var vertStart = -1
            var inBuild = false
            while let t = sc.next() {
                if t.isEnd {
                    if sc.localNameIs(t, "object"), let o = cur { objects.append(o); cur = nil }
                    else if sc.localNameIs(t, "triangles"), vertStart >= 0 { cur?.meshRange = vertStart..<t.end }
                    else if sc.localNameIs(t, "mesh") {
                        if cur?.meshRange == nil, vertStart >= 0 { cur?.meshRange = vertStart..<t.start }
                        cur?.mesh = Mesh(positions: pos, triangles: tris, attributes: anyAttr ? attrs : [])
                        pos = []; tris = []; attrs = []; anyAttr = false; vertStart = -1
                    } else if sc.localNameIs(t, "build") { inBuild = false }
                    continue
                }
                if sc.localNameIs(t, "vertex") {
                    var x = 0.0, y = 0.0, z = 0.0
                    for a in sc.attributes(t) {
                        let len = a.nameEnd - a.nameStart
                        if len != 1 { continue }
                        switch buf[a.nameStart] {
                        case 120: x = sc.double(a)
                        case 121: y = sc.double(a)
                        case 122: z = sc.double(a)
                        default: break
                        }
                    }
                    pos.append(V3(x, y, z))
                } else if sc.localNameIs(t, "triangle") {
                    var v = Tri(0, 0, 0)
                    var extra: [(name: String, value: String)] = []
                    for a in sc.attributes(t) {
                        let len = a.nameEnd - a.nameStart
                        if len == 2 && buf[a.nameStart] == 118 {   // v1 v2 v3
                            let k = Int(buf[a.nameStart + 1]) - 49
                            if k >= 0 && k < 3 { v[k] = Int32(sc.int(a) ?? 0); continue }
                        }
                        extra.append((sc.attrName(a), sc.string(a.valueStart, a.valueEnd)))
                    }
                    tris.append(v)
                    if extra.isEmpty { attrs.append(nil) } else { attrs.append(TriAttr(pairs: extra)); anyAttr = true }
                } else if sc.localNameIs(t, "vertices") {
                    vertStart = t.start
                    cur?.outerIndent = indent(before: t.start, buf)
                } else if sc.localNameIs(t, "triangles") {
                    if t.selfClosing { cur?.meshRange = (vertStart >= 0 ? vertStart : t.start)..<t.end }
                } else if sc.localNameIs(t, "object") {
                    var o = Object(id: "")
                    for a in sc.attributes(t) {
                        switch sc.attrLocalName(a) {
                        case "id": o.id = sc.value(a)
                        case "name": o.name = sc.value(a)
                        default: break
                        }
                    }
                    if t.selfClosing { objects.append(o) } else { cur = o }
                } else if sc.localNameIs(t, "component") {
                    var c = Component(path: nil, objectID: "", transform: .identity)
                    for a in sc.attributes(t) {
                        switch sc.attrLocalName(a) {
                        case "objectid": c.objectID = sc.value(a)
                        case "path": c.path = ModelFile.normalize(sc.value(a))
                        case "transform": c.transform = Affine(threeMF: sc.value(a)) ?? .identity
                        default: break
                        }
                    }
                    cur?.components.append(c)
                } else if sc.localNameIs(t, "build") {
                    inBuild = !t.selfClosing
                } else if inBuild && sc.localNameIs(t, "item") {
                    var it = Item(objectID: "", transform: .identity)
                    for a in sc.attributes(t) {
                        switch sc.attrLocalName(a) {
                        case "objectid": it.objectID = sc.value(a)
                        case "transform": it.transform = Affine(threeMF: sc.value(a)) ?? .identity
                        default: break
                        }
                    }
                    items.append(it)
                }
                // remember the indentation of the first vertex/triangle line
                if (sc.localNameIs(t, "vertex")) && pos.count == 1 { cur?.innerIndent = indent(before: t.start, buf) }
            }
        }
        self.objects = objects
        self.items = items
    }

    private func indent(before i: Int, _ b: UnsafeBufferPointer<UInt8>) -> String {
        var k = i - 1
        while k >= 0, b[k] == 32 || b[k] == 9 { k -= 1 }
        if k >= 0, b[k] == 10 { return String(decoding: UnsafeBufferPointer(rebasing: b[k..<i]), as: UTF8.self) }
        return ""
    }

    static func normalize(_ p: String) -> String { p.hasPrefix("/") ? String(p.dropFirst()) : p }

    // MARK: Writing

    static func meshXML(_ m: Mesh, outer: String, inner: String) -> [UInt8] {
        var s = ""
        s.reserveCapacity(m.positions.count * 60 + m.triangles.count * 50)
        s += "<vertices>"
        for p in m.positions {
            s += inner; s += "<vertex x=\""; s += num(p.x); s += "\" y=\""; s += num(p.y); s += "\" z=\""; s += num(p.z); s += "\"/>"
        }
        s += outer; s += "</vertices>"; s += outer; s += "<triangles>"
        for f in m.triangles.indices {
            let t = m.triangles[f]
            s += inner; s += "<triangle v1=\""; s += String(t.x); s += "\" v2=\""; s += String(t.y); s += "\" v3=\""; s += String(t.z); s += "\""
            if let a = m.attr(f) { for (n, v) in a.pairs { s += " "; s += n; s += "=\""; s += v; s += "\"" } }
            s += "/>"
        }
        s += outer; s += "</triangles>"
        return Array(s.utf8)
    }

    static func num(_ v: Double) -> String {
        if v == 0 { return "0" }
        if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
        return "\(v)"
    }

    /// Replace byte ranges (must not overlap).
    static func splice(_ bytes: [UInt8], _ reps: [(Range<Int>, [UInt8])]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var at = 0
        for (r, new) in reps.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            out.append(contentsOf: bytes[at..<r.lowerBound])
            out.append(contentsOf: new)
            at = r.upperBound
        }
        out.append(contentsOf: bytes[at...])
        return out
    }
}

/// Slicer project settings that split one 3MF mesh object into parts by triangle ranges
/// (Metadata/model_settings.config or Metadata/Slic3r_PE_model.config).
struct ConfigFile {
    struct Volume {
        var first: Int, last: Int
        var firstRange: Range<Int>, lastRange: Range<Int>   // value bytes
        var name: String?
    }
    struct Object {
        var name: String?
        var volumes: [Volume] = []
        var partNames: [String: String] = [:]   // part id -> name (parts in sub-models)
    }

    var path: String
    var bytes: [UInt8]
    var objects: [String: Object] = [:]

    init(path: String, bytes: [UInt8]) {
        self.path = path
        self.bytes = bytes
        var objects: [String: Object] = [:]
        bytes.withUnsafeBufferPointer { buf in
            var sc = XMLScanner(buf)
            var curID: String?
            var cur = Object()
            var depth = 0             // element depth inside <object>
            var volIndex: Int?        // index in cur.volumes of the open volume/part
            var partID: String?
            while let t = sc.next() {
                guard curID != nil else {
                    if !t.isEnd && sc.localNameIs(t, "object"), let a = sc.attrLocal(t, "id") {
                        curID = sc.value(a); cur = Object(); depth = 0
                        if t.selfClosing { objects[curID!] = cur; curID = nil }
                    }
                    continue
                }
                if t.isEnd {
                    if depth == 0 { objects[curID!] = cur; curID = nil; continue }
                    depth -= 1
                    if depth == 0 { volIndex = nil; partID = nil }
                    continue
                }
                if depth == 0 && (sc.localNameIs(t, "volume") || sc.localNameIs(t, "part")) {
                    let fa = sc.attrLocal(t, "firstid"), la = sc.attrLocal(t, "lastid")
                    partID = sc.attrLocal(t, "id").map { sc.value($0) }
                    if let fa, let la, let f = sc.int(fa), let l = sc.int(la), l > 0 {
                        cur.volumes.append(Volume(first: f, last: l, firstRange: fa.valueStart..<fa.valueEnd,
                                                  lastRange: la.valueStart..<la.valueEnd, name: nil))
                        volIndex = cur.volumes.count - 1
                    }
                    if !t.selfClosing { depth += 1 }
                    continue
                }
                if sc.localNameIs(t, "metadata"), let k = sc.attrLocal(t, "key"), sc.value(k) == "name", let v = sc.attrLocal(t, "value") {
                    let name = sc.value(v)
                    if depth == 0 { cur.name = name }
                    else if depth == 1 {
                        if let vi = volIndex { cur.volumes[vi].name = name }
                        if let pid = partID { cur.partNames[pid] = name }
                    }
                }
                if !t.selfClosing { depth += 1 }
            }
        }
        self.objects = objects
    }
}
