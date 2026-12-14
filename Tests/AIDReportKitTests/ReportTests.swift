import AIDReportKit
import AIDReportTesting
import XCTest

final class ReportTests: XCTestCase {
    private let generator = SyntheticTherapyGenerator(days: 14)

    private func makeReport(_ definition: ReportDefinition = ReportDefinition(name: "Clinic visit", range: .twoWeeks, sections: ReportSection.allCases)) async throws -> TherapyReport {
        try await AIDReport.generate(
            definition,
            from: StaticTherapyDataSource(generator.makeDataset()),
            options: ReportOptions(metadata: ReportMetadata(appName: "Trio", cgm: "Dexcom G7", settings: [.init("SMB", "On")])),
            now: generator.interval.end
        )
    }

    func testPipelineProducesSummaryDailyAndAGP() async throws {
        let report = try await makeReport()
        let glucose = try XCTUnwrap(report.summary.glucose)
        XCTAssertGreaterThan(glucose.readingCount, 3500)
        XCTAssertGreaterThan(glucose.coverage, 0.95)
        XCTAssertEqual(report.daily.count, 14)
        XCTAssertEqual(report.agp.buckets.count, 24)
        XCTAssertEqual(report.summary.carbs.entryCount, 42)
        XCTAssertGreaterThan(report.summary.insulin.averageDailyDose, 10)
        XCTAssertFalse(report.validation.hasErrors)
        XCTAssertEqual(report.title, "AID Therapy Report") // the preset is named "Clinic visit"; that name is not printed
    }

    func testInsulinPageSaysWhatDeliveredBasalCounts() async throws {
        let report = try await makeReport()
        let note = try XCTUnwrap(report.deliveredBasalNote)
        XCTAssertTrue(note.contains("Automatic boluses (SMBs) count as bolus"))
        XCTAssertTrue(report.notes(for: .insulinTotalDailyDose).contains(ReportNote(.note, note)))
        XCTAssertFalse(report.notes(for: .overview).contains(ReportNote(.note, note))) // printed under the insulin numbers there

        let noInsulin = ReportBuilder().build(.standard, from: dataset(glucose: readings(Array(repeating: 110, count: 288))), now: t0 + day)
        XCTAssertNil(noInsulin.deliveredBasalNote)
        XCTAssertNil(noInsulin.deliveredBasalShortNote)
        XCTAssertEqual(report.deliveredBasalShortNote, "Delivered basal is scheduled and temp basal. Automatic boluses count as bolus.")
    }

    func testShortReportsNoteThatAnAGPIsReadOverTwoWeeks() async throws {
        let twoWeeks = try await makeReport()
        XCTAssertNil(twoWeeks.shortAGPNote)
        let week = try await makeReport(ReportDefinition(range: .week, sections: [.overview]))
        let note = try XCTUnwrap(week.shortAGPNote)
        XCTAssertEqual(note, "An AGP is usually read over 14 days or more. This report covers less.")
        XCTAssertEqual(week.notes(for: .overview), [ReportNote(.note, note)])
        XCTAssertTrue(MarkdownReportRenderer().render(week).contains("Ambulatory glucose profile: percentiles of sensor glucose by time of day"))
        XCTAssertFalse(week.notes(for: .glucoseDistribution).contains(ReportNote(.note, note)))
    }

    /// From noon on day 0 to noon on day 5: days 0 and 5 are partial, days 1 to 4 whole.
    private let noonToNoon = DateInterval(start: t0 + 12 * hour, end: t0 + 5 * day + 12 * hour)

    func testMedianCarbsRestOnWholeDaysWithEntries() {
        let carbs = [
            CarbIntake(date: t0 + 20 * hour, grams: 500), // partial first day
            CarbIntake(date: t0 + day + 8 * hour, grams: 60), CarbIntake(date: t0 + day + 12 * hour, grams: 40),
            // day 2: nothing logged
            CarbIntake(date: t0 + 3 * day + 8 * hour, grams: 150),
            CarbIntake(date: t0 + 4 * day + 8 * hour, grams: 400),
            CarbIntake(date: t0 + 5 * day + 8 * hour, grams: 10), // partial last day
        ]
        let report = ReportBuilder().build(.standard, from: dataset(noonToNoon, carbs: carbs), now: noonToNoon.end)
        XCTAssertEqual(report.wholeDays.map(\.day), [1, 2, 3, 4].map { t0 + Double($0) * day })
        XCTAssertEqual(report.medianDailyCarbs, DailyMedian(value: 150, days: 3))
        XCTAssertTrue(MarkdownReportRenderer().render(report).contains("Median 150 g per day over 3 whole days with entries."))

        let none = ReportBuilder().build(.standard, from: dataset(noonToNoon), now: noonToNoon.end)
        XCTAssertNil(none.medianDailyCarbs)
    }

