import Foundation

/// Sensor glucose as one value per fixed slot of time, so statistics weigh time, not readings.
///
/// A one-minute sensor delivers five readings where a five-minute sensor delivers one, and two
/// uploaders can each deliver the same five minutes. Counted per reading, that stretch of the day
/// would weigh several times more than the rest in time in range, the mean and everything built
/// on it. Every glucose statistic therefore averages the readings of each slot first.
///
/// Slots are five minutes by default, a CGM's own pace, and start on whole multiples of the slot
/// length, so the same reading falls in the same slot whichever interval it is asked for.
public enum GlucoseSlots {
    public static let defaultDuration: TimeInterval = 300

    public struct Slot: Hashable, Sendable {
        /// Start of the slot.
        public var date: Date
        /// Mean of the sensor readings in the slot, mg/dL.
        public var mgdL: Double
    }

    /// One entry per slot holding at least one sensor reading, in time order. Other kinds of
    /// reading are ignored.
    public static func slots(_ readings: [GlucoseReading], duration: TimeInterval = defaultDuration) -> [Slot] {
        let length = max(duration, 1)
        var sums: [Int64: (sum: Double, count: Int)] = [:]
        for reading in readings where reading.kind == .sensor {
            let index = Int64((reading.date.timeIntervalSinceReferenceDate / length).rounded(.down))
            let current = sums[index] ?? (0, 0)
            sums[index] = (current.sum + reading.mgdL, current.count + 1)
        }
        return sums.keys.sorted().map { index in
            let slot = sums[index]!
            return Slot(date: Date(timeIntervalSinceReferenceDate: Double(index) * length), mgdL: slot.sum / Double(slot.count))
        }
    }
}
