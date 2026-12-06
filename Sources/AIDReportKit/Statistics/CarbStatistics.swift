import Foundation

public struct CarbStatistics: Hashable, Codable, Sendable {
    /// Carbs actually entered; excludes fat/protein equivalents.
    public var totalGrams: Double
    /// Entries with carbs; a fat/protein-only meal is not counted.
    public var entryCount: Int
    public var averagePerEntry: Double
    public var largestEntry: Double
    public var days: Double
    /// The part of `days` made up of calendar days with at least one entry (carbs, fat or
    /// protein). Per-day averages divide by this: a day without entries is a day nothing was
    /// logged, not a day without food.
    public var daysWithData: Double
    /// `totalGrams / daysWithData`.
    public var averageDailyGrams: Double
    public var totalFatGrams: Double
    public var totalProteinGrams: Double
    /// Carb equivalents generated from fat/protein (Trio FPU), reported separately.
    public var fatProteinEquivalentGrams: Double

    // MARK: Per-day averages over the days with entries (what reports show; the totals above depend on the period length)

    /// Whether some days of the interval have no entries, so the averages rest on fewer days
    /// than the period.
    public var hasDaysWithoutData: Bool { days - daysWithData > 0.5 }

    /// Carb entries per day.
    public var averageDailyEntryCount: Double { perDay(Double(entryCount)) }
    public var averageDailyFatGrams: Double { perDay(totalFatGrams) }
    public var averageDailyProteinGrams: Double { perDay(totalProteinGrams) }
    public var averageDailyFatProteinEquivalentGrams: Double { perDay(fatProteinEquivalentGrams) }

    private func perDay(_ total: Double) -> Double { daysWithData > 0 ? total / daysWithData : 0 }

    /// - Parameter daysWithData: The days of `interval` that have entries, as `StatsAggregator`
    ///   counts them by calendar day. Without it every day of the interval counts.
    public static func compute(_ entries: [CarbIntake], interval: DateInterval, daysWithData: Double? = nil) -> CarbStatistics {
        let inInterval = entries.filter { interval.containsHalfOpen($0.date) }
        let carbs = inInterval.filter { !$0.isFatProteinEquivalent }
        // A fat/protein-only meal (Trio stores it as an entry with 0 g of carbs) still carries its
        // fat and protein, but it is not a carb entry.
        let carbEntries = carbs.filter { $0.grams > 0 }
        let total = carbEntries.reduce(0) { $0 + $1.grams }
        let days = interval.duration / 86400
        let dataDays = min(daysWithData ?? days, days)
        return CarbStatistics(
            totalGrams: total,
            entryCount: carbEntries.count,
            averagePerEntry: carbEntries.isEmpty ? 0 : total / Double(carbEntries.count),
            largestEntry: carbEntries.map(\.grams).max() ?? 0,
            days: days,
            daysWithData: dataDays,
            averageDailyGrams: dataDays > 0 ? total / dataDays : 0,
            totalFatGrams: carbs.reduce(0) { $0 + ($1.fatGrams ?? 0) },
            totalProteinGrams: carbs.reduce(0) { $0 + ($1.proteinGrams ?? 0) },
            fatProteinEquivalentGrams: inInterval.filter(\.isFatProteinEquivalent).reduce(0) { $0 + $1.grams }
        )
    }
}
