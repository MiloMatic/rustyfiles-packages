import Foundation

/// Minimal ZIP reader/writer for 3MF packages (stored + deflate, ZIP64 when reading).
/// Unchanged entries are copied byte for byte when writing.
struct ZipArchive {
    struct Entry {
        var name: String
        var method: UInt16
        var flags: UInt16
        var crc: UInt32
        var compressedSize: Int
        var size: Int
        var dataOffset: Int      // offset of compressed data in the source archive
        var modTime: UInt16
        var modDate: UInt16
    }

    let data: Data
    private(set) var entries: [Entry] = []

    init(data: Data) throws {
        self.data = data
        try parse()
    }

    private func u16(_ o: Int) -> UInt16 { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt16.self).littleEndian } }
    private func u32(_ o: Int) -> UInt32 { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian } }
    private func u64(_ o: Int) -> UInt64 { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt64.self).littleEndian } }

    private mutating func parse() throws {
        let bad = MeshFileError.unreadable("The 3MF file is not a valid ZIP package.")
        guard data.count >= 22 else { throw bad }
        var eocd = -1
        var i = data.count - 22
        let stopAt = max(0, data.count - 22 - 65_535)
        while i >= stopAt {
            if u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw bad }
        var count = Int(u16(eocd + 10))
        var cdOffset = Int(u32(eocd + 16))
        // ZIP64 end of central directory
        if eocd >= 20, u32(eocd - 20) == 0x0706_4b50 {
            let z64 = Int(u64(eocd - 20 + 8))
            if z64 + 56 <= data.count, u32(z64) == 0x0606_4b50 {
                count = Int(u64(z64 + 32))
                cdOffset = Int(u64(z64 + 48))
            }
        }
        var p = cdOffset
        for _ in 0..<count {
            guard p + 46 <= data.count, u32(p) == 0x0201_4b50 else { throw bad }
            let flags = u16(p + 8)
            let method = u16(p + 10)
            let time = u16(p + 12), date = u16(p + 14)
            let crc = u32(p + 16)
            var csize = Int(u32(p + 20))
            var usize = Int(u32(p + 24))
            let nlen = Int(u16(p + 28)), xlen = Int(u16(p + 30)), clen = Int(u16(p + 32))
            var local = Int(u32(p + 42))
            let name = String(decoding: data[(data.startIndex + p + 46)..<(data.startIndex + p + 46 + nlen)], as: UTF8.self)
            // ZIP64 extra field
            var x = p + 46 + nlen
            let xend = x + xlen
            while x + 4 <= xend {
                let id = u16(x), sz = Int(u16(x + 2))
                if id == 0x0001 {
                    var q = x + 4
                    if usize == 0xffff_ffff { usize = Int(u64(q)); q += 8 }
                    if csize == 0xffff_ffff { csize = Int(u64(q)); q += 8 }
                    if local == 0xffff_ffff { local = Int(u64(q)); q += 8 }
                }
                x += 4 + sz
            }
            guard local + 30 <= data.count, u32(local) == 0x0403_4b50 else { throw bad }
            let dataOffset = local + 30 + Int(u16(local + 26)) + Int(u16(local + 28))
            entries.append(Entry(name: name, method: method, flags: flags, crc: crc, compressedSize: csize, size: usize,
                                 dataOffset: dataOffset, modTime: time, modDate: date))
            p += 46 + nlen + xlen + clen
        }
    }

    func entry(_ name: String) -> Entry? {
        let n = name.hasPrefix("/") ? String(name.dropFirst()) : name
        return entries.first { $0.name == n } ?? entries.first { $0.name.lowercased() == n.lowercased() }
    }

    func rawData(_ e: Entry) -> Data {
        data.subdata(in: (data.startIndex + e.dataOffset)..<(data.startIndex + e.dataOffset + e.compressedSize))
    }

    func read(_ e: Entry) throws -> Data {
        let raw = rawData(e)
        switch e.method {
        case 0: return raw
        case 8:
            if e.size == 0 { return Data() }
            guard let out = try? (raw as NSData).decompressed(using: .zlib) as Data, out.count == e.size else {
                throw MeshFileError.unreadable("Could not decompress \(e.name).")
            }
            return out
        default:
            throw MeshFileError.unsupported("\(e.name) uses an unsupported compression method (\(e.method)).")
        }
    }

    /// Write a new archive: entries listed in `replaced` get new content, all others are copied as they are.
    func write(replacing replaced: [String: Data]) throws -> Data {
        var out = Data()
        var central = Data()
        func put16(_ d: inout Data, _ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        func put32(_ d: inout Data, _ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        for e in entries {
            var method = e.method, crc = e.crc, size = e.size
            var payload: Data
            if let new = replaced[e.name] {
                crc = CRC32.checksum(new)
                size = new.count
                if let c = try? (new as NSData).compressed(using: .zlib) as Data, c.count < new.count {
                    payload = c; method = 8
                } else { payload = new; method = 0 }
            } else {
                payload = rawData(e)
            }
            guard out.count < 0xffff_fff0, payload.count < 0xffff_fff0, size < 0xffff_fff0 else {
                throw MeshFileError.unsupported("The repaired 3MF would be larger than 4 GB.")
            }
            let offset = UInt32(out.count)
            let nameBytes = Data(e.name.utf8)
            let flags: UInt16 = (e.flags & 0x0800)   // keep UTF-8 flag, no data descriptor
            // local header
            put32(&out, 0x0403_4b50); put16(&out, 20); put16(&out, flags); put16(&out, method)
            put16(&out, e.modTime); put16(&out, e.modDate)
            put32(&out, crc); put32(&out, UInt32(payload.count)); put32(&out, UInt32(size))
            put16(&out, UInt16(nameBytes.count)); put16(&out, 0)
            out.append(nameBytes)
            out.append(payload)
            // central directory record
            put32(&central, 0x0201_4b50); put16(&central, 20); put16(&central, 20); put16(&central, flags); put16(&central, method)
            put16(&central, e.modTime); put16(&central, e.modDate)
            put32(&central, crc); put32(&central, UInt32(payload.count)); put32(&central, UInt32(size))
            put16(&central, UInt16(nameBytes.count)); put16(&central, 0); put16(&central, 0)
            put16(&central, 0); put16(&central, 0); put32(&central, 0); put32(&central, offset)
            central.append(nameBytes)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        put32(&out, 0x0605_4b50); put16(&out, 0); put16(&out, 0)
        put16(&out, UInt16(entries.count)); put16(&out, UInt16(entries.count))
        put32(&out, UInt32(central.count)); put32(&out, cdOffset); put16(&out, 0)
        return out
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func checksum(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xffff_ffff
        d.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for b in raw { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        }
        return c ^ 0xffff_ffff
    }
}
