import Foundation
import Compression

/// Minimal ZIP writer (stored entries) and reader (stored + deflate) for .audioscribe packages.
/// iOS has no public zip API, so this follows the PKWARE APPNOTE layout directly.
enum Zip {
    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            for b in p { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFFFFFF
    }

    private static func le16(_ v: Int) -> Data { var x = UInt16(truncatingIfNeeded: v).littleEndian; return Data(bytes: &x, count: 2) }
    private static func le32(_ v: UInt32) -> Data { var x = v.littleEndian; return Data(bytes: &x, count: 4) }

    /// Writes `entries` (name → data) as an uncompressed zip (audio is already compressed).
    static func write(_ entries: [(String, Data)], to url: URL) throws {
        var out = Data()
        var central = Data()
        for (name, data) in entries {
            let n = Data(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(out.count)
            var h = Data()
            h += le32(0x04034b50); h += le16(20); h += le16(0x0800); h += le16(0)   // version, UTF-8 flag, stored
            h += le16(0); h += le16(0x21)                                          // time, date (1980-01-01)
            h += le32(crc); h += le32(UInt32(data.count)); h += le32(UInt32(data.count))
            h += le16(n.count); h += le16(0)
            out += h; out += n; out += data
            var c = Data()
            c += le32(0x02014b50); c += le16(20); c += le16(20); c += le16(0x0800); c += le16(0)
            c += le16(0); c += le16(0x21)
            c += le32(crc); c += le32(UInt32(data.count)); c += le32(UInt32(data.count))
            c += le16(n.count); c += le16(0); c += le16(0); c += le16(0); c += le16(0); c += le32(0)
            c += le32(offset)
            central += c; central += n
        }
        let cdOffset = UInt32(out.count)
        out += central
        var e = Data()
        e += le32(0x06054b50); e += le16(0); e += le16(0)
        e += le16(entries.count); e += le16(entries.count)
        e += le32(UInt32(central.count)); e += le32(cdOffset); e += le16(0)
        out += e
        try out.write(to: url, options: .atomic)
    }

    /// Reads every file entry of a zip into memory.
    static func read(_ url: URL) throws -> [String: Data] {
        let d = try Data(contentsOf: url, options: .mappedIfSafe)
        let bytes = [UInt8](d)
        func u16(_ o: Int) -> Int { o + 1 < bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 3 < bytes.count ? u16(o) | u16(o + 2) << 16 : 0 }
        // end of central directory
        var eocd = -1
        var i = bytes.count - 22
        while i >= max(0, bytes.count - 66000) { if u32(i) == 0x06054b50 { eocd = i; break }; i -= 1 }
        guard eocd >= 0 else { throw CocoaError(.fileReadCorruptFile) }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [String: Data] = [:]
        for _ in 0..<count {
            guard u32(p) == 0x02014b50 else { break }
            let method = u16(p + 10)
            let csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32)
            let local = u32(p + 42)
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + xlen + clen
            guard u32(local) == 0x04034b50 else { continue }
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + csize <= bytes.count, !name.hasSuffix("/") else { continue }
            let comp = Data(bytes[start..<(start + csize)])
            if method == 0 { out[name] = comp }
            else if method == 8, let inflated = inflate(comp, size: usize) { out[name] = inflated }
        }
        return out
    }

    private static func inflate(_ d: Data, size: Int) -> Data? {
        guard size > 0 else { return Data() }
        var dst = Data(count: size)
        let n = dst.withUnsafeMutableBytes { (o: UnsafeMutableRawBufferPointer) -> Int in
            d.withUnsafeBytes { (s: UnsafeRawBufferPointer) -> Int in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, size,
                                          s.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == size ? dst : nil
    }
}
