import XCTest
@testable import PrivacyMusic

/// PMBACKUP1 compatibility with the Android writer (Backup.kt create()) and the desktop reader (backup.rs open()).
/// The fixture comes from scripts/make_backup_fixture.py and was checked to open with the desktop's own open().
final class BackupTests: XCTestCase {
    private func fixture(_ name: String, _ ext: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: BackupTests.self).url(forResource: name, withExtension: ext, subdirectory: "Fixtures"),
                                "missing Fixtures/\(name).\(ext) in the test bundle")
        return try Data(contentsOf: url)
    }

    private func fixtureKey() throws -> String {
        try XCTUnwrap(String(data: fixture("sample.key", "txt"), encoding: .utf8))
    }

    /// Same vector as desktop/src/backup.rs key_roundtrip: raw[i] = i*37+11, written lower-case with dashes.
    func testKeyTextMatchesPhoneAndDesktop() throws {
        let raw = Data((0..<32).map { UInt8(truncatingIfNeeded: $0 * 37 + 11) })
        let text = Backup.formatKey(raw)
        XCTAssertEqual(text.filter { $0 != "-" }.count, 52)
        XCTAssertEqual(text, try fixtureKey().trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(try Backup.parseKey(text.lowercased()), raw)
        XCTAssertEqual(try Backup.parseKey(text.replacingOccurrences(of: "-", with: " ")), raw)
    }

    func testDecryptsDesktopFormatFixture() throws {
        let key = try Backup.parseKey(try fixtureKey())
        let (_, payload) = try Backup.open(try fixture("sample", "pmbackup"), key: key)
        XCTAssertEqual(payload["format"] as? Int, 1)

        let summary = RestoreSummary(payload: payload)
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("sample.expected", "json")) as? [String: Int])
        XCTAssertEqual(summary.songs, expected["songs"])
        XCTAssertEqual(summary.liked, expected["liked"])
        XCTAssertEqual(summary.playlists, expected["playlists"])
        XCTAssertEqual(summary.saved, expected["saved"])
        XCTAssertEqual(summary.history, expected["history"])
        XCTAssertEqual(summary.plays, expected["plays"])
        XCTAssertEqual(summary.searches, expected["searches"])
        XCTAssertEqual(summary.settings, expected["settings"])
        XCTAssertEqual(summary.phoneFiles, expected["phoneFiles"])
        XCTAssertEqual(summary.playlistNames, ["Дорога", "Focus"])
        XCTAssertEqual(summary.language, "en")
    }

    func testWrongKeyIsReported() throws {
        let wrong = Data(repeating: 7, count: 32)
        XCTAssertThrowsError(try Backup.decrypt(try fixture("sample", "pmbackup"), key: wrong)) {
            XCTAssertEqual($0 as? BackupError, .wrongKeyOrDamaged)
        }
    }

    func testDamagedFileIsReported() throws {
        var bytes = try fixture("sample", "pmbackup")
        bytes[bytes.count - 1] ^= 0x01
        let key = try Backup.parseKey(try fixtureKey())
        XCTAssertThrowsError(try Backup.decrypt(bytes, key: key)) {
            XCTAssertEqual($0 as? BackupError, .wrongKeyOrDamaged)
        }
    }

    func testOtherFilesAreNotBackups() {
        XCTAssertThrowsError(try Backup.decrypt(Data("hello, this is not a backup at all".utf8), key: Data(count: 32))) {
            XCTAssertEqual($0 as? BackupError, .notABackup)
        }
    }

    func testShortKeyIsReported() {
        XCTAssertThrowsError(try Backup.parseKey("ABCD-EFGH")) {
            XCTAssertEqual($0 as? BackupError, .badKeyLength(8))
        }
    }

    func testGzipReaderHandlesHeaderFieldsAndChecksCRC() throws {
        let text = Data(String(repeating: "Privacy Music ", count: 200).utf8)
        let named = try Gzip.compress(text, fileName: "payload.json")
        XCTAssertEqual(try Gzip.decompress(named), text)

        var corrupt = named
        corrupt[corrupt.count - 6] ^= 0xFF // inside the CRC-32
        XCTAssertThrowsError(try Gzip.decompress(corrupt))
    }
}

final class I18nTests: XCTestCase {
    /// The pre-build script must have copied the catalogue into the app bundle.
    func testTranslationsAreBundled() {
        XCTAssertEqual(I18n.table("en")["Медіатека"], "Library")
        XCTAssertEqual(I18n.table("de")["Черга"], "Warteschlange")
        XCTAssertEqual(I18n.languages.count, 11)
    }
}

extension BackupTests {
    @MainActor
    func testAndroidPreviewMergesWithoutReplacingLocalEditsOrImportingActivity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        let key = try Backup.parseKey(fixtureKey())
        let plan = try BackupImport.preview(file: fixture("sample", "pmbackup"), key: key)
        XCTAssertEqual(plan.liked.map(\.id), ["aaaaaaaaaa3", "aaaaaaaaaa1"])
        XCTAssertEqual(plan.playlists.map(\.name), ["Дорога", "Focus"])
        XCTAssertEqual(plan.playlists.first?.songs.map(\.id), ["aaaaaaaaaa1", "aaaaaaaaaa3"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        let local = Song(id: "localChoice", title: "Keep")
        music.setLiked(local, true)
        try music.restore(plan)
        let id = try XCTUnwrap(plan.playlists.first?.id)
        music.edit(id) { $0.name = "Renamed"; $0.songs = [local] }
        try music.restore(plan)
        try music.restore(plan)
        let saved = MusicLibrary(directory: directory)
        XCTAssertEqual(saved.liked.count, 3)
        XCTAssertEqual(saved.playlists.count, 2)
        XCTAssertEqual(saved.playlist(id)?.name, "Renamed")
        XCTAssertEqual(saved.playlist(id)?.songs.map(\.id), ["localChoice", "aaaaaaaaaa1", "aaaaaaaaaa3"])
        XCTAssertTrue(saved.plays.isEmpty && saved.songs.isEmpty && saved.searches.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["music.json"])
    }

    @MainActor
    func testBothExportModesRoundTripOnlyTheLibrary() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let music = MusicLibrary(directory: directory)
        let song = Song(id: "aaaaaaaaaa1", title: "Public title")
        music.setLiked(song, true)
        _ = music.createPlaylist("Mix", songs: [song, Song(id: "bbbbbbbbbb2", title: "Other", isVideo: true)])
        _ = music.startPlay(Song(id: "private", title: "Hidden"))
        let snapshot = BackupLibrary(music)
        let clear = try Backup.export(snapshot, protection: .plain)
        XCTAssertEqual(try BackupImport.preview(file: clear), snapshot)
        let key = Backup.recoveryKey()
        let file = try Backup.export(snapshot, protection: .encrypted(key))
        XCTAssertNil(file.range(of: Data(song.title.utf8)))
        XCTAssertNotEqual(file, try Backup.export(snapshot, protection: .encrypted(key)))
        XCTAssertEqual(try BackupImport.preview(file: file, key: key), snapshot)
        XCTAssertThrowsError(try BackupImport.preview(file: file))
        XCTAssertThrowsError(try BackupImport.preview(file: clear, key: key))
        for data in [clear, try Backup.decrypt(file, key: key)] {
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? JSONObj)
            let tables = try XCTUnwrap(payload["library"] as? JSONObj)
            XCTAssertEqual(Set(tables.keys), ["songs", "playlists", "playlist_songs"])
            XCTAssertNil(data.range(of: Data("Hidden".utf8)))
            XCTAssertEqual(tables.a("songs").count, 2)
        }
    }
}
