import XCTest
@testable import PrivacyMusic

final class PortraitTests: XCTestCase {
    func testCreditWithoutArtCanUseItsVerifiedChannel() throws {
        let credit = TasteArtist(name: "KOLA", browseID: "UC1")
        let header = PageHeader(title: "Kola", thumbnail: "portrait", kind: .artist)
        let resolved = try XCTUnwrap(credit.portrait(from: header))
        XCTAssertEqual(resolved.name, "KOLA")
        XCTAssertEqual(resolved.browseID, "UC1")
        XCTAssertEqual(resolved.thumbnail, "portrait")
        XCTAssertNil(credit.portrait(from: PageHeader(title: "Other", thumbnail: "wrong", kind: .artist)))
        XCTAssertNil(credit.portrait(from: PageHeader(title: "KOLA", thumbnail: "album", kind: .album)))
    }

    func testLatePortraitCannotReplaceAnotherChannelOrMoveSelection() {
        let seed = TasteArtist(name: "KOLA")
        let known = TasteArtist(name: "KOLA", browseID: "UC1")
        let match = TasteArtist(name: "kola", browseID: "UC1", thumbnail: "portrait")
        let other = TasteArtist(name: "KOLA", browseID: "UC2", thumbnail: "wrong")
        XCTAssertEqual(seed.enriched(with: match).name, seed.name)
        XCTAssertEqual(seed.enriched(with: match).thumbnail, match.thumbnail)
        XCTAssertEqual(known.enriched(with: other), known)
        XCTAssertEqual(known.enriched(with: TasteArtist(name: "Another", browseID: "UC1")), known)
    }
}