    func testMedianDailyDoseRestsOnWholeDaysWithInsulin() {
        let insulin: [InsulinDose] = [
            .bolus(at: t0 + 20 * hour, units: 50), // partial first day
            .bolus(at: t0 + day + 8 * hour, units: 6), .bolus(at: t0 + day + 12 * hour, units: 4),
            // day 2: no insulin records
            .bolus(at: t0 + 3 * day + 8 * hour, units: 20),
            .bolus(at: t0 + 4 * day + 8 * hour, units: 30),
            .bolus(at: t0 + 5 * day + 8 * hour, units: 5), // partial last day
        ]
        let report = ReportBuilder().build(.standard, from: dataset(noonToNoon, insulin: insulin), now: noonToNoon.end)
        XCTAssertEqual(report.medianDailyDose, DailyMedian(value: 20, days: 3))
        XCTAssertTrue(MarkdownReportRenderer().render(report).contains("Median 20.0 U per day over 3 whole days."))
    }

    func testBolusKindsAsSharesOfTotalDailyDose() {
        let insulin: [InsulinDose] = [
            .basal(start: t0, end: t0 + day, ratePerHour: 0.5), // 12 U
            .bolus(at: t0 + 8 * hour, units: 4),
            .bolus(at: t0 + 9 * hour, units: 2, isAutomatic: true),
            .bolus(at: t0 + 12 * hour, units: 2, isExternal: true),
        ]
        let report = ReportBuilder().build(.standard, from: dataset(insulin: insulin), now: t0 + day)
        let f = ReportFormatter(report: report)
        XCTAssertEqual(report.shareOfTotalDailyDose(report.summary.insulin.manualBolusUnits, f), "20% of total daily dose")
        XCTAssertEqual(report.deliveredBasalDetails(f).first, "60% of total daily dose")
        let markdown = MarkdownReportRenderer().render(report)
        XCTAssertTrue(markdown.contains("Manual bolus 4.0 U per day (20%), automatic bolus 2.0 U per day (10%), as shares of total daily dose."))
        XCTAssertTrue(markdown.contains("External bolus 2.0 U per day (10% of total daily dose)."))

        let empty = ReportBuilder().build(.standard, from: dataset(), now: t0 + day)
        XCTAssertNil(empty.shareOfTotalDailyDose(1, ReportFormatter(report: empty)))
    }

