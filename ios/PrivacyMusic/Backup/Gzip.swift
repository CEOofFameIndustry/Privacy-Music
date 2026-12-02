import Foundation

/// Minimal gzip (RFC 1952) reader: parses the header, inflates the raw DEFLATE body with the system's zlib
/// (NSData .zlib = raw RFC 1951 stream), and checks the CRC-32 and length in the trailer.
enum Gzip {
    struct FormatError: Error {}

    static func decompress(_ data: Data) throws -> Data {
        let d = [UInt8](data)
        guard d.count >= 18, d[0] == 0x1f, d[1] == 0x8b, d[2] == 8 else { throw FormatError() }
        let flags = d[3]
        var p = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard p + 2 <= d.count else { throw FormatError() }
            p += 2 + (Int(d[p]) | Int(d[p + 1]) << 8)
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 { // FNAME, FCOMMENT: zero-terminated
            while p < d.count && d[p] != 0 { p += 1 }
            p += 1
        }
        if flags & 0x02 != 0 { p += 2 } // FHCRC
        guard p <= d.count - 8 else { throw FormatError() }
        let n = d.count
        let crc = UInt32(d[n - 8]) | UInt32(d[n - 7]) << 8 | UInt32(d[n - 6]) << 16 | UInt32(d[n - 5]) << 24
        let size = UInt32(d[n - 4]) | UInt32(d[n - 3]) << 8 | UInt32(d[n - 2]) << 16 | UInt32(d[n - 1]) << 24
        let body = Data(d[p..<(n - 8)])
        let out = try (body as NSData).decompressed(using: .zlib) as Data
        guard UInt32(truncatingIfNeeded: out.count) == size, crc32(out) == crc else { throw FormatError() }
        return out
    }

    /// Builds a gzip stream (used by tests; the app itself only reads backups).
    static func compress(_ data: Data, fileName: String? = nil) throws -> Data {
        var out = Data([0x1f, 0x8b, 8, fileName == nil ? 0 : 0x08, 0, 0, 0, 0, 0, 255])
        if let fileName {
            out.append(Data(fileName.utf8))
            out.append(0)
        }
        out.append(try (data as NSData).compressed(using: .zlib) as Data)
        for value in [crc32(data), UInt32(truncatingIfNeeded: data.count)] {
            out.append(contentsOf: [UInt8(value & 0xff), UInt8(value >> 8 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 24)])
        }
        return out
    }

    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 0xff)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}
