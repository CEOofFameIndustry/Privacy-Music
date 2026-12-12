import CryptoKit
import Foundation

enum BackupError: LocalizedError, Equatable {
    case notABackup
    case badKeyLength(Int)
    case wrongKeyOrDamaged
    case badPayload

    var errorDescription: String? {
        switch self {
        case .notABackup: return T("Це не файл резервної копії Privacy Music")
        case .badKeyLength(let n): return T("Ключ має містити 52 символи (зараз {0})", n)
        case .wrongKeyOrDamaged: return T("Неправильний ключ відновлення або файл пошкоджено")
        case .badPayload: return T("Не вдалося прочитати вміст резервної копії")
        }
    }
}

/// The PMBACKUP1 format made by the Android app (Backup.kt) and read by the desktop app (backup.rs):
///
///     "PMBACKUP1" (9 bytes) | nonce (12 bytes) | AES-256-GCM ciphertext | tag (16 bytes)
///
/// with AAD = the magic, and a gzip-compressed JSON payload inside. The 256-bit key is shown to the user as
/// 52 Base32 symbols (alphabet without 0/O/1/I) in groups of 4, e.g. "ABCD-EFGH-…".
enum Backup {
    static let magic = Data("PMBACKUP1".utf8)
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    /// Parses the recovery key. Case, dashes, spaces and other separators are ignored.
    static func parseKey(_ text: String) throws -> Data {
        let values = text.uppercased().compactMap { alphabet.firstIndex(of: $0) }
        guard values.count == 52 else { throw BackupError.badKeyLength(values.count) }
        var out = Data()
        var buffer: UInt32 = 0
        var bits: UInt32 = 0
        for v in values {
            buffer = (buffer << 5) | UInt32(v)
            bits += 5
            if bits >= 8 {
                out.append(UInt8((buffer >> (bits - 8)) & 0xff))
                bits -= 8
                buffer &= (1 << bits) - 1
            }
        }
        return Data(out.prefix(32))
    }

    /// The same text form the phone shows (Backup.kt format()).
    static func formatKey(_ raw: Data) -> String {
        var symbols: [Character] = []
        var buffer: UInt32 = 0
        var bits: UInt32 = 0
        for byte in raw {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                symbols.append(alphabet[Int((buffer >> (bits - 5)) & 31)])
                bits -= 5
            }
            buffer &= (1 << bits) - 1
        }
        if bits > 0 { symbols.append(alphabet[Int((buffer << (5 - bits)) & 31)]) }
        return stride(from: 0, to: symbols.count, by: 4)
            .map { String(symbols[$0..<min($0 + 4, symbols.count)]) }
            .joined(separator: "-")
    }

    /// Decrypts a .pmbackup file and returns the decompressed JSON bytes.
    static func decrypt(_ file: Data, key: Data) throws -> Data {
        let file = Data(file) // re-base slices so indices start at 0
        let headerLength = magic.count + 12
        guard file.count >= headerLength + 16, file.prefix(magic.count) == magic else { throw BackupError.notABackup }
        let nonceBytes = file.subdata(in: magic.count..<headerLength)
        let ciphertext = file.subdata(in: headerLength..<(file.count - 16))
        let tag = file.subdata(in: (file.count - 16)..<file.count)
        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonceBytes), ciphertext: ciphertext, tag: tag)
        } catch {
            throw BackupError.notABackup
        }
        let compressed: Data
        do {
            compressed = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: magic)
        } catch {
            throw BackupError.wrongKeyOrDamaged
        }
        do {
            return try Gzip.decompress(compressed)
        } catch {
            throw BackupError.badPayload
        }
    }

    /// Decrypts and parses the payload: {"format":1,"created":…,"library":{…},"settings":{…},"covers":{…},…}.
    static func open(_ file: Data, key: Data) throws -> (json: Data, payload: [String: Any]) {
        let json = try decrypt(file, key: key)
        guard let payload = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { throw BackupError.badPayload }
        return (json, payload)
    }
}

extension Backup {
    enum Protection {
        case encrypted(Data)
        case plain
    }

    static func recoveryKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func export(_ library: BackupLibrary, protection: Protection) throws -> Data {
        let json = try library.json()
        switch protection {
        case .plain: return json
        case .encrypted(let key):
            guard key.count == 32 else { throw BackupError.wrongKeyOrDamaged }
            let box = try AES.GCM.seal(Gzip.compress(json), using: SymmetricKey(data: key), authenticating: magic)
            guard let body = box.combined else { throw BackupError.badPayload }
            return magic + body
        }
    }
}