    func testDatesAndTimesFollowTheReadersLocale() async throws {
        // Without a locale, as always: ISO dates and a 24-hour clock.
        let plain = ReportFormatter(unit: .mgdL, timeZone: utc)
        XCTAssertEqual(plain.dateTime(t0 + 15 * hour + minutes(5)), "2026-01-01 15:05")
        XCTAssertEqual(plain.day(t0), "2026-01-01")
        XCTAssertEqual(plain.timeOfDay(minute: 390), "06:30")
        XCTAssertEqual(plain.hour(15), "15:00")

        // Swedish: dates as ISO, 24-hour clock.
        let swedish = ReportFormatter(unit: .mgdL, timeZone: utc, locale: Locale(identifier: "sv_SE"))
        XCTAssertEqual(swedish.dateTime(t0 + 15 * hour + minutes(5)), "2026-01-01 15:05")
        XCTAssertEqual(swedish.timeOfDay(minute: 390), "06:30")
        XCTAssertEqual(swedish.hour(15), "15:00")

        // US English: month first, 12-hour clock with AM and PM.
        func spaced(_ text: String) -> String { text.replacingOccurrences(of: "\u{202F}", with: " ") }
        let american = ReportFormatter(unit: .mgdL, timeZone: utc, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(american.day(t0), "1/1/2026")
        XCTAssertEqual(spaced(american.dateTime(t0 + 15 * hour + minutes(5))), "1/1/2026, 3:05 PM")
        XCTAssertEqual(spaced(american.timeOfDay(minute: 390)), "6:30 AM")
        XCTAssertEqual(spaced(american.hour(15)), "3 PM")
        XCTAssertEqual(spaced(american.hour(0)), "12 AM")

        // The locale travels with the report from the host's options.
        let report = try await AIDReport.generate(
            .standard, from: StaticTherapyDataSource(generator.makeDataset()),
            options: ReportOptions(locale: Locale(identifier: "en_US")), now: generator.interval.end
        )
        XCTAssertEqual(report.locale, Locale(identifier: "en_US"))
        XCTAssertEqual(ReportFormatter(report: report).day(t0), "1/1/2026")
        let decoded = try JSONReportRenderer().decode(JSONReportRenderer().render(report))
        XCTAssertEqual(decoded.locale, Locale(identifier: "en_US"))
    }

    func testMedianOfAnEvenCount() {
        XCTAssertEqual(DailyMedian.of([4, 1, 3, 2]), DailyMedian(value: 2.5, days: 4))
        XCTAssertNil(DailyMedian.of([]))
    }

    func testByDaySectionsAreDroppedForSingleDayReports() {
        let definition = ReportDefinition(range: .day, sections: [.overview, .glucoseDistributionByDay, .glucosePercentileByDay, .dataQuality])
        let interval = ReportRange.day.resolve(now: t0 + day)
        XCTAssertEqual(definition.unsupportedSections(for: interval), [.glucoseDistributionByDay, .glucosePercentileByDay])
    }

    func testBasalScheduleSuppressesCoverageWarning() throws {
        let raw = dataset(glucose: readings(Array(repeating: 110, count: 288)), insulin: [.bolus(at: t0 + hour, units: 3)])
        let withoutSchedule = ReportBuilder().build(.standard, from: raw, now: t0 + day)
        XCTAssertFalse(withoutSchedule.validation.issues(withCode: .insulinLowBasalCoverage).isEmpty)

        let schedule = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 1)], timeZone: utc))
        let withSchedule = ReportBuilder(options: ReportOptions(basalSchedule: schedule)).build(.standard, from: raw, now: t0 + day)
        XCTAssertTrue(withSchedule.validation.issues(withCode: .insulinLowBasalCoverage).isEmpty)
        // Filled from the first to the last record (00:00–23:55), not past the data.
        XCTAssertEqual(withSchedule.summary.insulin.basalUnits, 287.0 * 5 / 60, accuracy: 1e-6)
    }

    func testMarkdownHasSectionsInDefinitionOrder() async throws {
        let sections: [ReportSection] = [.carbsTotals, .overview, .glucoseDailyOverlay]
        let report = try await makeReport(ReportDefinition(name: "", range: .twoWeeks, sections: sections))
        let markdown = MarkdownReportRenderer().render(report)
        let positions = sections.map { try? XCTUnwrap(markdown.range(of: "## \($0.title)")).lowerBound }
        XCTAssertEqual(positions.compactMap { $0 }.count, 3)
        XCTAssertEqual(positions.compactMap { $0 }, positions.compactMap { $0 }.sorted())
        XCTAssertTrue(markdown.hasPrefix("# AID Therapy Report\n"))
        XCTAssertTrue(markdown.contains("**CGM:** Dexcom G7"))
    }

    func testJSONRoundTrip() async throws {
        let report = try await makeReport()
        let renderer = JSONReportRenderer()
        let decoded = try renderer.decode(renderer.render(report))
        XCTAssertEqual(decoded.summary.carbs, report.summary.carbs)
        XCTAssertEqual(decoded.daily.count, report.daily.count)
        XCTAssertEqual(decoded.definition, report.definition)
        XCTAssertEqual(decoded.schemaVersion, TherapyReport.currentSchemaVersion)
    }

    func testDailyCSV() async throws {
        let report = try await makeReport()
        let lines = CSVExporter().daily(report).split(separator: "\n")
        XCTAssertEqual(lines.count, 15)
        XCTAssertTrue(lines[0].hasPrefix("date,readings,mean_mgdl"))
        XCTAssertTrue(lines[1].hasPrefix("2026-01-01,"))
    }

    func testDisplayUnitOnlyAffectsRendering() async throws {
        var data = generator.makeDataset()
        data.source.displayUnit = .mmolL
        let report = ReportBuilder().build(.standard, from: data, now: generator.interval.end)
        XCTAssertGreaterThan(try XCTUnwrap(report.summary.glucose).mean, 50) // still mg/dL internally
        XCTAssertTrue(MarkdownReportRenderer().render(report).contains("mmol/L"))
    }

    func testSyntheticGeneratorIsDeterministic() {
        XCTAssertEqual(SyntheticTherapyGenerator(seed: 7, days: 3).makeDataset(), SyntheticTherapyGenerator(seed: 7, days: 3).makeDataset())
        XCTAssertNotEqual(SyntheticTherapyGenerator(seed: 7, days: 3).makeDataset(), SyntheticTherapyGenerator(seed: 8, days: 3).makeDataset())
    }
}

