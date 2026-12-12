import Foundation

/// User-supplied timed text belongs to one track and profile. Never send it to a service.
struct PhonePlayerLRC {
    let file: URL

    init(trackID: String, directory: URL = PhoneProfile.currentDirectory) {
        // Base64 disallows path components after replacing its one path separator.
        let key = Data(trackID.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        file = directory.appendingPathComponent("Lyrics", isDirectory: true).appendingPathComponent(key + ".lrc")
    }

    static func decode(_ data: Data) throws -> PhoneLyrics {
        let unicode = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard data.count <= 256 * 1024, let text = String(data: data, encoding: unicode ? .utf16 : .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let rows = text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard rows.count <= 5000, rows.allSatisfy({ $0.utf8.count <= 4096 }),
              let lines = PhoneLyrics.stamped(rows) else { throw CocoaError(.fileReadCorruptFile) }
        return PhoneLyrics(lines: lines, source: "LRC")
    }

    func load() async throws -> PhoneLyrics? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try Self.decode(Data(contentsOf: file))
    }

    func store(from url: URL) async throws -> PhoneLyrics {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 256 * 1024 + 1) ?? Data()
        let result = try Self.decode(data)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Storage.write(data, to: file)
        return result
    }
}
