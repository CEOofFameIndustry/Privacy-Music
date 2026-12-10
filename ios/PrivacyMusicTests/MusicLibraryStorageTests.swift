import Foundation
import XCTest
@testable import PrivacyMusic

final class MusicLibraryStorageTests: XCTestCase {
    @MainActor
    func testPreservesDamagedLibraryBeforeSavingNewData() throws {
        try withDirectory { directory in
            let file = directory.appendingPathComponent("music.json")
            let damaged = Data("invalid library".utf8)
            try damaged.write(to: file)

            let library = MusicLibrary(directory: directory)
            let archived = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("music.broken-") }
            XCTAssertEqual(archived.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(archived.first)), damaged)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

            library.setLiked(Song(id: "fresh", title: "Fresh"), true)
            XCTAssertEqual(MusicLibrary(directory: directory).liked.map(\.id), ["fresh"])
        }
    }

    @MainActor
    func testFailedReadDoesNotReplaceTheExistingPath() throws {
        try withDirectory { directory in
            let destination = directory.appendingPathComponent("blocked", isDirectory: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("music.json")
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: destination)

            let library = MusicLibrary(directory: directory)
            library.setLiked(Song(id: "not-saved", title: "Not saved"), true)

            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), destination.path)
        }
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