final class PresetStoreTests: XCTestCase {
    func testUpsertDeleteAndOrdering() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("presets.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = JSONFileReportPresetStore(url: url)
        XCTAssertEqual(try store.presets(), [])

        var older = ReportPreset(name: "Monthly", definition: ReportDefinition(range: .month), createdAt: t0)
        let newer = ReportPreset(name: "Endo visit", definition: ReportDefinition(range: .threeMonths, sections: [.overview, .glucoseDailyOverlay]), createdAt: t0 + day)
        try store.upsert(older)
        try store.upsert(newer)
        XCTAssertEqual(try store.presets().map(\.name), ["Endo visit", "Monthly"])

        older.name = "Monthly review"
        try store.upsert(older)
        XCTAssertEqual(try store.presets().map(\.name), ["Endo visit", "Monthly review"])

        try store.delete(id: newer.id)
        XCTAssertEqual(try store.presets().map(\.name), ["Monthly review"])
        XCTAssertEqual(try store.presets().first?.definition.range, .month)
    }
}

final class ConformanceTests: XCTestCase {
    func testSyntheticSourceConforms() async throws {
        let generator = SyntheticTherapyGenerator(days: 3)
        let failures = try await AdapterConformance.check(
            StaticTherapyDataSource(generator.makeDataset()),
            interval: generator.interval,
            now: generator.interval.end
        )
        XCTAssertEqual(failures, [])
    }

    func testBrokenAdapterIsCaught() {
        let broken = dataset(
            glucose: readings([5.4, 6.0, 7.1]) + readings([6.2], start: t0 + hour).map { GlucoseReading(date: $0.date, mgdL: $0.mgdL, sourceID: "g0") },
            insulin: [
                .basal(start: t0, end: t0 + minutes(30), ratePerHour: 1),
                .basal(start: t0 + minutes(5), end: t0 + minutes(35), ratePerHour: 1),
            ]
        )
        let checks = Set(AdapterConformance.check(broken, now: t0 + day).map(\.check))
        XCTAssertTrue(checks.contains("ids.unique"))
        XCTAssertTrue(checks.contains("insulin.basalOverlap"))
        XCTAssertTrue(checks.contains("validation.glucose.likelyMmolL"))
    }

    func testRangePresetsWithinAHostsHistory() {
        // Loop's stores keep 7 days: a month would average 7 days of insulin over 30.
        XCTAssertEqual(ReportRange.presets(within: 7 * day), [.day, .week])
        XCTAssertEqual(ReportRange.presets(within: 14 * day), [.day, .week, .twoWeeks])
        XCTAssertEqual(ReportRange.presets(within: 90 * day), ReportRange.presets)
        XCTAssertEqual(ReportRange.presets(within: hour), [])
    }

    func testPresetsNamingARemovedSectionStillLoad() throws {
        // Saved before the AGP pages (glucosePercentileByTime, later ambulatoryGlucoseProfile) were removed.
        let json = #"{"name": "Endo visit", "range": {"lastDays": {"_0": 90}}, "sections": ["overview", "glucosePercentileByTime", "ambulatoryGlucoseProfile", "glucoseDistribution"]}"#
        let definition = try JSONDecoder().decode(ReportDefinition.self, from: Data(json.utf8))
        XCTAssertEqual(definition.name, "Endo visit")
        XCTAssertEqual(definition.range, .threeMonths)
        XCTAssertEqual(definition.sections, [.overview, .glucoseDistribution])
        // And what it writes reads back the same.
        XCTAssertEqual(try JSONDecoder().decode(ReportDefinition.self, from: JSONEncoder().encode(definition)), definition)
    }

