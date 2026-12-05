import AIDReportKit
import XCTest

/// What the numbers are weighed by: glucose by time rather than by reading, per-day averages by
/// the days that have data.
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

    // MARK: - Per-day averages rest on the days with data

    func testAveragesAreNotDilutedByDaysWithoutData() {
        // A 30-day report from an app that has 10 days of data: 20 U of bolus and 200 g of carbs
        // a day, on a 1 U/h basal schedule. The true total daily dose is 44 U.
        let interval = DateInterval(start: t0, duration: 30 * day)
        let dataStart = t0 + 20 * day
        let glucose = readings([Double](repeating: 120, count: 10 * 288), start: dataStart)
        let boluses = (0 ..< 10).map { InsulinDose.bolus(at: dataStart + Double($0) * day + hour, units: 20) }
        let carbs = (0 ..< 10).map { CarbIntake(date: dataStart + Double($0) * day + hour, grams: 200) }
        let schedule = BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 1)], timeZone: utc)!
        let report = ReportBuilder(options: ReportOptions(basalSchedule: schedule))
            .build(.standard, from: dataset(interval, glucose: glucose, insulin: boluses, carbs: carbs), now: interval.end)

        let insulin = report.summary.insulin
        XCTAssertEqual(insulin.days, 30, accuracy: 1e-9)
        XCTAssertEqual(insulin.daysWithData, 10, accuracy: 1e-9)
        XCTAssertTrue(insulin.hasDaysWithoutData)
        // Basal is filled from the first record to the last (23:55 on the last day).
        let basal = 240 - 5.0 / 60
        XCTAssertEqual(insulin.averageDailyDose, (200 + basal) / 10, accuracy: 1e-9)
        XCTAssertEqual(insulin.averageDailyBolus, 20, accuracy: 1e-9)
        XCTAssertEqual(insulin.averageDailyProgrammedBasal ?? 0, basal / 10, accuracy: 1e-9)
        XCTAssertEqual(report.summary.carbs.daysWithData, 10, accuracy: 1e-9)
        XCTAssertEqual(report.summary.carbs.averageDailyGrams, 200, accuracy: 1e-9)

        // The report says what the averages rest on, and that glucose covers a third of the period.
        XCTAssertEqual(report.insulinDaysNote, "Insulin per day is averaged over the days with insulin records: 10 of 30 days in the period.")
        XCTAssertEqual(report.carbDaysNote, "Carbs, fat and protein per day are averaged over the days with entries: 10 of 30 days in the period.")
        let f = ReportFormatter(report: report)
        XCTAssertEqual(report.overviewMetrics(f).insulin[0].detail, "Over 10 of 30 days")
        XCTAssertEqual(report.summary.glucose?.coverage ?? 0, 1.0 / 3, accuracy: 1e-9)
        XCTAssertTrue(report.hasLowGlucoseCoverage)
    }

    func testCarbsLoggedOnTwoOfFourteenDays() {
        let interval = DateInterval(start: t0, duration: 14 * day)
        let carbs = [CarbIntake(date: t0 + 3 * day + 8 * hour, grams: 60), CarbIntake(date: t0 + 3 * day + 18 * hour, grams: 90),
                     CarbIntake(date: t0 + 9 * day + 12 * hour, grams: 50)]
        let glucose = readings([Double](repeating: 120, count: 14 * 288))
        let report = ReportBuilder().build(.standard, from: dataset(interval, glucose: glucose, carbs: carbs), now: interval.end)
        let stats = report.summary.carbs
        XCTAssertEqual(stats.daysWithData, 2, accuracy: 1e-9)
        XCTAssertEqual(stats.averageDailyGrams, 100, accuracy: 1e-9) // 200 g over the two days logged, not over fourteen
        XCTAssertEqual(stats.averageDailyEntryCount, 1.5, accuracy: 1e-9)
        XCTAssertEqual(report.notes(for: .carbsTotals), [ReportNote(.note, "Carbs, fat and protein per day are averaged over the days with entries: 2 of 14 days in the period.")])
        XCTAssertTrue(MarkdownReportRenderer().render(report).contains("**Note:** Carbs, fat and protein per day are averaged over the days with entries: 2 of 14 days"))
        // A day's own numbers are that day's totals.
        XCTAssertEqual(report.daily[3].carbs.totalGrams, 150, accuracy: 1e-9)
        XCTAssertEqual(report.daily[4].carbs.averageDailyGrams, 0, accuracy: 1e-9)
    }

    func testFullPeriodsCarryNoDaysNote() {
        let interval = DateInterval(start: t0, duration: 3 * day)
        let boluses = (0 ..< 3).map { InsulinDose.bolus(at: t0 + Double($0) * day + hour, units: 10) }
        let carbs = (0 ..< 3).map { CarbIntake(date: t0 + Double($0) * day + hour, grams: 100) }
        let report = ReportBuilder().build(.standard, from: dataset(interval, insulin: boluses, carbs: carbs), now: interval.end)
        XCTAssertEqual(report.summary.insulin.averageDailyDose, 10, accuracy: 1e-9)
        XCTAssertNil(report.insulinDaysNote)
        XCTAssertNil(report.carbDaysNote)
        XCTAssertNil(report.overviewMetrics(ReportFormatter(report: report)).insulin[0].detail)
    }

    // MARK: - CGM coverage

    func testLowCoverageIsWarnedAboutOnEveryGlucosePage() {
        // Sensor glucose for the first half of the day only.
        let report = ReportBuilder().build(
            ReportDefinition(range: .custom(oneDay), sections: ReportSection.allCases),
            from: dataset(glucose: readings([Double](repeating: 120, count: 144))), now: t0 + day
        )
        let warning = "CGM coverage is 50% of the period, below the 70% needed for reliable statistics. The glucose numbers may not represent the whole period."
        XCTAssertEqual(report.lowCoverageWarning, warning)
        for section in ReportSection.allCases {
            let expected = section == .overview || section == .dataQuality || section.category == .glucose
            XCTAssertEqual(report.notes(for: section).contains(ReportNote(.warning, warning)), expected, "\(section)")
        }
        let f = ReportFormatter(report: report)
        XCTAssertEqual(report.overviewCoverage(f)?.value, "50%")
        XCTAssertEqual(report.overviewCoverage(f)?.detail, "below the 70% minimum")
        let markdown = MarkdownReportRenderer().render(report)
        XCTAssertTrue(markdown.contains("**Warning:** \(warning)"))
        XCTAssertTrue(markdown.contains("| CGM coverage | 50% (below the 70% minimum) |"))
    }

    func testEnoughCoverageCarriesNoWarning() {
        // 70% is enough: 202 of 288 slots is 70.1%.
        let report = ReportBuilder().build(.standard, from: dataset(glucose: readings([Double](repeating: 120, count: 202))), now: t0 + day)
        XCTAssertFalse(report.hasLowGlucoseCoverage)
        XCTAssertNil(report.lowCoverageWarning)
        XCTAssertNil(report.overviewCoverage(ReportFormatter(report: report))?.detail)
        // The minimum is the one validation is configured with.
        var options = ReportOptions()
        options.validation.minimumGlucoseCoverage = 0.9
        XCTAssertTrue(ReportBuilder(options: options).build(.standard, from: dataset(glucose: readings([Double](repeating: 120, count: 202))), now: t0 + day).hasLowGlucoseCoverage)
    }
}
