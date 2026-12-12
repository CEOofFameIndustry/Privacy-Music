import XCTest
@testable import PrivacyMusic

final class ListeningStoriesTests: XCTestCase {
    @MainActor
    func testAgeUsesDistinctKnownYearsAndHoursUseSelectedPeriod() throws {
        let cal = Calendar(identifier: .gregorian)
        let date = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 4, day: 7, hour: 15)))
        let now = Int64(date.timeIntervalSince1970 * 1000)
        let songs = [
            "a": Song(id: "a", title: "A", year: 2010),
            "b": Song(id: "b", title: "B (2021)"),
            "c": Song(id: "c", title: "C", album: NameRef(name: "Mix [2019]")),
            "d": Song(id: "d", title: "1989", year: 3000)
        ]
        var plays = ["a", "a", "b", "d"].map { PlayRecord(song: $0, at: now, ms: 60_000) }
        plays.append(PlayRecord(song: "c", at: now - 2 * 86_400_000, ms: 30_000))
        let day = StatsView.calc(plays: plays, songs: songs, days: 1, now: now)
        XCTAssertNil(day.listeningAge)
        XCTAssertEqual(day.hours[15], 240_000)
        XCTAssertEqual(day.weekdays[cal.component(.weekday, from: date) - 1], 240_000)
        let three = StatsView.calc(plays: plays, songs: songs, days: 3, now: now)
        XCTAssertEqual(three.datedSongs, 3)
        XCTAssertEqual(three.listeningAge, 23)
    }
}
