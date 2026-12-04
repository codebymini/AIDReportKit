import Foundation

/// Produces the dataset statistics are computed from: drops implausible and future records,
/// removes duplicates, ends overlapping temp basals and (optionally) fills basal gaps from a
/// schedule. Does not fix unit errors — those are adapter bugs and are reported as errors.
public struct DatasetSanitizer: Sendable {
    public var configuration: ValidationConfiguration
    public var basalSchedule: BasalSchedule?
    /// The basal schedule over time, when the host knows it; used instead of `basalSchedule`.
    public var basalScheduleHistory: BasalScheduleHistory?

    public init(
        configuration: ValidationConfiguration = ValidationConfiguration(),
        basalSchedule: BasalSchedule? = nil,
        basalScheduleHistory: BasalScheduleHistory? = nil
    ) {
        self.configuration = configuration
        self.basalSchedule = basalSchedule
        self.basalScheduleHistory = basalScheduleHistory
    }

    public func sanitize(_ dataset: TherapyDataset, now: Date = Date()) -> TherapyDataset {
        let c = configuration
        let latest = now.addingTimeInterval(c.futureTolerance)

        let plausible = dataset.glucose.filter {
            $0.date <= latest && $0.mgdL >= c.minimumPlausibleGlucose && $0.mgdL <= c.maximumPlausibleGlucose
        }
        // Readings that only make sense as mmol/L are dropped, not converted: which unit a value
        // was meant in is the adapter's to get right, and a guess would put invented lows or
        // highs in the report. They are reported as errors.
        let strayMmol = Set(UnitMix.likelyMmolL(plausible, configuration: c))
        let glucose = Dedupe.glucose(
            strayMmol.isEmpty ? plausible : plausible.filter { !strayMmol.contains($0) },
            window: c.duplicateWindow
        ).kept

        let validDoses = dataset.insulin.filter { $0.units >= 0 && $0.end >= $0.start && $0.start <= latest }
        let boluses = Dedupe.boluses(validDoses.filter { $0.kind == .bolus }, window: c.duplicateWindow).kept
        var insulin = BasalTimeline.truncatingOverlaps(boluses + validDoses.filter(\.isBasalLike))
        let carbs = Dedupe.carbs(
            dataset.carbs.filter { $0.grams >= 0 && $0.date <= latest },
            window: c.duplicateWindow
        ).kept

        // Scheduled basal is only assumed while the app demonstrably had data: between the first
        // and last record of any kind. Before/after that (new install, uploader offline) it stays empty.
        let schedule: (any BasalRateSource)? = basalScheduleHistory ?? basalSchedule
        if let schedule {
            let limit = min(dataset.interval.end, now)
            let recordDates = (glucose.map(\.date) + insulin.flatMap { [$0.start, $0.end] } + carbs.map(\.date))
                .filter { $0 >= dataset.interval.start && $0 <= limit }
            if let first = recordDates.min(), let last = recordDates.max(), last > first {
                insulin = BasalTimeline.fillingGaps(insulin, in: DateInterval(start: first, end: last), with: schedule)
            }
        }

        return TherapyDataset(interval: dataset.interval, source: dataset.source, glucose: glucose, insulin: insulin, carbs: carbs)
            .restricted(to: dataset.interval)
    }
}
