#if canImport(SwiftUI) && canImport(Charts) && canImport(PDFKit) && !os(watchOS)
import AIDReportKit
import AIDReportUI
import AIDReportTesting
import PDFKit
import XCTest

/// Every page must show all of its content above the footer, however many notes stand over it.
@available(iOS 16.0, macOS 13.0, *)
final class PageLayoutTests: XCTestCase {
    private static let pageSizes: [(name: String, size: CGSize)] = [("A4", PDFReportExporter.a4), ("US Letter", PDFReportExporter.letter)]
    /// The bottom margin and the footer.
    private static let footerTop: CGFloat = 32 + 14
    /// Above the footer and the space over it, with 2 points for line heights PDFKit measures
    /// taller than SwiftUI does: content printed lower than this is cut off.
    private static let contentBottom: CGFloat = footerTop + 14 - 2

    @MainActor
    func testNothingIsCutOffWithEveryNoteOnThePage() throws {
        // A week opens the overview with the AGP note as well; a month has the longest legend on the
        // daily overlay; three months have the most rows in the heatmap.
        // The reader's dates and hours are longer than the report's own in some regions.
        for locale in [nil, Locale(identifier: "en_US")] {
            for days in [7, 30, 90] {
                let report = Self.reportWithEveryNote(days: days, locale: locale)
                try assertEveryNote(in: report)
                try assertNothingIsCutOff(report, "\(days) days, every note" + (locale.map { ", \($0.identifier)" } ?? ""))
            }
        }
    }

    @MainActor
    func testNothingIsCutOffWithFullData() throws {
        for days in [2, 14, 30, 90] {
            let generator = SyntheticTherapyGenerator(days: days)
            let dataset = generator.makeDataset()
            let options = ReportOptions(basalSchedule: Self.schedule(0.8, dataset), therapySettings: Self.settings, metadata: Self.metadata)
            let definition = ReportDefinition(range: .lastDays(days), sections: ReportSection.allCases)
            let report = ReportBuilder(options: options).build(definition, from: dataset, now: generator.interval.end)
            try assertNothingIsCutOff(report, "\(days) days, full data")
        }
    }

    // MARK: - Checks

