import XCTest
@testable import SalahBuddy

/// 2026-11-29: the Live Activity's last fifteen minutes — apricot from 15:00
/// left, terracotta from 5:00 — and the stale dates that make it re-render
/// exactly then.
final class ClosingStageTests: XCTestCase {

    private let ends = Date(timeIntervalSince1970: 1_800_010_000)
    private var opens: Date { ends.addingTimeInterval(-2 * 3600) }

    func testStages() {
        XCTAssertNil(ClosingStage.at(ends.addingTimeInterval(-16 * 60), endsAt: ends))
        XCTAssertEqual(ClosingStage.at(ends.addingTimeInterval(-15 * 60), endsAt: ends), .warning)
        XCTAssertEqual(ClosingStage.at(ends.addingTimeInterval(-6 * 60), endsAt: ends), .warning)
        XCTAssertEqual(ClosingStage.at(ends.addingTimeInterval(-5 * 60), endsAt: ends), .urgent)
        XCTAssertEqual(ClosingStage.at(ends.addingTimeInterval(-1), endsAt: ends), .urgent)
        XCTAssertNil(ClosingStage.at(ends, endsAt: ends), "closed is not a stage")
    }

    func testMarks() {
        XCTAssertEqual(ClosingStage.nextMark(after: opens, endsAt: ends), ends.addingTimeInterval(-15 * 60))
        XCTAssertEqual(ClosingStage.nextMark(after: ends.addingTimeInterval(-10 * 60), endsAt: ends),
                       ends.addingTimeInterval(-5 * 60))
        XCTAssertNil(ClosingStage.nextMark(after: ends.addingTimeInterval(-60), endsAt: ends))
    }

    /// The stale date is whichever comes first: the next XP drop or the next mark.
    func testStaleDateTakesTheEarlierMoment() {
        // Early in the window: the first quarter's end (30 min in) comes first.
        XCTAssertEqual(LiveActivityPlanner.staleDate(after: opens.addingTimeInterval(60), opensAt: opens, endsAt: ends),
                       opens.addingTimeInterval(30 * 60))
        // Last quarter (window ends in 20 min): the 15:00 mark, not the end.
        XCTAssertEqual(LiveActivityPlanner.staleDate(after: ends.addingTimeInterval(-20 * 60), opensAt: opens, endsAt: ends),
                       ends.addingTimeInterval(-15 * 60))
        // Inside the warning: the 5:00 mark.
        XCTAssertEqual(LiveActivityPlanner.staleDate(after: ends.addingTimeInterval(-10 * 60), opensAt: opens, endsAt: ends),
                       ends.addingTimeInterval(-5 * 60))
        // Inside the last five: the end.
        XCTAssertEqual(LiveActivityPlanner.staleDate(after: ends.addingTimeInterval(-2 * 60), opensAt: opens, endsAt: ends),
                       ends)
    }
}
