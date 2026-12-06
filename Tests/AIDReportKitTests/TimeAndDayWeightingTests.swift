import AIDReportKit
import XCTest

/// What the numbers are weighed by: glucose by time rather than by reading, per-day averages by
/// the days that have data, and days by the calendar of the report's time zone.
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

    // MARK: - Boundary readings

    func testBoundaryReadingsAreClassifiedInMgdL() throws {
        // The bands are cut in mg/dL at 54 / 70 / 180 / 250, whatever unit the report is shown in.
        func band(_ mgdL: Double) throws -> String {
            let tir = try XCTUnwrap(GlucoseStatistics.compute(readings([mgdL]), interval: oneDay)).timeInRanges
            let bands = [("veryLow", tir.veryLow), ("low", tir.low), ("inRange", tir.inRange), ("high", tir.high), ("veryHigh", tir.veryHigh)]
            XCTAssertEqual(bands.map(\.1).reduce(0, +), 1, accuracy: 1e-9)
            return try XCTUnwrap(bands.first { $0.1 == 1 }).0
        }
        XCTAssertEqual(try [53, 54, 69, 70, 180, 181, 250, 251].map(band),
                       ["veryLow", "low", "low", "inRange", "inRange", "high", "high", "veryHigh"])
        // At the low end a value from an mmol/L source lands on the side it prints on: 3.9 is in
        // range, 3.8 is low, 3.0 is low, 2.9 is very low. (The high end is the next test.)
        func mmol(_ value: Double) -> Double { GlucoseUnit.mmolL.toMgdL(value) }
        XCTAssertEqual(try [2.9, 3.0, 3.8, 3.9].map { try band(mmol($0)) }, ["veryLow", "low", "low", "inRange"])
    }

    func testTheUpperBoundariesAtDisplayPrecision() throws {
        // Known and deliberate: 180 mg/dL is 9.99 mmol/L, so the cut-off falls inside what prints
        // as "10.0". 181 mg/dL prints as 10.0 mmol/L and is high, and so is a reading that was
        // delivered as exactly 10.0 mmol/L (180.16 mg/dL); 13.9 mmol/L (250.4 mg/dL) is very
        // high in the same way. Changing that means classifying in the display unit, which would
        // make time in range depend on the unit shown.
        let mmolL = GlucoseUnit.mmolL
        XCTAssertEqual(mmolL.format(mgdL: 180), "10.0")
        XCTAssertEqual(mmolL.format(mgdL: 181), "10.0")
        XCTAssertEqual(mmolL.format(mgdL: 250), "13.9")
        XCTAssertEqual(mmolL.format(mgdL: 251), "13.9")
        let tir = try XCTUnwrap(GlucoseStatistics.compute(
            [GlucoseReading(date: t0, mgdL: 180), GlucoseReading(date: t0 + 300, mgdL: 181),
             GlucoseReading(date: t0 + 600, value: 10.0, unit: .mmolL), GlucoseReading(date: t0 + 900, value: 13.9, unit: .mmolL)],
            interval: oneDay
        )).timeInRanges
        XCTAssertEqual(tir.inRange, 0.25, accuracy: 1e-9)
        XCTAssertEqual(tir.high, 0.5, accuracy: 1e-9)
        XCTAssertEqual(tir.veryHigh, 0.25, accuracy: 1e-9)
        // The lower boundaries have no such overlap: 69 and 70 mg/dL print differently.
        XCTAssertEqual([mmolL.format(mgdL: 69), mmolL.format(mgdL: 70), mmolL.format(mgdL: 53), mmolL.format(mgdL: 54)], ["3.8", "3.9", "2.9", "3.0"])
    }

    func testTimeInRangeDoesNotDependOnTheDisplayUnit() throws {
        let values: [Double] = [53, 54, 69, 70, 140, 141, 180, 181, 250, 251]
        func report(_ unit: GlucoseUnit) -> TherapyReport {
            var data = dataset(glucose: readings(values))
            data.source.displayUnit = unit
            return ReportBuilder().build(.standard, from: data, now: t0 + day)
        }
        XCTAssertEqual(report(.mgdL).summary.glucose?.timeInRanges, report(.mmolL).summary.glucose?.timeInRanges)
        XCTAssertEqual(report(.mgdL).summary.glucose?.gri, report(.mmolL).summary.glucose?.gri)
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

    // MARK: - Daylight saving time

    func testDaysAre23And25HoursLongWhenTheClocksChange() throws {
        let stockholm = try XCTUnwrap(TimeZone(identifier: "Europe/Stockholm"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = stockholm
        // 1 U/h, 2 U/h from 03:00 to 06:00: 27 U on an ordinary day.
        let schedule = try XCTUnwrap(BasalSchedule(entries: [
            .init(startOffset: 0, ratePerHour: 1), .init(startOffset: 3 * hour, ratePerHour: 2), .init(startOffset: 6 * hour, ratePerHour: 1),
        ], timeZone: stockholm))
        XCTAssertEqual(schedule.dailyTotal, 27, accuracy: 1e-9)

        // (the Saturday before the change, hours in the day of the change, readings that day, basal that day)
        let changes: [(DateComponents, Double, Int, Double)] = [
            (DateComponents(year: 2026, month: 3, day: 28), 23, 276, 26), // 02:00 → 03:00: an hour at 1 U/h never happens
            (DateComponents(year: 2026, month: 10, day: 24), 25, 300, 28), // 03:00 → 02:00: an hour at 1 U/h happens twice
        ]
        for (saturday, hoursInDay, readingsInDay, basalInDay) in changes {
            let start = try XCTUnwrap(calendar.date(from: saturday))
            let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 3, to: start))
            let interval = DateInterval(start: start, end: end)
            XCTAssertEqual(interval.duration, (48 + hoursInDay) * hour)
            let count = Int(interval.duration / 300)
            let data = TherapyDataset(
                interval: interval, source: DataSourceInfo(app: .synthetic, timeZone: stockholm),
                glucose: readings([Double](repeating: 120, count: count), start: start),
                carbs: [CarbIntake(date: start + hour, grams: 30), CarbIntake(date: start + 30 * hour, grams: 30), CarbIntake(date: end - hour, grams: 30)]
            )
            let report = ReportBuilder(options: ReportOptions(basalSchedule: schedule)).build(.standard, from: data, now: end)

            // Three calendar days, each from local midnight to local midnight.
            XCTAssertEqual(report.daily.map { $0.interval.duration / hour }, [24, hoursInDay, 24])
            XCTAssertEqual(report.daily.map { calendar.component(.hour, from: $0.day) }, [0, 0, 0])
            XCTAssertEqual(report.daily.map { calendar.component(.day, from: $0.day) }, [saturday.day!, saturday.day! + 1, saturday.day! + 2])
            XCTAssertEqual(report.daily.map { $0.glucose?.readingCount ?? 0 }, [288, readingsInDay, 288])
            for day in report.daily {
                XCTAssertEqual(day.glucose?.coverage ?? 0, 1, accuracy: 1e-9, "a short or long day is still fully covered")
                XCTAssertEqual(day.carbs.totalGrams, 30, accuracy: 1e-9)
            }
            // Basal follows the wall clock: the day of the change has an hour less or more of it.
            XCTAssertEqual(report.daily[0].insulin.basalUnits, 27, accuracy: 1e-9)
            XCTAssertEqual(report.daily[1].insulin.basalUnits, basalInDay, accuracy: 1e-9)
            // Per-day averages divide by the real length of the period.
            XCTAssertEqual(report.summary.carbs.daysWithData, (48 + hoursInDay) / 24, accuracy: 1e-9)
            XCTAssertFalse(report.summary.carbs.hasDaysWithoutData)
            // By time of day: the hour that is skipped or repeated has two thirds or four thirds
            // of the slots of any other hour, and no hour is empty.
            let perHour = report.agp.buckets.map(\.readingCount)
            XCTAssertEqual(perHour[2], hoursInDay == 23 ? 24 : 48)
            XCTAssertEqual(Set(perHour.enumerated().filter { $0.offset != 2 }.map(\.element)), [36])
            XCTAssertEqual(report.dailyTraces.map(\.points.count), [288, hoursInDay == 23 ? 276 : 288, 288], "a repeated hour is drawn once")
            XCTAssertFalse(report.isFirstDayPartial)
            XCTAssertFalse(report.isLastDayPartial)
        }
    }
}
