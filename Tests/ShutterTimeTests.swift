import XCTest
import ImageIO
@testable import SalahBuddy

/// 2026-11-29: a post is judged at the SHUTTER, not at "Use Photo".
final class ShutterTimeTests: XCTestCase {

    private func meta(_ stamp: String, offset: String? = nil) -> [String: Any] {
        var exif: [String: Any] = [kCGImagePropertyExifDateTimeOriginal as String: stamp]
        if let offset { exif[kCGImagePropertyExifOffsetTimeOriginal as String] = offset }
        return [kCGImagePropertyExifDictionary as String: exif]
    }

    /// 16:55:00 -08:00 as a Date.
    private let shutter = ISO8601DateFormatter().date(from: "2026-11-29T16:55:00-08:00")!

    func testUsesShutterTimeWithOffset() {
        let realNow = shutter.addingTimeInterval(15 * 60)   // "Use Photo" 15 min later
        let got = ShutterTime.capturedAt(metadata: meta("2026:11:29 16:55:00", offset: "-08:00"),
                                         realNow: realNow, appNow: realNow)
        XCTAssertEqual(got, shutter)
    }

    func testCarriesElapsedOntoATimeTravelledClock() {
        let realNow = shutter.addingTimeInterval(600)
        let appNow = realNow.addingTimeInterval(-5 * 3600)
        let got = ShutterTime.capturedAt(metadata: meta("2026:11:29 16:55:00", offset: "-08:00"),
                                         realNow: realNow, appNow: appNow)
        XCTAssertEqual(got, appNow.addingTimeInterval(-600))
    }

    func testNoOffsetReadsAsLocalTime() {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.timeZone = .current
        let local = f.date(from: "2026:11:29 16:55:00")!
        XCTAssertEqual(ShutterTime.exifDate(meta("2026:11:29 16:55:00")), local)
    }

    func testFallsBackToNowWhenMissingFutureOrStale() {
        let now = shutter
        XCTAssertEqual(ShutterTime.capturedAt(metadata: nil, realNow: now, appNow: now), now)
        XCTAssertEqual(ShutterTime.capturedAt(metadata: meta("garbage"), realNow: now, appNow: now), now)
        let early = now.addingTimeInterval(-60)                  // stamp in the future
        XCTAssertEqual(ShutterTime.capturedAt(metadata: meta("2026:11:29 16:55:00", offset: "-08:00"),
                                              realNow: early, appNow: early), early)
        let later = now.addingTimeInterval(2 * 24 * 3600)        // two days old
        XCTAssertEqual(ShutterTime.capturedAt(metadata: meta("2026:11:29 16:55:00", offset: "-08:00"),
                                              realNow: later, appNow: later), later)
    }
}
