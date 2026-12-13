import CryptoKit
import Foundation
import Security

/// Reversible first step only. No delete or update of either copy during migration.
enum LinkKey {
    enum Failure: Error, Equatable {
        case invalidKey, conflict, unavailable, accessDenied, status(OSStatus)
    }

    static func verify(_ legacy: Data, read: () throws -> Data?, add: (Data) throws -> Void) throws -> Data {
        guard (try? P256.KeyAgreement.PrivateKey(rawRepresentation: legacy)) != nil else { throw Failure.invalidKey }
        if let existing = try read() {
            guard existing == legacy else { throw Failure.conflict }
            return existing
        }
        try add(legacy)
        guard let stored = try read(), stored == legacy else { throw Failure.conflict }
        return stored
    }

    private static func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecInteractionNotAllowed, errSecNotAvailable: throw Failure.unavailable
        case errSecMissingEntitlement, errSecAuthFailed: throw Failure.accessDenied
        default: throw Failure.status(status)
        }
    }

    static func migrate(_ legacy: Data, account: String) throws -> Data {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.github.ceooffameindustry.privacymusic.link",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
        return try verify(legacy, read: {
            var query = base
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &result)
            if status == errSecItemNotFound { return nil }
            try check(status)
            guard let key = result as? Data else { throw Failure.invalidKey }
            return key
        }, add: { key in
            var item = base
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            item[kSecValueData as String] = key
            let status = SecItemAdd(item as CFDictionary, nil)
            if status != errSecDuplicateItem { try check(status) }
        })
    }
}
