import Foundation

/// One calendar day of sensor glucose by time of day, for drawing every day over the others.
///
/// Readings are averaged into fixed slots (5 minutes by default, a CGM's own pace), so a
/// one-minute sensor does not make the report twenty times larger. Slots without readings are
/// left out; a renderer breaks the line where the points are further apart than `gapMinutes`.
public struct DailyGlucoseTrace: Hashable, Codable, Sendable {
    public struct Point: Hashable, Codable, Sendable {
        /// Minutes after local midnight, at the middle of the slot.
        public var minute: Double
        public var mgdL: Double

        public init(minute: Double, mgdL: Double) {
            self.minute = minute
            self.mgdL = mgdL
        }
    }

    /// Local midnight of the day (in the dataset's time zone).
    public var day: Date
    /// In time order.
    public var points: [Point]

    public init(day: Date, points: [Point]) {
        self.day = day
        self.points = points
    }

    /// Points further apart than this are not joined: the sensor was away in between.
    public static let gapMinutes: Double = 20

    /// The points split where the sensor was away, each run to be drawn as its own line.
    public var segments: [[Point]] {
        var segments: [[Point]] = []
        for point in points {
            if let last = segments.last?.last, point.minute - last.minute <= Self.gapMinutes {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        return segments
    }

    /// One trace per calendar day with sensor readings, oldest first.
    public static func compute(_ readings: [GlucoseReading], timeZone: TimeZone, slotMinutes: Int = 5) -> [DailyGlucoseTrace] {
        let slot = min(max(slotMinutes, 1), 60)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        // Day → slot → (sum, count).
        var days: [Date: [Int: (sum: Double, count: Int)]] = [:]
        for reading in readings where reading.kind == .sensor {
            let day = calendar.startOfDay(for: reading.date)
            let parts = calendar.dateComponents([.hour, .minute], from: reading.date)
            let index = ((parts.hour ?? 0) * 60 + (parts.minute ?? 0)) / slot
            let current = days[day]?[index] ?? (0, 0)
            days[day, default: [:]][index] = (current.sum + reading.mgdL, current.count + 1)
        }
        return days.keys.sorted().map { day in
            let slots = days[day] ?? [:]
            return DailyGlucoseTrace(day: day, points: slots.keys.sorted().compactMap { index in
                slots[index].map { Point(minute: (Double(index) + 0.5) * Double(slot), mgdL: $0.sum / Double($0.count)) }
            })
        }
    }
}
