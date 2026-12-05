import Foundation

/// A forgiving, fast XML tag scanner over raw bytes. It only reports tags with their byte
/// positions, so the caller can rewrite selected regions and keep everything else byte-identical.
struct XMLTag {
    var start: Int          // index of '<'
    var end: Int            // index after '>'
    var nameStart: Int
    var nameEnd: Int
    var isEnd: Bool
    var selfClosing: Bool
}

struct XMLAttr {
    var nameStart: Int, nameEnd: Int
    var valueStart: Int, valueEnd: Int   // without quotes
}

struct XMLScanner {
    let b: UnsafeBufferPointer<UInt8>
    var i = 0

    init(_ b: UnsafeBufferPointer<UInt8>) { self.b = b }

    mutating func next() -> XMLTag? {
        let n = b.count
        while i < n {
            guard let lt = find(60, from: i) else { i = n; return nil }   // '<'
            if lt + 1 >= n { i = n; return nil }
            let c = b[lt + 1]
            if c == 33 {   // '!': comment, CDATA or doctype
                if match(lt, "<!--") { i = (findSeq("-->", from: lt + 4) ?? n - 3) + 3; continue }
                if match(lt, "<![CDATA[") { i = (findSeq("]]>", from: lt + 9) ?? n - 3) + 3; continue }
                i = (find(62, from: lt) ?? n - 1) + 1; continue
            }
            if c == 63 { i = (findSeq("?>", from: lt + 2) ?? n - 2) + 2; continue }   // '?'
            let isEnd = c == 47
            var p = lt + (isEnd ? 2 : 1)
            let ns = p
            while p < n, !isSpace(b[p]), b[p] != 62, b[p] != 47 { p += 1 }
            let ne = p
            // find closing '>' outside quotes
            var q: UInt8 = 0
            while p < n {
                let ch = b[p]
                if q != 0 { if ch == q { q = 0 } } else if ch == 34 || ch == 39 { q = ch } else if ch == 62 { break }
                p += 1
            }
            let gt = min(p, n - 1)
            i = gt + 1
            return XMLTag(start: lt, end: gt + 1, nameStart: ns, nameEnd: ne, isEnd: isEnd, selfClosing: !isEnd && gt > 0 && b[gt - 1] == 47)
        }
        return nil
    }

    @inline(__always) func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

    @inline(__always) func find(_ c: UInt8, from: Int) -> Int? {
        var k = from
        while k < b.count { if b[k] == c { return k }; k += 1 }
        return nil
    }

    func findSeq(_ s: String, from: Int) -> Int? {
        let pat = Array(s.utf8)
        var k = from
        while k + pat.count <= b.count {
            if b[k] == pat[0] {
                var ok = true
                for j in 1..<pat.count where b[k + j] != pat[j] { ok = false; break }
                if ok { return k }
            }
            k += 1
        }
        return nil
    }

    func match(_ at: Int, _ s: String) -> Bool {
        let pat = Array(s.utf8)
        if at + pat.count > b.count { return false }
        for j in 0..<pat.count where b[at + j] != pat[j] { return false }
        return true
    }

    /// Local name (namespace prefix removed) equals `s`.
    func localNameIs(_ t: XMLTag, _ s: StaticString) -> Bool {
        var start = t.nameStart
        for k in t.nameStart..<t.nameEnd where b[k] == 58 { start = k + 1 }
        let len = t.nameEnd - start
        if len != s.utf8CodeUnitCount { return false }
        let p = s.utf8Start
        for j in 0..<len where b[start + j] != p[j] { return false }
        return true
    }

    func attributes(_ t: XMLTag) -> [XMLAttr] {
        var out: [XMLAttr] = []
        var p = t.nameEnd
        let end = t.end - 1
        while p < end {
            while p < end, isSpace(b[p]) || b[p] == 47 { p += 1 }
            if p >= end { break }
            let ns = p
            while p < end, b[p] != 61, !isSpace(b[p]) { p += 1 }
            let ne = p
            while p < end, b[p] != 34, b[p] != 39 { p += 1 }
            if p >= end { break }
            let q = b[p]
            let vs = p + 1
            p = vs
            while p < end, b[p] != q { p += 1 }
            out.append(XMLAttr(nameStart: ns, nameEnd: ne, valueStart: vs, valueEnd: p))
            p += 1
        }
        return out
    }

    func string(_ s: Int, _ e: Int) -> String { String(decoding: UnsafeBufferPointer(rebasing: b[s..<e]), as: UTF8.self) }

    func attrLocalName(_ a: XMLAttr) -> String {
        var s = a.nameStart
        for k in a.nameStart..<a.nameEnd where b[k] == 58 { s = k + 1 }
        return string(s, a.nameEnd)
    }

    func attrName(_ a: XMLAttr) -> String { string(a.nameStart, a.nameEnd) }

    func value(_ a: XMLAttr) -> String { XMLText.unescape(string(a.valueStart, a.valueEnd)) }

    /// Fast attribute lookup by exact qualified name.
    func attr(_ t: XMLTag, _ name: String) -> XMLAttr? {
        attributes(t).first { attrName($0) == name }
    }

    func attrLocal(_ t: XMLTag, _ name: String) -> XMLAttr? {
        attributes(t).first { attrLocalName($0) == name }
    }

    @inline(__always) func double(_ a: XMLAttr) -> Double {
        var k = a.valueStart
        while k < a.valueEnd, isSpace(b[k]) { k += 1 }
        return b.baseAddress!.advanced(by: k).withMemoryRebound(to: CChar.self, capacity: 1) { strtod($0, nil) }
    }

    @inline(__always) func int(_ a: XMLAttr) -> Int? {
        var k = a.valueStart
        while k < a.valueEnd, isSpace(b[k]) { k += 1 }
        var v = 0, any = false
        while k < a.valueEnd, b[k] >= 48, b[k] <= 57 { v = v * 10 + Int(b[k] - 48); k += 1; any = true }
        return any ? v : nil
    }
}

enum XMLText {
    static func unescape(_ s: String) -> String {
        if !s.contains("&") { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].firstIndex(of: ";") {
                let ent = String(s[s.index(after: i)..<semi])
                var rep: String?
                switch ent {
                case "amp": rep = "&"
                case "lt": rep = "<"
                case "gt": rep = ">"
                case "quot": rep = "\""
                case "apos": rep = "'"
                default:
                    if ent.hasPrefix("#x"), let v = UInt32(ent.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                    else if ent.hasPrefix("#"), let v = UInt32(ent.dropFirst()), let u = Unicode.Scalar(v) { rep = String(Character(u)) }
                }
                if let r = rep { out += r; i = s.index(after: semi); continue }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }
}
