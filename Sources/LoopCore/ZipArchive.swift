import Compression
import Foundation

public enum ZipError: Error, CustomStringConvertible, Equatable {
    case notAZip
    case damaged(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .notAZip: "Not a zip archive"
        case .damaged(let s): "The archive is damaged: \(s)"
        case .unsupported(let s): "The archive uses something this app can't read: \(s)"
        }
    }
}

/// A minimal zip archive, for project files (`ProjectFile`). Writes entries
/// stored, without compression (images are compressed already, and stored
/// entries can be read in place); reads stored and deflated entries, so a
/// project zipped by Finder or another tool opens too. No ZIP64, encryption
/// or multi-part archives: projects are far below 4 GB.
public enum ZipArchive {
    public struct Entry: Sendable {
        public var name: String
        public var data: Data
        public init(name: String, data: Data) { self.name = name; self.data = data }
    }

    // MARK: Writing

    /// The archive of `entries`, in order, stored.
    public static func write(_ entries: [Entry], date: Date = Date()) -> Data {
        var out = Data()
        var central = Data()
        let (dosTime, dosDate) = dos(date)
        for e in entries {
            let name = Data(e.name.utf8)
            let crc = CRC32.checksum(e.data)
            let offset = UInt32(out.count)
            // Local file header.
            out.u32(0x0403_4b50); out.u16(20); out.u16(0x0800)   // version 2.0; UTF-8 names
            out.u16(0); out.u16(dosTime); out.u16(dosDate)        // stored
            out.u32(crc); out.u32(UInt32(e.data.count)); out.u32(UInt32(e.data.count))
            out.u16(UInt16(name.count)); out.u16(0)
            out.append(name); out.append(e.data)
            // Central directory entry.
            central.u32(0x0201_4b50); central.u16(0x031e); central.u16(20)   // made by Unix, 3.0
            central.u16(0x0800); central.u16(0); central.u16(dosTime); central.u16(dosDate)
            central.u32(crc); central.u32(UInt32(e.data.count)); central.u32(UInt32(e.data.count))
            central.u16(UInt16(name.count)); central.u16(0); central.u16(0); central.u16(0); central.u16(0)
            central.u32(0o100644 << 16)                                       // -rw-r--r--
            central.u32(offset)
            central.append(name)
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        // End of central directory.
        out.u32(0x0605_4b50); out.u16(0); out.u16(0)
        out.u16(UInt16(entries.count)); out.u16(UInt16(entries.count))
        out.u32(UInt32(central.count)); out.u32(centralOffset); out.u16(0)
        return out
    }

    private static func dos(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        let time = UInt16((c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2)
        let day = UInt16(max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1))
        return (time, day)
    }

    // MARK: Reading

    /// An entry in an archive, read lazily from it.
    public struct Item: Sendable {
        public let name: String
        public let size: Int
        let method: UInt16
        let compressedSize: Int
        let crc: UInt32
        let localOffset: Int
        public var isFolder: Bool { name.hasSuffix("/") }
    }

    /// The entries listed in an archive's central directory.
    public static func items(in zip: Data) throws -> [Item] {
        let d = [UInt8](zip)
        // The end-of-central-directory record: 22 bytes, plus a comment of up to 64 KB.
        guard d.count >= 22 else { throw ZipError.notAZip }
        var eocd = -1
        var i = d.count - 22
        while i >= max(0, d.count - 22 - 65_535) {
            if d.u32(i) == 0x0605_4b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw ZipError.notAZip }
        let count = Int(d.u16(eocd + 10))
        let offset = Int(d.u32(eocd + 16))
        if count == 0xffff || offset == 0xffff_ffff { throw ZipError.unsupported("ZIP64") }
        var items: [Item] = []
        var p = offset
        for _ in 0..<count {
            guard p + 46 <= d.count, d.u32(p) == 0x0201_4b50 else { throw ZipError.damaged("central directory") }
            let flags = d.u16(p + 8), method = d.u16(p + 10)
            let crc = d.u32(p + 16)
            let compressed = Int(d.u32(p + 20)), size = Int(d.u32(p + 24))
            let nameLength = Int(d.u16(p + 28)), extra = Int(d.u16(p + 30)), comment = Int(d.u16(p + 32))
            let local = Int(d.u32(p + 42))
            guard p + 46 + nameLength <= d.count else { throw ZipError.damaged("central directory") }
            if flags & 1 != 0 { throw ZipError.unsupported("encryption") }
            let nameBytes = Array(d[(p + 46)..<(p + 46 + nameLength)])
            // Names are UTF-8 if flagged, else CP437; macOS and Windows write UTF-8, and ASCII is the same in both.
            let name = String(decoding: nameBytes, as: UTF8.self)
            items.append(Item(name: name, size: size, method: method, compressedSize: compressed, crc: crc, localOffset: local))
            p += 46 + nameLength + extra + comment
        }
        return items
    }

    /// An entry's contents, checked against its CRC.
    public static func data(of item: Item, in zip: Data) throws -> Data {
        let base = zip.startIndex
        let p = item.localOffset
        guard p + 30 <= zip.count, zip.u32(at: base + p) == 0x0403_4b50 else { throw ZipError.damaged("\(item.name): no local header") }
        let start = p + 30 + Int(zip.u16(at: base + p + 26)) + Int(zip.u16(at: base + p + 28))
        guard start + item.compressedSize <= zip.count else { throw ZipError.damaged("\(item.name): cut short") }
        let raw = zip.subdata(in: (base + start)..<(base + start + item.compressedSize))
        let out: Data
        switch item.method {
        case 0: out = raw
        case 8: out = try inflate(raw, size: item.size, name: item.name)
        default: throw ZipError.unsupported("compression method \(item.method) in \(item.name)")
        }
        guard out.count == item.size, CRC32.checksum(out) == item.crc else { throw ZipError.damaged("\(item.name): checksum") }
        return out
    }

    /// Raw deflate, as zip stores it (Compression's ZLIB is raw deflate, without zlib's header).
    private static func inflate(_ data: Data, size: Int, name: String) throws -> Data {
        if size == 0 { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw ZipError.damaged("\(name): can't be decompressed") }
        return out
    }
}

/// CRC-32 (IEEE), as zip uses.
enum CRC32 {
    static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xffff_ffff
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for b in buf { c = table[Int((c ^ UInt32(b)) & 0xff)] ^ (c >> 8) }
        }
        return c ^ 0xffff_ffff
    }
}

private extension Data {
    mutating func u16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    func u16(at i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func u32(at i: Int) -> UInt32 { UInt32(u16(at: i)) | UInt32(u16(at: i + 2)) << 16 }
}

private extension [UInt8] {
    func u16(_ i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func u32(_ i: Int) -> UInt32 { UInt32(u16(i)) | UInt32(u16(i + 2)) << 16 }
}
