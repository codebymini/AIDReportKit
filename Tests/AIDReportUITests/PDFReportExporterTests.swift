#if canImport(SwiftUI) && canImport(Charts) && !os(watchOS)
import AIDReportKit
import AIDReportUI
import AIDReportTesting
import CoreGraphics
#if canImport(PDFKit)
import PDFKit
#endif
import SwiftUI
import XCTest

@available(iOS 16.0, macOS 13.0, *)
final class PDFReportExporterTests: XCTestCase {
    /// Settings like Trio's, for the sample report's Insulin and Settings pages.
    static let sampleSettings = TherapySettingsSnapshot(
        carbRatios: [.init(startOffset: 0, value: 10), .init(startOffset: 6.0 * 3600, value: 8), .init(startOffset: 11.0 * 3600, value: 10), .init(startOffset: 17.0 * 3600, value: 9)],
        insulinSensitivities: [.init(startOffset: 0, value: 50), .init(startOffset: 6.0 * 3600, value: 45), .init(startOffset: 22.0 * 3600, value: 55)],
        targets: [.init(startOffset: 0, low: 100, high: 100), .init(startOffset: 7.0 * 3600, low: 105, high: 105)],
        groups: [
            .init("Limits", [.init("Max IOB", "6 U"), .init("Max basal", "3 U/h"), .init("Max bolus", "10 U"), .init("Max COB", "120 g")]),
            .init("Insulin model", [.init("Curve", "Rapid-acting"), .init("Duration of insulin action", "10 h"), .init("Peak", "75 min")]),
            .init("Algorithm", [.init("Dosing mode", "Closed Loop"), .init("SMB", "On"), .init("UAM", "On"), .init("Dynamic ISF", "Off"),
                                .init("Max SMB basal minutes", "30 min"), .init("Autosens", "0.7–1.2")]),
        ]
    )

    @MainActor
    func testRendersOnePagePerRenderableSection() throws {
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("Requires iOS 16 / macOS 13") }

        let generator = SyntheticTherapyGenerator(days: 14)
        let dataset = generator.makeDataset()
        let options = ReportOptions(
            // The schedule the synthetic loop adjusts, so the overview can compare programmed and delivered basal.
            // Five rates averaging the generator's 0.8 U/h (19.15 U a day), so the schedule bar has parts to show.
            basalSchedule: BasalSchedule(entries: [
                .init(startOffset: 0, ratePerHour: 0.7), .init(startOffset: 4.0 * 3600, ratePerHour: 0.9), .init(startOffset: 9.0 * 3600, ratePerHour: 0.8),
                .init(startOffset: 15.0 * 3600, ratePerHour: 0.75), .init(startOffset: 21.0 * 3600, ratePerHour: 0.85),
            ], timeZone: dataset.source.timeZone),
            therapySettings: Self.sampleSettings,
            metadata: ReportMetadata(
                appName: "Trio", appVersion: "0.6.0", cgm: "Dexcom G7", pump: "Omnipod DASH", device: "iPhone 16",
                settings: [.init("Closed loop", "On"), .init("SMB", "On"), .init("Dynamic ISF", "Off")]
            )
        )
        // The pages the export sheet preselects; every page is rendered in the end-to-end tests.
        let definition = ReportDefinition(name: "Endo visit", range: .twoWeeks, sections: ReportDefinition.defaultSections)
        let report = ReportBuilder(options: options).build(definition, from: dataset, now: generator.interval.end)
        XCTAssertNotNil(report.summary.insulin.programmedBasalUnits)

