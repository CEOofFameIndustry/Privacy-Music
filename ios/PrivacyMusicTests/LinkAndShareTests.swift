import CryptoKit
import XCTest
@testable import PrivacyMusic

/// The pieces of the computer link that must match the phone and the computer bit for bit, and the shared playlist formats.
final class LinkAndShareTests: XCTestCase {
    func testLinkKeyReadbackAndConflicts() throws {
        let original = P256.KeyAgreement.PrivateKey().rawRepresentation
        var saved: Data?
        var writes = 0
        for _ in 0..<2 {
            let key = try LinkKey.verify(original, read: { saved }, add: { saved = $0; writes += 1 })
            XCTAssertEqual(key, original)
        }
        XCTAssertEqual(writes, 1)
        XCTAssertThrowsError(try LinkKey.verify(original, read: { Data() }, add: { _ in XCTFail() }))
        XCTAssertThrowsError(try LinkKey.verify(original, read: { throw LinkKey.Failure.unavailable }, add: { _ in XCTFail() }))
        XCTAssertThrowsError(try LinkKey.verify(original, read: { nil }, add: { _ in }))
        XCTAssertThrowsError(try LinkKey.verify(Data(), read: { nil }, add: { _ in XCTFail() }))
    }

    private func hex(_ s: String) -> Data {
        var d = Data(); var i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2); d.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return d
    }

    /// RFC 5869, test case 1 (the same HKDF as LinkProtocol.kt and link.rs).
    func testHKDFMatchesRFC5869() {
        let okm = Session.hkdf(hex("000102030405060708090a0b0c"), Data(repeating: 0x0b, count: 22), info: hex("f0f1f2f3f4f5f6f7f8f9"), 42)
        XCTAssertEqual(okm, hex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865"))
    }

    /// Both sides of an ECDH get the same 32-byte secret, from the 65-byte keys the protocol sends.
    func testECDHWithSEC1Keys() throws {
        let a = P256.KeyAgreement.PrivateKey(), b = P256.KeyAgreement.PrivateKey()
        XCTAssertEqual(a.publicKey.x963Representation.count, 65)
        let s1 = try Session.dh(a, b.publicKey.x963Representation)
        let s2 = try Session.dh(b, a.publicKey.x963Representation)
        XCTAssertEqual(s1, s2)
        XCTAssertEqual(s1.count, 32)
    }

    func testShareLinkRoundTrip() throws {
        let songs = [Song(id: "dQw4w9WgXcQ", title: "A"), Song(id: "file:/x", title: "B"), Song(id: "9bZkp7q19f0", title: "C")]
        let url = try XCTUnwrap(PlaylistShare.link(name: "Мій мікс & друзі", songs: songs))
        let parsed = try XCTUnwrap(PlaylistShare.parseLink("look: " + url.absoluteString + " !"))
        XCTAssertEqual(parsed.name, "Мій мікс & друзі")
        XCTAssertEqual(parsed.ids, ["dQw4w9WgXcQ", "9bZkp7q19f0"])
    }

    func testShareFileRoundTripAndPhoneFormat() throws {
        let s = Song(id: "dQw4w9WgXcQ", title: "Never", artists: [NameRef(name: "Rick", id: "UC1")], album: NameRef(name: "Album", id: "MPRE1"), duration: 213, thumbnail: "https://lh3.googleusercontent.com/x")
        let data = PlaylistShare.fileData(name: "N", description: "D", songs: [s])
        let back = try XCTUnwrap(PlaylistShare.parseFile(data))
        XCTAssertEqual(back.name, "N"); XCTAssertEqual(back.description, "D")
        XCTAssertEqual(back.songs, [s])
        // The phone writes artists as {"n", "i"} and -1 for an unknown length.
        let phone = #"{"pm":"playlist","v":1,"name":"P","songs":[{"id":"9bZkp7q19f0","title":"G","artists":[{"n":"PSY"}],"duration":-1}]}"#
        let p = try XCTUnwrap(PlaylistShare.parseFile(Data(phone.utf8)))
        XCTAssertEqual(p.songs.first?.artists.first?.name, "PSY"); XCTAssertNil(p.songs.first?.duration)
        XCTAssertNil(PlaylistShare.parseFile(Data(#"{"x":1}"#.utf8)))
    }

    func testAdWaitReadsSkipPointOrLength() {
        let answer: JSONObj = ["adPlacements": [["adPlacementRenderer": ["renderer": ["instreamVideoAdRenderer": ["skipOffsetMilliseconds": 5000]]]]],
                               "adSlots": [["x": ["instreamVideoAdRenderer": ["playerVars": "length_seconds=6&foo=1"]]]]]
        XCTAssertEqual(StreamResolver.adWait(answer), 6, accuracy: 0.001)
    }
}