    func testSettingsAreCarriedWithTheBasalSchedule() async throws {
        let basal = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 0.8), .init(startOffset: 12 * hour, ratePerHour: 1.025)], timeZone: utc))
        let settings = TherapySettingsSnapshot(
            carbRatios: [.init(startOffset: 0, value: 10), .init(startOffset: 11 * hour, value: 7.5)],
            insulinSensitivities: [.init(startOffset: 0, value: 45)],
            targets: [.init(startOffset: 0, low: 100, high: 110)],
            groups: [.init("Limits", [.init("Max IOB", "6 U")]), .init("Empty", [])]
        )
        let definition = ReportDefinition(range: .lastDays(2), sections: [.insulinTotalDailyDose, .therapySettings])
        let dataset = SyntheticTherapyGenerator(days: 2).makeDataset()
        let report = ReportBuilder(options: ReportOptions(basalSchedule: basal, therapySettings: settings)).build(definition, from: dataset, now: dataset.interval.end)

        XCTAssertEqual(report.settings?.basalSchedule, basal, "the report's basal schedule is printed with the other settings")
        XCTAssertEqual(report.settings?.groups.map(\.title), ["Limits"], "empty groups are dropped")
        let schedules = report.insulinSchedules(ReportFormatter(report: report))
        XCTAssertEqual(schedules.map(\.kind), [.basalRate, .carbRatio, .insulinSensitivity])
        XCTAssertEqual(schedules[0].range, "0.80–1.025", "printed next to the bar")
        XCTAssertEqual(schedules[0].rows.map(\.startOffset), [0, 12 * hour])
        XCTAssertNil(schedules[2].range, "one value has no range")
        let markdown = MarkdownReportRenderer().render(report)
        for expected in ["## Insulin", "**Basal rates (U/h)** · 21.9 U per day", "| 12:00 | 1.025 |", "| 00:00 | 0.80 |",
                         "**Carb ratios (g/U)**", "| 11:00 | 7.5 |", "| 00:00 | 10 |", "**Insulin sensitivity (mg/dL per U)**", "| 00:00 | 45 |",
                         "## Settings", "**Glucose targets (mg/dL)**", "| 00:00 | 100–110 |", "**Limits**", "| Max IOB | 6 U |",
                         TherapyReport.settingsNote] {
            XCTAssertTrue(markdown.contains(expected), "Markdown is missing: \(expected)")
        }

        // Every schedule is on the Settings page, none on the Insulin page.
        XCTAssertEqual(report.settingsSchedules(ReportFormatter(report: report)).map(\.kind), [.basalRate, .carbRatio, .insulinSensitivity, .target])
        let insulinPage = try XCTUnwrap(markdown.range(of: "## Insulin")), settingsPage = try XCTUnwrap(markdown.range(of: "## Settings"))
        XCTAssertFalse(markdown[insulinPage.upperBound ..< settingsPage.lowerBound].contains("Basal rates"))

        // A basal schedule alone still makes the Settings page; without any settings it says so.
        let basalOnly = ReportBuilder(options: ReportOptions(basalSchedule: basal)).build(definition, from: dataset, now: dataset.interval.end)
        XCTAssertEqual(basalOnly.settingsSchedules(ReportFormatter(report: basalOnly)).count, 1)
        XCTAssertFalse(MarkdownReportRenderer().render(basalOnly).contains("The app supplied no settings."))
        let none = ReportBuilder().build(definition, from: dataset, now: dataset.interval.end)
        XCTAssertNil(none.settings)
        XCTAssertTrue(MarkdownReportRenderer().render(none).contains("The app supplied no settings."))
    }

    func testSettingsInMmol() throws {
        let settings = TherapySettingsSnapshot(insulinSensitivities: [.init(startOffset: 0, value: 45)], targets: [.init(startOffset: 0, low: 99, high: 99)])
        let synthetic = SyntheticTherapyGenerator(days: 1).makeDataset()
        let dataset = TherapyDataset(interval: synthetic.interval, source: DataSourceInfo(app: .synthetic, displayUnit: .mmolL, timeZone: utc),
                                     glucose: synthetic.glucose, insulin: synthetic.insulin, carbs: synthetic.carbs)
        let report = ReportBuilder(options: ReportOptions(therapySettings: settings)).build(ReportDefinition(range: .day, sections: [.therapySettings]), from: dataset, now: dataset.interval.end)
        let f = ReportFormatter(report: report)
        XCTAssertEqual(report.insulinSchedules(f).first?.title, "Insulin sensitivity (mmol/L per U)")
        XCTAssertEqual(report.insulinSchedules(f).first?.rows.first?.value, "2.5")
        XCTAssertEqual(report.targetSchedule(f)?.rows.first?.value, "5.5", "a single target prints once")
    }
}
