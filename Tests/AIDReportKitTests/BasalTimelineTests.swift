@testable import AIDReportKit
import XCTest

final class BasalTimelineTests: XCTestCase {
    func testSupersededTempBasalIsEndedWhenTheNextStarts() {
        let first = InsulinDose.basal(start: t0, end: t0 + minutes(30), ratePerHour: 2)
        let second = InsulinDose.basal(start: t0 + minutes(5), end: t0 + minutes(35), ratePerHour: 0.5)
        let result = BasalTimeline.truncatingOverlaps([second, first])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].end, t0 + minutes(5))
        XCTAssertEqual(result[0].units, 2 * 5 / 60, accuracy: 1e-9)
        XCTAssertEqual(result[1], second)
    }

    func testBolusesAreNotTruncated() {
        let temp = InsulinDose.basal(start: t0, end: t0 + minutes(30), ratePerHour: 1)
        let bolus = InsulinDose.bolus(at: t0 + minutes(10), units: 3)
        let result = BasalTimeline.truncatingOverlaps([temp, bolus])
        XCTAssertEqual(result.first { $0.kind == .bolus }, bolus)
        XCTAssertEqual(result.first { $0.kind == .tempBasal }?.end, t0 + minutes(30))
    }

    func testGapsAreFilledFromSchedule() throws {
        let schedule = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 1)], timeZone: utc))
        let interval = DateInterval(start: t0, duration: 3 * hour)
        let temp = InsulinDose.basal(start: t0 + hour, end: t0 + 2 * hour, ratePerHour: 3)
        let filled = BasalTimeline.fillingGaps([temp], in: interval, with: schedule)
        XCTAssertEqual(BasalTimeline.coverage(filled, in: interval), 1, accuracy: 1e-9)
        XCTAssertEqual(filled.reduce(0) { $0 + $1.units }, 1 + 3 + 1, accuracy: 1e-9)
        XCTAssertEqual(filled.filter { $0.kind == .basal }.count, 2)
    }

    func testScheduleSplitsAtBoundariesAndMidnight() throws {
        let schedule = try XCTUnwrap(BasalSchedule(entries: [
            .init(startOffset: 0, ratePerHour: 0.5),
            .init(startOffset: 6 * hour, ratePerHour: 1.0),
            .init(startOffset: 22 * hour, ratePerHour: 0.8),
        ], timeZone: utc))
        XCTAssertEqual(schedule.rate(at: t0 + 7 * hour), 1.0)
        XCTAssertEqual(schedule.dailyTotal, 0.5 * 6 + 1.0 * 16 + 0.8 * 2, accuracy: 1e-9)

        let doses = schedule.doses(in: DateInterval(start: t0 + 21 * hour, duration: 4 * hour)) // 21:00 → 01:00
        XCTAssertEqual(doses.map(\.start), [t0 + 21 * hour, t0 + 22 * hour, t0 + day])
        XCTAssertEqual(doses.reduce(0) { $0 + $1.units }, 1.0 + 0.8 * 2 + 0.5, accuracy: 1e-9)
    }

    func testStepSeriesFromLoopFollowGraphPoints() {
        // LoopFollow stores start/end dot pairs: (r1, t0) (r1, t1) (r2, t1) (r2, t2)
        let points: [(date: Date, ratePerHour: Double)] = [
            (t0, 1.0), (t0 + hour, 1.0), (t0 + hour, 2.0), (t0 + 2 * hour, 2.0),
        ]
        let doses = BasalTimeline.doses(fromStepSeries: points)
        XCTAssertEqual(doses.reduce(0) { $0 + $1.units }, 3, accuracy: 1e-9)
        XCTAssertEqual(BasalTimeline.coverage(doses, in: DateInterval(start: t0, duration: 2 * hour)), 1, accuracy: 1e-9)
    }

    // MARK: - Basal schedule history

    func testHistoryUsesTheScheduleInForceAtTheTime() throws {
        let old = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 0.5)], timeZone: utc))
        let new = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 1), .init(startOffset: 12 * hour, ratePerHour: 2)], timeZone: utc))
        let change = t0 + day + 6 * hour
        // Given out of order, with the new schedule uploaded a second time unchanged.
        let history = try XCTUnwrap(BasalScheduleHistory(entries: [
            .init(start: change + day, schedule: new), .init(start: change, schedule: new), .init(start: t0 - 30 * day, schedule: old),
        ]))
        XCTAssertEqual(history.entries.map(\.start), [t0 - 30 * day, change], "an unchanged schedule is not a change")
        XCTAssertEqual(history.current, new)
        XCTAssertEqual(history.schedule(at: change - 1), old)
        XCTAssertEqual(history.schedule(at: change), new)
        XCTAssertEqual(history.schedule(at: t0 - 60 * day), old, "before the first known schedule, that one is assumed")
        XCTAssertFalse(history.isKnown(at: t0 - 60 * day))

        let interval = DateInterval(start: t0, duration: 2 * day)
        XCTAssertEqual(history.changes(in: interval), [change])
        let doses = history.doses(in: interval)
        // 30 h at 0.5, then day 2: 06–12 at 1 and 12–24 at 2.
        XCTAssertEqual(doses.reduce(0) { $0 + $1.units }, 15 + 6 + 24, accuracy: 1e-9)
        XCTAssertEqual(doses.first?.start, t0)
        XCTAssertEqual(doses.last?.end, interval.end)
        XCTAssertNil(BasalScheduleHistory(entries: []))
    }

    func testReportCountsEachDayWithItsOwnSchedule() throws {
        // The basal rate was doubled at the start of the second day. With today's schedule alone
        // the first day would be filled and compared with 48 U instead of 24 U.
        let old = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 1)], timeZone: utc))
        let new = try XCTUnwrap(BasalSchedule(entries: [.init(startOffset: 0, ratePerHour: 2)], timeZone: utc))
        let interval = DateInterval(start: t0, duration: 2 * day)
        let data = dataset(interval, glucose: readings([Double](repeating: 120, count: 577)))
        let history = try XCTUnwrap(BasalScheduleHistory(entries: [.init(start: t0 - day, schedule: old), .init(start: t0 + day, schedule: new)]))

        let withHistory = ReportBuilder(options: ReportOptions(basalSchedule: new, basalScheduleHistory: history)).build(.standard, from: data, now: interval.end + 300)
        XCTAssertEqual(withHistory.daily.map(\.insulin.basalUnits), [24, 48])
        XCTAssertEqual(withHistory.daily.map { $0.insulin.programmedBasalUnits ?? 0 }, [24, 48])
        XCTAssertEqual(withHistory.summary.insulin.averageDailyProgrammedBasal ?? 0, 36, accuracy: 1e-9)
        XCTAssertEqual(withHistory.basalScheduleSource, .history(changes: [t0 + day], knownFromStart: true))
        XCTAssertEqual(withHistory.basalScheduleNote, "The basal schedule changed during the period (changes: 1). Programmed basal follows the schedule in force at the time.")
        XCTAssertEqual(withHistory.settings?.basalSchedule, new, "the Settings page shows the schedule in force now")
        let f = ReportFormatter(report: withHistory)
        XCTAssertEqual(withHistory.overviewMetrics(f).insulin[1].detail, "Basal schedule in force at the time (changes: 1)")

        let withoutHistory = ReportBuilder(options: ReportOptions(basalSchedule: new)).build(.standard, from: data, now: interval.end + 300)
        XCTAssertEqual(withoutHistory.daily.map(\.insulin.basalUnits), [48, 48])
        XCTAssertEqual(withoutHistory.basalScheduleSource, .current)
        XCTAssertEqual(withoutHistory.overviewMetrics(f).insulin[1].detail, "Today's basal schedule, for the whole period")
        XCTAssertTrue(withoutHistory.notes(for: .insulinTotalDailyDose).contains(ReportNote(.note, "Programmed basal, and basal between temp basals, use today's basal schedule for the whole period. Earlier changes to the schedule are not known.")))

        // A history that starts inside the period says so.
        let late = try XCTUnwrap(BasalScheduleHistory(entries: [.init(start: t0 + day, schedule: new)]))
        let lateReport = ReportBuilder(options: ReportOptions(basalScheduleHistory: late)).build(.standard, from: data, now: interval.end + 300)
        XCTAssertEqual(lateReport.basalScheduleSource, .history(changes: [], knownFromStart: false))
        XCTAssertEqual(lateReport.basalScheduleNote, "The schedule at the start of the period is not known; the earliest known one is used there.")
        XCTAssertEqual(ReportBuilder().build(.standard, from: data, now: interval.end + 300).basalScheduleSource, BasalScheduleSource.none)
    }
}
