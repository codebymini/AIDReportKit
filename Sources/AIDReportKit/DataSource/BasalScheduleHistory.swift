import Foundation

/// Anything that can say what scheduled basal would have delivered over an interval: one basal
/// schedule, or a history of them.
public protocol BasalRateSource: Sendable {
    /// Scheduled-basal doses covering `interval`, in time order.
    func doses(in interval: DateInterval) -> [InsulinDose]
}

extension BasalSchedule: BasalRateSource {}

/// The basal schedule over time: each schedule holds from its start until the next one starts.
///
/// A report that fills basal gaps and counts programmed basal from today's schedule alone is
/// wrong for every day before the schedule was last changed. Hosts that know earlier schedules
/// (Nightscout keeps every profile record) pass them here; hosts that do not pass a single
/// `BasalSchedule`, and the report says the numbers rest on today's schedule.
public struct BasalScheduleHistory: Hashable, Codable, Sendable, BasalRateSource {
    public struct Entry: Hashable, Codable, Sendable {
        /// When this schedule came into force.
        public var start: Date
        public var schedule: BasalSchedule

        public init(start: Date, schedule: BasalSchedule) {
            self.start = start
            self.schedule = schedule
        }
    }

    /// In time order, never empty. Consecutive entries with the same schedule are merged, so
    /// every entry after the first is a real change.
    public private(set) var entries: [Entry]

    /// Returns `nil` without entries.
    public init?(entries: [Entry]) {
        var merged: [Entry] = []
        for entry in entries.sorted(by: { $0.start < $1.start }) where merged.last?.schedule != entry.schedule {
            merged.append(entry)
        }
        guard !merged.isEmpty else { return nil }
        self.entries = merged
    }

    /// The schedule in force now.
    public var current: BasalSchedule { entries[entries.count - 1].schedule }

    /// The schedule in force at `date`. Before the first known entry that entry is assumed: it is
    /// the closest thing known.
    public func schedule(at date: Date) -> BasalSchedule {
        (entries.last { $0.start <= date } ?? entries[0]).schedule
    }

    /// When the schedule changed inside `interval` (its start excluded).
    public func changes(in interval: DateInterval) -> [Date] {
        entries.dropFirst().map(\.start).filter { $0 > interval.start && $0 < interval.end }
    }

    /// Whether the schedule at the start of `interval` is known rather than assumed.
    public func isKnown(at date: Date) -> Bool {
        entries[0].start <= date
    }

    public func doses(in interval: DateInterval) -> [InsulinDose] {
        var result: [InsulinDose] = []
        var cursor = interval.start
        for boundary in changes(in: interval) + [interval.end] where boundary > cursor {
            result += schedule(at: cursor).doses(in: DateInterval(start: cursor, end: boundary))
            cursor = boundary
        }
        return result
    }
}