    @MainActor
    private func assertNothingIsCutOff(_ report: TherapyReport, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        for (sizeName, size) in Self.pageSizes {
            let data = try PDFReportExporter.render(report, pageSize: size)
            if let directory = ProcessInfo.processInfo.environment["AIDREPORT_LAYOUT_PDF_DIRECTORY"] {
                try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name), \(sizeName).pdf"))
            }
            let document = try XCTUnwrap(PDFDocument(data: data))
            XCTAssertEqual(document.pageCount, report.renderableSections.count, file: file, line: line)
            for (index, section) in report.renderableSections.enumerated() {
                let page = try XCTUnwrap(document.page(at: index))
                XCTAssertEqual(Self.linesBelowTheContent(page), [], "\(section) runs into the footer (\(name), \(sizeName))", file: file, line: line)
                let (axis, lastLine) = Self.bottom(of: section, report)
                let text = Self.squeezed(try XCTUnwrap(page.string))
                XCTAssertEqual(axis.filter { !text.contains(Self.squeezed($0)) }, [], "\(section) lost part of its axis (\(name), \(sizeName))", file: file, line: line)
                let printed = Self.lastLine(page)
                XCTAssertEqual(lastLine.filter { !Self.squeezed(printed).contains(Self.squeezed($0)) }, [], "\(section) ends with \"\(printed)\" (\(name), \(sizeName))", file: file, line: line)
            }
        }
    }

    /// Without whitespace: PDF text breaks lines, and has plain spaces where dates have narrow ones.
    private static func squeezed(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    private static func lines(_ page: PDFPage) -> [(text: String, bounds: CGRect)] {
        let everything = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
        return (everything?.selectionsByLine() ?? []).map { ($0.string ?? "", $0.bounds(for: page)) }
            .filter { $0.bounds.maxY > footerTop }
    }

    /// Lines printed lower than the content may reach. PDFKit leaves out text that is cut off
    /// whole, so this finds lines cut through and `bottom(of:_:)` those that are gone.
    private static func linesBelowTheContent(_ page: PDFPage) -> [String] {
        lines(page).filter { $0.bounds.minY < contentBottom }.map(\.text)
    }

    /// Everything printed on the lowest line above the footer, which PDFKit may return in pieces.
    private static func lastLine(_ page: PDFPage) -> String {
        let lines = Self.lines(page)
        let lowest = lines.map(\.bounds.midY).min() ?? 0
        return lines.filter { $0.bounds.midY < lowest + 4 }.map(\.text).joined(separator: " ")
    }

    /// Labels on the horizontal axis of the section's chart, and what its last line says: the
    /// chart's legend, or the sentence the section ends with.
    private static func bottom(of section: ReportSection, _ report: TherapyReport) -> (axis: [String], lastLine: [String]) {
        let f = ReportFormatter(report: report)
        let hours = [0, 12, 21].map { f.timeOfDay(minute: $0 * 60) }
        let bands = ["Very low", "Low", "In range", "High", "Very high"]
        var dayAxis = Date.FormatStyle(date: .omitted, time: .omitted, calendar: report.dayCalendar, timeZone: report.source.timeZone).month(.abbreviated)
        if let locale = report.locale { dayAxis = dayAxis.locale(locale) }
        // Well before the last day, which may start a month no label on the axis names.
        let month = report.interval.end.addingTimeInterval(-report.interval.duration / 10).formatted(dayAxis)
        switch section {
        case .overview: return (hours + ["5–95%", "25–75%", "Median"], ["Automatic boluses count as bolus."])
        case .glucoseDistribution: return (["Night", "00–06", "Evening", "18–24"], bands)
        case .glucoseDailyOverlay:
            // Over 31 days there is no legend and the hours come last.
            let legend = report.dailyTraces.count <= 31 ? report.dailyTraces.last.map { [f.shortDay($0.day)] } : nil
            return (hours, legend ?? hours)
        case .glucosePercentileByDay: return ([month], [month])
        case .glucoseDistributionByDay: return ([month], bands)
        case .glucoseHeatmapByDay:
            let lowCoverage = !report.dailyGlucoseHeatmap().lowCoverageDays.isEmpty
            return (["No data"], [lowCoverage ? "Under 50% CGM coverage that day." : "how many days fell in it."])
        case .carbsTotals: return ([month], ["Carbs", "Fat", "Protein"])
        case .insulinTotalDailyDose: return ([month], ["Basal", "Bolus"])
        case .therapySettings: return ([], ["Changes during the period are not shown."])
        case .insulinBolusDistribution: return ([month], ["Manual", "Automatic", "External"])
        case .dataQuality: return (["Notes"], [])
        }
    }

    /// Guards the scenario: each section carries all the notes it can.
    private func assertEveryNote(in report: TherapyReport, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNotNil(report.lowCoverageWarning, file: file, line: line)
        XCTAssertTrue(report.isFirstDayPartial && report.isLastDayPartial, file: file, line: line)
        XCTAssertNotNil(report.insulinDaysNote, file: file, line: line)
        XCTAssertNotNil(report.carbDaysNote, file: file, line: line)
        let schedule = try XCTUnwrap(report.basalScheduleNote, file: file, line: line)
        XCTAssertTrue(schedule.contains("changed during the period") && schedule.contains("not known"), file: file, line: line)
        XCTAssertEqual(report.notes(for: .insulinTotalDailyDose).count, 4, file: file, line: line)
        XCTAssertEqual(report.notes(for: .glucoseHeatmapByDay).count, 2, file: file, line: line)
        XCTAssertEqual(report.notes(for: .carbsTotals).count, 2, file: file, line: line)
        XCTAssertGreaterThan(report.summary.insulin.externalBolusUnits, 0, file: file, line: line)
        XCTAssertGreaterThan(report.summary.carbs.fatProteinEquivalentGrams, 0, file: file, line: line)
    }

    // MARK: - Reports

    private static let metadata = ReportMetadata(
        patientName: "Alex Example", appName: "Trio", appVersion: "0.6.0", buildDate: "2026-01-01", cgm: "Dexcom G7", pump: "Omnipod DASH", device: "iPhone 16",
        settings: [.init("Dosing Mode", "Closed Loop"), .init("SMB", "On"), .init("UAM", "On"), .init("Dynamic ISF", "Off")]
    )

    /// As many settings as Trio prints, the most of the apps.
    private static let settings: TherapySettingsSnapshot = {
        var settings = PDFReportExporterTests.sampleSettings
        settings.groups = [
            .init("Limits", [.init("Max IOB", "6 U"), .init("Max COB", "120 g"), .init("Max Basal", "3.00 U/h"), .init("Max Bolus", "10 U")]),
            .init("Insulin Model", [.init("Insulin Curve", "Rapid-Acting"), .init("Insulin Peak Time", "75 min"), .init("Duration of Insulin Action", "10 h")]),
            .init("SMB", [.init("Enable SMB Always", "On"), .init("Enable SMB With COB", "On"), .init("Enable SMB With Temptarget", "On"),
                          .init("Enable SMB After Carbs", "On"), .init("Enable SMB With High BG", "On"), .init("Max SMB Basal Minutes", "30 min"),
                          .init("Max UAM SMB Basal Minutes", "30 min"), .init("SMB Interval", "3 min")]),
            .init("Algorithm", [.init("Dosing Mode", "Closed Loop"), .init("Enable UAM", "On"), .init("Dynamic ISF", "Off"),
                                .init("Adjustment Factor", "0.8"), .init("Autosens", "0.7–1.2")]),
        ]
        return settings
    }()

    private static func schedule(_ rate: Double, _ dataset: TherapyDataset) -> BasalSchedule {
        BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: rate), .init(startOffset: 6.0 * 3600, ratePerHour: rate + 0.1)], timeZone: dataset.source.timeZone)!
    }

    /// A rolling report, mid-afternoon to mid-afternoon, whose data starts halfway through: what an
    /// app installed during the period gives. The basal schedule changed and is not known from the
    /// start, and there are external boluses and fat/protein equivalents, so the pages show all the
    /// numbers they can as well as all the notes.
    private static func reportWithEveryNote(days: Int, locale: Locale?) -> TherapyReport {
        let generator = SyntheticTherapyGenerator(days: days + 1)
        let interval = DateInterval(start: generator.interval.start.addingTimeInterval(14 * 3600 + 53 * 60), duration: Double(days) * 86400)
        let dataStart = interval.start.addingTimeInterval(Double(days - days / 2) * 86400)
        var dataset = generator.makeDataset(app: .trio).restricted(to: DateInterval(start: dataStart, end: interval.end))
        dataset.interval = interval
        let evening = dataStart.addingTimeInterval(6 * 3600)
        dataset.insulin.append(.bolus(at: evening, units: 2, isExternal: true, sourceID: "external"))
        dataset.carbs.append(CarbIntake(date: evening, grams: 15, isFatProteinEquivalent: true, sourceID: "fpu"))

        let options = ReportOptions(
            basalScheduleHistory: BasalScheduleHistory(entries: [
                .init(start: dataStart, schedule: schedule(0.7, dataset)),
                .init(start: dataStart.addingTimeInterval(86400), schedule: schedule(0.8, dataset)),
            ]),
            therapySettings: settings,
            metadata: metadata,
            locale: locale
        )
        let definition = ReportDefinition(range: .lastDays(days), sections: ReportSection.allCases)
        return ReportBuilder(options: options).build(definition, from: dataset, now: interval.end)
    }
}
#endif
