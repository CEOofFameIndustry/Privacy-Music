import CryptoKit
import Foundation
import Security

/// One device-only key, separate from the user's portable backup recovery keys.
private enum StatsKey {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "io.github.ceooffameindustry.privacymusic.stats",
        kSecAttrAccount as String: "statistics-v1",
        kSecAttrSynchronizable as String: false
    ]

    static func read(create: Bool) throws -> SymmetricKey {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        // A locked Keychain, missing key for an existing file or damaged entry must never cause rotation.
        guard status == errSecItemNotFound, create else { throw StatsVault.Failure.unavailable }
        var new = query
        new[kSecValueData as String] = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(new as CFDictionary, nil)
        guard added == errSecSuccess || added == errSecDuplicateItem else { throw StatsVault.Failure.unavailable }
        return try read(create: false)
    }
}

/// Private per-profile storage. Only ciphertext is ever handed to the filesystem.
final class StatsVault {
    enum Failure: Error { case unavailable }
    struct Contents: Codable, Equatable {
        var plays: [PlayRecord] = []
        var songs: [String: Song] = [:]
        var searches: [String] = []
    }

    private let folder: URL
    private let profile: String
    let file: URL
    private let key: (Bool) throws -> SymmetricKey
    private var revision: SHA256.Digest?

    init(directory: URL, key: @escaping (Bool) throws -> SymmetricKey = StatsKey.read) {
        // App container paths change on upgrade. Only the profile folder name is stable.
        profile = directory.lastPathComponent
        folder = directory.appendingPathComponent("Private", isDirectory: true)
        file = folder.appendingPathComponent("statistics.v1")
        self.key = key
    }

    private func prepare() throws {
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
    }

    static func readIfPresent(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    func load() throws -> Contents? {
        guard let bytes = try Self.readIfPresent(file) else { return nil }
        let data = try open(bytes, name: file.lastPathComponent)
        let contents = try JSONDecoder().decode(Contents.self, from: data)
        revision = SHA256.hash(data: bytes)
        return contents
    }

    func save(_ contents: Contents) throws {
        try prepare()
        // Never replace an unreadable file, or one changed by another instance of the profile.
        let previous = try Self.readIfPresent(file)
        guard previous.map({ SHA256.hash(data: $0) }) == revision else { throw Failure.unavailable }
        let data = try JSONEncoder().encode(contents)
        let secret = try key(previous == nil)
        if let previous {
            _ = try decrypt(previous, name: file.lastPathComponent, using: secret)
        }
        let bytes = try seal(data, name: file.lastPathComponent, using: secret)
        try Storage.write(bytes, to: file)
        revision = SHA256.hash(data: bytes)
    }

    /// Preserve pre-0.5 recovery data (including the legacy decrypted Android import) privately.
    func protectArchive(_ source: URL, as recoveryName: String? = nil) throws {
        guard let data = try Self.readIfPresent(source) else { return }
        try prepare()
        let name = (recoveryName ?? source.lastPathComponent) + ".sealed"
        let destination = folder.appendingPathComponent(name)
        if try Self.readIfPresent(destination) == nil {
            let secret = try key(Self.readIfPresent(file) == nil)
            let bytes = try seal(data, name: name, using: secret)
            try Storage.write(bytes, to: destination)
        }
        guard try open(Data(contentsOf: destination), name: name) == data else { throw Failure.unavailable }
        try FileManager.default.removeItem(at: source)
    }

    func open(_ data: Data, name: String) throws -> Data {
        try decrypt(data, name: name, using: key(false))
    }

    private func decrypt(_ data: Data, name: String, using secret: SymmetricKey) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: secret, authenticating: Data((profile + "/" + name).utf8))
    }

    private func seal(_ data: Data, name: String, using secret: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(data, using: secret, authenticating: Data((profile + "/" + name).utf8))
        guard let bytes = box.combined else { throw Failure.unavailable }
        return bytes
    }
}