        let data = try PDFReportExporter.render(report)
        let document = try XCTUnwrap(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init))
        XCTAssertEqual(document.numberOfPages, report.renderableSections.count)

        let page = try XCTUnwrap(document.page(at: 1))
        XCTAssertEqual(page.getBoxRect(.mediaBox).size.width, PDFReportExporter.a4.width, accuracy: 0.5)

        // Set AIDREPORT_PDF_OUTPUT=/path/sample.pdf to inspect the rendering.
        if let output = ProcessInfo.processInfo.environment["AIDREPORT_PDF_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: output))
        }
        // And AIDREPORT_ALL_PAGES_PDF_OUTPUT for the same report with the optional pages switched on too.
        if let output = ProcessInfo.processInfo.environment["AIDREPORT_ALL_PAGES_PDF_OUTPUT"] {
            let everything = ReportDefinition(name: definition.name, range: definition.range, sections: ReportSection.allCases)
            let full = ReportBuilder(options: options).build(everything, from: dataset, now: generator.interval.end)
            try PDFReportExporter.render(full).write(to: URL(fileURLWithPath: output))
        }
    }

    /// Content taller than the sheet is cut above the footer: the disclaimer and the page number stay
    /// on the page, above its bottom margin, wherever the device renders the page.
    @MainActor
    func testFooterStaysOnThePageWhenTheContentRunsLong() throws {
        #if canImport(PDFKit)
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("Requires iOS 16 / macOS 13") }
        let generator = SyntheticTherapyGenerator(days: 1)
        let report = ReportBuilder().build(.standard, from: generator.makeDataset(), now: generator.interval.end)
        let page = AnyView(ReportPage(report: report, sectionTitle: "Long", categoryTitle: "Test", pageNumber: 1, pageCount: 1) {
            Color.gray.frame(height: 2000)
        })
        let data = try PDFReportExporter.render([page])
        let document = try XCTUnwrap(PDFDocument(data: data))
        let pdfPage = try XCTUnwrap(document.page(at: 0))
        let text = try XCTUnwrap(pdfPage.string) as NSString
        let range = text.range(of: "Page 1 of 1")
        XCTAssertNotEqual(range.location, NSNotFound, "page text: \(text)")
        let footer = try XCTUnwrap(pdfPage.selection(for: range))
        let bounds = footer.bounds(for: pdfPage)
        XCTAssertGreaterThan(bounds.minY, 20, "the footer should sit above the bottom margin")
        XCTAssertLessThan(bounds.maxY, pdfPage.bounds(for: .mediaBox).height)
        #endif
    }

    /// Three months is 14 week rows: the calendar, its legend and the footnote must all stay on the page.
    @MainActor
    func testHeatmapFitsThreeMonthsOnOnePage() throws {
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("Requires iOS 16 / macOS 13") }
        let utc = TimeZone(identifier: "UTC")!
        let start = Date(timeIntervalSince1970: 1_767_225_600) // Thursday 2026-01-01
        let interval = DateInterval(start: start, duration: 90 * 86400)

        // Day n averages 80 + 2n mg/dL; day 10 has no data; day 20 has only 6 hours of readings.
        var readings: [GlucoseReading] = []
        for day in 0 ..< 90 where day != 10 {
            let count = day == 20 ? 72 : 288
            for slot in 0 ..< count {
                readings.append(GlucoseReading(date: start.addingTimeInterval(Double(day) * 86400 + Double(slot) * 300), mgdL: 80 + Double(day) * 2))
            }
        }
        let dataset = TherapyDataset(interval: interval, source: DataSourceInfo(app: .trio, timeZone: utc), glucose: readings)
        let definition = ReportDefinition(range: .custom(interval), sections: [.glucoseHeatmapByDay])
        let options = ReportOptions(metadata: ReportMetadata(
            patientName: "Alex Example", appName: "Trio", appVersion: "0.6.0", cgm: "Dexcom G7", pump: "Omnipod DASH", device: "iPhone 16",
            settings: [.init("Closed loop", "On"), .init("SMB", "On"), .init("Dynamic ISF", "Off")]
        ))
        let report = ReportBuilder(options: options).build(definition, from: dataset, now: interval.end)

        let heatmap = report.dailyGlucoseHeatmap()
        XCTAssertGreaterThanOrEqual(heatmap.weeks.count, 13)
        XCTAssertEqual(heatmap.daysWithData.count, 89)
        XCTAssertEqual(heatmap.lowCoverageDays.count, 1)
        // 80–180 on days 0–50 (one of them empty), 182–250 on days 51–85, 252–258 on days 86–89.
        XCTAssertEqual(heatmap.dayCount(in: .inRange), 50)
        XCTAssertEqual(heatmap.dayCount(in: .high), 35)
        XCTAssertEqual(heatmap.dayCount(in: .veryHigh), 4)

        let data = try PDFReportExporter.render(report)
        if let output = ProcessInfo.processInfo.environment["AIDREPORT_HEATMAP_PDF_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: output))
        }
        #if canImport(PDFKit)
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 1)
        let text = try XCTUnwrap(document.page(at: 0)?.string)
        // First and last day, the flagged day, the legend, the footnote and the footer are all drawn.
        for expected in ["89 of 90", "80 mg/dL", "258 mg/dL", "120*", "In range (70–180)", "High (>180–250)", "Very high (>250)", "No data",
                         "Under 50% CGM coverage that day.", "Page 1 of 1"] {
            XCTAssertTrue(text.contains(expected), "Heatmap page is missing: \(expected)")
        }
        #endif
    }

    /// A range that starts and ends mid-day prints the partial-day warning on per-day pages only.
    @MainActor
    func testPartialDayWarningIsPrintedOnDailyPages() throws {
        guard #available(iOS 16.0, macOS 13.0, *) else { throw XCTSkip("Requires iOS 16 / macOS 13") }
        let generator = SyntheticTherapyGenerator(days: 14)
        // 14:53 on day 2 to 14:53 on day 9: a rolling week inside the generated fortnight.
        let start = generator.interval.start.addingTimeInterval(86400 + 14 * 3600 + 53 * 60)
        let interval = DateInterval(start: start, duration: 7 * 86400)
        let dataset = generator.makeDataset(app: .trio).restricted(to: interval)
        let sections: [ReportSection] = [.overview, .glucoseHeatmapByDay, .insulinTotalDailyDose, .dataQuality]
        let report = ReportBuilder().build(ReportDefinition(range: .custom(interval), sections: sections), from: dataset, now: interval.end)
        XCTAssertTrue(report.isFirstDayPartial)
        XCTAssertTrue(report.isLastDayPartial)

        let data = try PDFReportExporter.render(report)
        if let output = ProcessInfo.processInfo.environment["AIDREPORT_WARNING_PDF_OUTPUT"] {
            try data.write(to: URL(fileURLWithPath: output))
        }
        #if canImport(PDFKit)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let pages = (0 ..< document.pageCount).map { document.page(at: $0)?.string ?? "" }
        XCTAssertEqual(pages.count, 4)
        // PDF text extraction breaks lines, so compare without whitespace.
        let squeezed = pages.map { $0.filter { !$0.isWhitespace } }
        let warning = "Thefirstandlastdayarepartial:dataruns"
        XCTAssertFalse(squeezed[0].contains(warning), "overview")
        XCTAssertTrue(squeezed[1].contains(warning), "heatmap")
        XCTAssertTrue(squeezed[2].contains(warning), "total daily dose")
        XCTAssertTrue(squeezed[3].contains(warning), "data quality")
        // The data is on UTC. Whatever clock this machine keeps, the first bar is 2 January and
        // the header names the report's time zone. The label follows the machine's locale
        // ("2 Jan" or "Jan 2"), so it is formatted here the way the axis formats it.
        let axisFormat = Date.FormatStyle(date: .omitted, time: .omitted, calendar: report.dayCalendar, timeZone: report.source.timeZone)
            .day()
            .month(.abbreviated)
        let secondOfJanuary = report.dayCalendar.startOfDay(for: interval.start)
        let firstOfJanuary = secondOfJanuary.addingTimeInterval(-86400)
        XCTAssertEqual(report.dayCalendar.component(.day, from: secondOfJanuary), 2)
        XCTAssertTrue(pages[2].contains(secondOfJanuary.formatted(axisFormat)), "day axis should be labelled on the report's clock")
        XCTAssertFalse(pages[2].contains(firstOfJanuary.formatted(axisFormat)))
        XCTAssertTrue(pages[2].contains("Generated 2026-01-09 14:53 (GMT)"))
        #endif
    }

    func testDefaultFileName() {
        let generator = SyntheticTherapyGenerator(days: 1)
        let report = ReportBuilder().build(.standard, from: generator.makeDataset(app: .trio), now: generator.interval.end)
        XCTAssertEqual(PDFReportExporter.defaultFileName(for: report), "Trio-AID-Therapy-Report-20260102_000000")
    }
}
#endif
