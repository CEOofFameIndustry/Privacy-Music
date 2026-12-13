import XCTest
@testable import PrivacyMusic

final class TransportPolicyTests: XCTestCase {
    func testRetryAfterIsPerOriginAndDoesNotShrink() async throws {
        let now = Date(timeIntervalSince1970: 0)
        let limits = Net.Cooldowns()
        await limits.record("test", header: "Thu, 01 Jan 1970 00:01:00 GMT", now: now)
        await limits.record("test", header: "5", now: now)
        try await limits.check("other", now: now)
        do {
            try await limits.check("test", now: now.addingTimeInterval(59))
            XCTFail("cooldown ignored")
        } catch let error as Net.HTTPError { XCTAssertEqual(error.code, 429) }
        try await limits.check("test", now: now.addingTimeInterval(60))
    }

    func testRedirectRebuildsGETAndRejectsPost() throws {
        var original = URLRequest(url: URL(string: "https://a.googlevideo.com/file")!)
        original.setValue("test", forHTTPHeaderField: "Authorization")
        original.setValue("bytes=0-9", forHTTPHeaderField: "Range")
        var proposed = original
        proposed.url = URL(string: "https://b.googlevideo.com/file")
        let safe = try XCTUnwrap(Net.redirect(from: original, to: proposed))
        XCTAssertNil(safe.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(safe.value(forHTTPHeaderField: "Range"), "bytes=0-9")
        original.httpMethod = "POST"
        XCTAssertNil(Net.redirect(from: original, to: proposed))
        original.httpMethod = "GET"
        for target in ["http://a.googlevideo.com", "https://a.googlevideo.com.fake.com",
                       "https://i.ytimg.com", "https://user@a.googlevideo.com", "https://a.googlevideo.com:8443"] {
            proposed.url = URL(string: target)
            XCTAssertNil(Net.redirect(from: original, to: proposed))
        }
    }

    func testRangesMustProgressToOneStableTotal() throws {
        XCTAssertEqual(try Downloads.checkedTotal(status: 206, range: "bytes 2-3/4", count: 2, offset: 2, previous: 4), 4)
        for range in ["bytes 0-1/4", "bytes 2-4/4", "bytes 2-3/5", "bytes 2-3/*", ""] {
            XCTAssertThrowsError(try Downloads.checkedTotal(status: 206, range: range, count: 2, offset: 2, previous: 4))
        }
        XCTAssertThrowsError(try Downloads.checkedTotal(status: 200, range: nil, count: 0, offset: 0, previous: nil))
        XCTAssertThrowsError(try Downloads.checkedTotal(status: 200, range: nil, count: 2, offset: 2, previous: 4))
        XCTAssertFalse(Downloads.validID("../bad_file"))
        XCTAssertTrue(Downloads.validID("aB_0123-456"))
    }
}
