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
