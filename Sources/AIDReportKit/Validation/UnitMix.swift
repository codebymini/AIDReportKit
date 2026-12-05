import Foundation

/// Finds sensor readings that were delivered in mmol/L among readings in mg/dL.
///
/// A whole dataset in the wrong unit is caught by its median (`GlucoseValueRule`). This is for
/// the stray ones: an uploader that sent a few values unconverted. Taken as mg/dL they are
/// severe lows (8.3 mmol/L reads as 8, 22 mmol/L as 22 mg/dL) and would count as time below 54.
///
/// A value is not rejected for being low alone: do-it-yourself sensor algorithms do report
/// below 39 mg/dL, and leaving real lows out would make a report look better than the truth.
/// A run of readings below `minimumSensorGlucose` is taken as mmol/L only when the readings
/// next to it say so: getting from the neighbour to the value is faster than glucose moves
/// (`maximumGlucoseRateOfChange`), while the same value read as mmol/L fits the neighbour.
enum UnitMix {
    /// The sensor readings that look like mmol/L, in time order.
    static func likelyMmolL(_ readings: [GlucoseReading], configuration c: ValidationConfiguration) -> [GlucoseReading] {
        let sensor = readings.filter { $0.kind == .sensor }.sorted { $0.date < $1.date }
        guard sensor.contains(where: { $0.mgdL < c.minimumSensorGlucose }) else { return [] }

        var result: [GlucoseReading] = []
        var index = 0
        while index < sensor.count {
            guard sensor[index].mgdL < c.minimumSensorGlucose else { index += 1; continue }
            // The run of consecutive low readings starting here.
            var end = index
            while end + 1 < sensor.count, sensor[end + 1].mgdL < c.minimumSensorGlucose,
                  sensor[end + 1].date.timeIntervalSince(sensor[end].date) <= c.maximumGlucoseGap {
                end += 1
            }
            let before = index > 0 ? verdict(low: sensor[index], neighbour: sensor[index - 1], c) : nil
            let after = end + 1 < sensor.count ? verdict(low: sensor[end], neighbour: sensor[end + 1], c) : nil
            // Every neighbour there is has to agree; a neighbour the value could have come from
            // as mg/dL means it may be a real low.
            let verdicts = [before, after].compactMap { $0 }
            if !verdicts.isEmpty, verdicts.allSatisfy({ $0 }) {
                result += sensor[index ... end]
            }
            index = end + 1
        }
        return result
    }

    /// `true`: only mmol/L explains `low` next to `neighbour`. `false`: it can be mg/dL.
    /// `nil`: the neighbour is too far away to say.
    private static func verdict(low: GlucoseReading, neighbour: GlucoseReading, _ c: ValidationConfiguration) -> Bool? {
        let gap = abs(neighbour.date.timeIntervalSince(low.date))
        guard gap <= c.maximumGlucoseGap else { return nil }
        // Readings in the same minute still get a minute to differ in.
        let minutes = max(gap / 60, 1)
        let asMgdL = abs(neighbour.mgdL - low.mgdL) / minutes
        let asMmolL = abs(neighbour.mgdL - low.mgdL * GlucoseUnit.mgdLPerMmolL) / minutes
        return asMgdL > c.maximumGlucoseRateOfChange && asMmolL <= c.maximumGlucoseRateOfChange
    }
}
