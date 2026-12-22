// The thumbnail inside a .sundayloop file, read without a zip library.
//
// The app stores every entry uncompressed (src-tauri/src/files.rs), so the
// usual case is a slice of the file. Like the app's reader, this also takes
// deflated entries and one enclosing folder (a project zipped again by hand),
// and skips __MACOSX. Zip64 files aren't read (the app never writes them).

import Compression
import Foundation

enum ProjectZip {
  static let thumbnailName = "thumbnail.png"
  /// Larger than any thumbnail the app writes; anything bigger isn't one.
  static let maxThumbnailBytes = 16 << 20

  /// The PNG bytes of the project's thumbnail, or nil if it has none.
  static func thumbnail(in data: Data) -> Data? {
    let b = Bytes(data)
    guard let end = b.endOfCentralDirectory() else { return nil }
    let count = b.u16(end + 10), dirSize = b.u32(end + 12), dirStart = b.u32(end + 16)
    guard let count, let dirSize, let dirStart, dirStart + dirSize <= end else { return nil }
    var at = dirStart
    for _ in 0..<count {
      guard b.u32(at) == 0x0201_4b50,
            let method = b.u16(at + 10), let packed = b.u32(at + 20), let size = b.u32(at + 24),
            let nameLength = b.u16(at + 28), let extraLength = b.u16(at + 30), let commentLength = b.u16(at + 32),
            let local = b.u32(at + 42), let name = b.string(at + 46, nameLength)
      else { return nil }
      at += 46 + nameLength + extraLength + commentLength
      guard isThumbnail(name) else { continue }
      guard size <= maxThumbnailBytes, packed <= maxThumbnailBytes, b.u32(local) == 0x0403_4b50,
            let localName = b.u16(local + 26), let localExtra = b.u16(local + 28),
            let bytes = b.slice(local + 30 + localName + localExtra, packed)
      else { return nil }
      switch method {
      case 0: return bytes
      case 8: return inflate(bytes, size: size)
      default: return nil
      }
    }
    return nil
  }

  /// At the top, or inside one enclosing folder.
  static func isThumbnail(_ name: String) -> Bool {
    if name.hasPrefix("__MACOSX/") { return false }
    if name == thumbnailName { return true }
    let parts = name.split(separator: "/", omittingEmptySubsequences: false)
    return parts.count == 2 && parts[1] == thumbnailName
  }

  /// Raw deflate (what zip's method 8 is) to exactly `size` bytes.
  static func inflate(_ packed: Data, size: Int) -> Data? {
    guard size > 0 else { return nil }
    var out = Data(count: size)
    let written = out.withUnsafeMutableBytes { dst in
      packed.withUnsafeBytes { src in
        compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                  src.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
      }
    }
    return written == size ? out : nil
  }
}

/// Little-endian reads with bounds checks: a damaged file gives nil, never a crash.
private struct Bytes {
  let data: Data
  init(_ data: Data) { self.data = data }

  func u16(_ at: Int) -> Int? {
    guard at >= 0, at + 2 <= data.count else { return nil }
    let i = data.startIndex + at
    return Int(data[i]) | Int(data[i + 1]) << 8
  }

  func u32(_ at: Int) -> Int? {
    guard let lo = u16(at), let hi = u16(at + 2) else { return nil }
    return lo | hi << 16
  }

  func slice(_ at: Int, _ length: Int) -> Data? {
    guard at >= 0, length >= 0, at + length <= data.count else { return nil }
    return data.subdata(in: (data.startIndex + at)..<(data.startIndex + at + length))
  }

  func string(_ at: Int, _ length: Int) -> String? {
    slice(at, length).flatMap { String(data: $0, encoding: .utf8) }
  }

  /// The end-of-central-directory record: in the last 22 bytes, or up to 64 KB before them (a comment).
  func endOfCentralDirectory() -> Int? {
    guard data.count >= 22 else { return nil }
    let lowest = max(0, data.count - 22 - 0xFFFF)
    var at = data.count - 22
    while at >= lowest {
      if u32(at) == 0x0605_4b50 { return at }
      at -= 1
    }
    return nil
  }
}
