import Foundation

/// The median of a value per day, and how many days it rests on.
public struct DailyMedian: Hashable, Sendable {
    public var value: Double
    public var days: Int

    public init(value: Double, days: Int) {
        self.value = value
        self.days = days
    }

    /// The middle value, or the mean of the two middle values; `nil` for no values.
    public static func of(_ values: [Double]) -> DailyMedian? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        let value = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        return DailyMedian(value: value, days: sorted.count)
    }
}

extension TherapyReport {
    /// The report's days that are whole calendar days on the report's clock. A rolling report
    /// starts and ends part-way through a day, and those partial days would pull a median down.
    public var wholeDays: [DailySummary] {
        daily.filter { summary in
            guard let next = dayCalendar.date(byAdding: .day, value: 1, to: summary.day) else { return false }
            return summary.interval.start <= summary.day && summary.interval.end >= next
        }
    }

    /// Median total daily dose over the whole days with insulin records, next to the average,
    /// which divides by the days with records. `nil` without such a day.
    public var medianDailyDose: DailyMedian? {
        DailyMedian.of(wholeDays.filter { $0.insulin.daysWithData > 0 }.map(\.insulin.totalUnits))
    }

    /// Median carbs per day over the whole days with entries (carbs, fat or protein): a day with
    /// nothing logged is left out, as for the average. `nil` without such a day.
    public var medianDailyCarbs: DailyMedian? {
        DailyMedian.of(wholeDays.filter { $0.carbs.daysWithData > 0 }.map(\.carbs.totalGrams))
    }
}
