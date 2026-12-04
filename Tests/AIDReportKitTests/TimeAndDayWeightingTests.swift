import AIDReportKit
import XCTest

/// What the numbers are weighed by: glucose by time rather than by reading.
final class TimeAndDayWeightingTests: XCTestCase {
    private let oneDay = DateInterval(start: t0, duration: day)

    // MARK: - Glucose weighs time, not readings

    func testAFasterSensorDoesNotWeighMore() throws {
        // Twelve hours at 250 from a one-minute sensor, twelve at 100 from a five-minute one:
        // half the day is in range, whichever sensor measured it.
        let fast = readings([Double](repeating: 250, count: 720), every: 60)
        let slow = readings([Double](repeating: 100, count: 144), start: t0 + 12 * hour)
        let stats = try XCTUnwrap(GlucoseStatistics.compute(fast + slow, interval: oneDay))
        XCTAssertEqual(stats.timeInRanges.inRange, 0.5, accuracy: 1e-9)
        XCTAssertEqual(stats.timeInRanges.high, 0.5, accuracy: 1e-9)
        XCTAssertEqual(stats.mean, 175, accuracy: 1e-9)
        XCTAssertEqual(stats.gmi, 3.31 + 0.02392 * 175, accuracy: 1e-9)
        XCTAssertEqual(stats.percentiles.p50, 175, accuracy: 1e-9)
        XCTAssertEqual(stats.coverage, 1, accuracy: 1e-9)
        XCTAssertEqual(stats.readingCount, 864, "readings are still counted as delivered")
    }

    func testASecondUploaderDoesNotWeighMore() throws {
        // A second uploader delivers the high half of the day again, a minute later and 3 mg/dL
        // off: too different to be removed as duplicates, and still the same twelve hours.
        let first = readings([Double](repeating: 250, count: 144) + [Double](repeating: 100, count: 144))
        let second = (0 ..< 144).map { GlucoseReading(date: t0 + Double($0) * 300 + 60, mgdL: 253, sourceID: "second\($0)") }
        let report = ReportBuilder().build(.standard, from: dataset(glucose: first + second), now: t0 + day)
        XCTAssertTrue(report.validation.issues(withCode: .glucoseDuplicate).isEmpty)
        let stats = try XCTUnwrap(report.summary.glucose)
        XCTAssertEqual(stats.timeInRanges.inRange, 0.5, accuracy: 1e-9)
        XCTAssertEqual(stats.mean, (251.5 + 100) / 2, accuracy: 1e-9) // each slot is the mean of what fell in it
        // The same holds by time of day and by part of the day.
        XCTAssertEqual(report.agp.buckets[0].readingCount, 12, "an hour is twelve five-minute slots")
        XCTAssertEqual(report.dayPeriods.map(\.readingCount), [72, 72, 72, 72])
    }

    func testSlotsAverageWhatFallsInThem() {
        let slots = GlucoseSlots.slots([
            GlucoseReading(date: t0, mgdL: 100), GlucoseReading(date: t0 + 60, mgdL: 110), GlucoseReading(date: t0 + 299, mgdL: 120),
            GlucoseReading(date: t0 + 300, mgdL: 200),
            GlucoseReading(date: t0 + 30, mgdL: 400, kind: .fingerstick), // not sensor glucose
        ])
        XCTAssertEqual(slots.map(\.date), [t0, t0 + 300])
        XCTAssertEqual(slots.map(\.mgdL), [110, 200])
    }
}
