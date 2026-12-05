import Foundation
import simd

public enum MeshFileError: LocalizedError {
    case unreadable(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let s): return s
        case .unsupported(let s): return s
        }
    }
}

enum STL {
    struct Loaded {
        var mesh: Mesh
        var ascii: Bool
        var name: String?
    }

    static func read(_ data: Data) throws -> Loaded {
        if data.count >= 84 {
            let n = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self).littleEndian) }
            if 84 + n * 50 == data.count { return Loaded(mesh: readBinary(data, count: n), ascii: false, name: nil) }
        }
        let head = String(decoding: data.prefix(512), as: UTF8.self).lowercased()
        if head.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("solid") {
            return try readASCII(data)
        }
        // Some exporters write a wrong triangle count; fall back to the size.
        if data.count >= 84, (data.count - 84) % 50 == 0 {
            return Loaded(mesh: readBinary(data, count: (data.count - 84) / 50), ascii: false, name: nil)
        }
        throw MeshFileError.unreadable("This does not look like an STL file.")
    }

    static func readBinary(_ data: Data, count n: Int) -> Mesh {
        var soup = [SIMD3<Float>]()
        soup.reserveCapacity(n * 3)
        data.withUnsafeBytes { raw in
            for i in 0..<n {
                let o = 84 + i * 50 + 12
                for k in 0..<3 {
                    let x = Float(bitPattern: raw.loadUnaligned(fromByteOffset: o + k * 12, as: UInt32.self).littleEndian)
                    let y = Float(bitPattern: raw.loadUnaligned(fromByteOffset: o + k * 12 + 4, as: UInt32.self).littleEndian)
                    let z = Float(bitPattern: raw.loadUnaligned(fromByteOffset: o + k * 12 + 8, as: UInt32.self).littleEndian)
                    soup.append(SIMD3(x, y, z))
                }
            }
        }
        return weld(soup)
    }

    static func readASCII(_ data: Data) throws -> Loaded {
        var soup = [SIMD3<Float>]()
        var name: String?
        let bytes = [UInt8](data)
        var i = 0
        let n = bytes.count
        func skipWS() { while i < n, bytes[i] == 32 || bytes[i] == 9 || bytes[i] == 10 || bytes[i] == 13 { i += 1 } }
        func word() -> String {
            skipWS()
            let s = i
            while i < n, !(bytes[i] == 32 || bytes[i] == 9 || bytes[i] == 10 || bytes[i] == 13) { i += 1 }
            return String(decoding: bytes[s..<i], as: UTF8.self)
        }
        while i < n {
            let w = word()
            if w.isEmpty { break }
            switch w.lowercased() {
            case "solid":
                if name == nil {
                    var e = i
                    while e < n, bytes[e] != 10, bytes[e] != 13 { e += 1 }
                    name = String(decoding: bytes[i..<e], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    i = e
                }
            case "vertex":
                guard let x = Float(word()), let y = Float(word()), let z = Float(word()) else {
                    throw MeshFileError.unreadable("Invalid vertex in ASCII STL.")
                }
                soup.append(SIMD3(x, y, z))
            default: break
            }
        }
        guard soup.count % 3 == 0 else { throw MeshFileError.unreadable("Incomplete triangle in ASCII STL.") }
        return Loaded(mesh: weld(soup), ascii: true, name: name?.isEmpty == false ? name : nil)
    }

    /// STL is a triangle soup: identical corner coordinates become one shared vertex.
    static func weld(_ soup: [SIMD3<Float>]) -> Mesh {
        var map = [SIMD3<Float>: Int32](minimumCapacity: soup.count / 4)
        var pos: [V3] = []
        var tris: [Tri] = []
        tris.reserveCapacity(soup.count / 3)
        var idx = [Int32](repeating: 0, count: 3)
        for (i, p) in soup.enumerated() {
            let key = p + SIMD3<Float>(repeating: 0)   // folds -0 into +0
            if let j = map[key] { idx[i % 3] = j } else {
                let j = Int32(pos.count); map[key] = j; pos.append(V3(p)); idx[i % 3] = j
            }
            if i % 3 == 2 { tris.append(Tri(idx[0], idx[1], idx[2])) }
        }
        return Mesh(positions: pos, triangles: tris)
    }

    static func write(_ m: Mesh, ascii: Bool, name: String) -> Data {
        if ascii {
            var s = "solid \(name)\n"
            s.reserveCapacity(m.triangles.count * 200)
            for f in m.triangles.indices {
                let (a, b, c) = m.corners(f)
                var nrm = simd_cross(b - a, c - a)
                let l = simd_length(nrm); if l > 0 { nrm /= l }
                s += "  facet normal \(fmt(nrm.x)) \(fmt(nrm.y)) \(fmt(nrm.z))\n    outer loop\n"
                for p in [a, b, c] { s += "      vertex \(fmt(p.x)) \(fmt(p.y)) \(fmt(p.z))\n" }
                s += "    endloop\n  endfacet\n"
            }
            s += "endsolid \(name)\n"
            return Data(s.utf8)
        }
        var d = Data(count: 84 + m.triangles.count * 50)
        d.withUnsafeMutableBytes { raw in
            let header = Array("Repaired with Analyze Geometry".utf8)
            for (i, b) in header.enumerated() { raw[i] = b }
            raw.storeBytes(of: UInt32(m.triangles.count).littleEndian, toByteOffset: 80, as: UInt32.self)
            for f in m.triangles.indices {
                let (a, b, c) = m.corners(f)
                var nrm = simd_cross(b - a, c - a)
                let l = simd_length(nrm); if l > 0 { nrm /= l }
                var o = 84 + f * 50
                for v in [nrm, a, b, c] {
                    for k in 0..<3 {
                        raw.storeBytes(of: Float(v[k]).bitPattern.littleEndian, toByteOffset: o, as: UInt32.self)
                        o += 4
                    }
                }
            }
        }
        return d
    }

    static func fmt(_ v: Double) -> String {
        let f = Float(v)
        return f == 0 ? "0" : "\(f)"
    }
}
