import Foundation

/// Consistent number/date formatting for every renderer (Markdown, CSV, PDF).
/// Dates use the report's time zone; glucose uses the report's display unit. With a `locale`,
/// dates and times read as the reader's phone writes them (region, 12- or 24-hour clock);
/// without one, as "2026-01-31 14:05".
public struct ReportFormatter: Sendable {
    public var unit: GlucoseUnit
    public var timeZone: TimeZone
    public var locale: Locale?

    public init(unit: GlucoseUnit, timeZone: TimeZone, locale: Locale? = nil) {
        self.unit = unit
        self.timeZone = timeZone
        self.locale = locale
    }

    public init(report: TherapyReport) {
        self.init(unit: report.displayUnit, timeZone: report.source.timeZone, locale: report.locale)
    }

    public func glucose(_ mgdL: Double, withUnit: Bool = false) -> String {
        unit.format(mgdL: mgdL, includeUnit: withUnit)
    }

    public func percent(_ fraction: Double, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f%%", fraction * 100)
    }

    public func insulin(_ units: Double) -> String {
        String(format: "%.1f U", units)
    }

    public func grams(_ grams: Double) -> String {
        String(format: "%.0f g", grams)
    }

    public func number(_ value: Double, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f", value)
    }

    public func day(_ date: Date) -> String {
        format(date, "yyyy-MM-dd", template: "yMd")
    }

    /// Month and day only, for tight spaces such as calendar rows.
    public func shortDay(_ date: Date) -> String {
        format(date, "MM-dd", template: "Md")
    }

    public func dateTime(_ date: Date) -> String {
        format(date, "yyyy-MM-dd HH:mm", template: "yMdjmm")
    }

    /// Short name of the time zone every date and time in the report is in, e.g. "GMT+1".
    public func timeZoneLabel(at date: Date) -> String {
        let seconds = timeZone.secondsFromGMT(for: date)
        guard seconds != 0 else { return "GMT" }
        let minutes = abs(seconds) / 60
        let sign = seconds < 0 ? "-" : "+"
        return minutes % 60 == 0 ? "GMT\(sign)\(minutes / 60)" : String(format: "GMT%@%d:%02d", sign, minutes / 60, minutes % 60)
    }

    /// Date and time followed by the time zone, e.g. "2026-11-14 23:33 (GMT+1)".
    public func dateTimeWithZone(_ date: Date) -> String {
        "\(dateTime(date)) (\(timeZoneLabel(at: date)))"
    }

    public func period(_ interval: DateInterval) -> String {
        "\(dateTime(interval.start)) – \(dateTime(interval.end))"
    }

    public func timeOfDay(minute: Int) -> String {
        guard locale != nil else { return String(format: "%02d:%02d", minute / 60, minute % 60) }
        return format(clockTime(minute: minute), "HH:mm", template: "jmm")
    }

    /// An hour of the day for an axis: "15:00", or "3 PM" on a 12-hour clock. Hour 24 is midnight.
    public func hour(_ hour: Int) -> String {
        guard let locale, Self.usesTwelveHourClock(locale) else { return String(format: "%02d:00", hour) }
        return format(clockTime(minute: (hour % 24) * 60), "HH:00", template: "j")
    }

    /// Whether the locale writes times on a 12-hour clock (with AM and PM), as the phone's
    /// 24-Hour Time setting decides.
    static func usesTwelveHourClock(_ locale: Locale) -> Bool {
        (DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "").contains("a")
    }

    /// `minute` minutes after midnight on a day without a clock change, in the report's time zone.
    private func clockTime(minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.date(from: DateComponents(year: 2001, month: 1, day: 15)) ?? Date(timeIntervalSinceReferenceDate: 0)
        return midnight.addingTimeInterval(Double(minute) * 60)
    }

    public func duration(_ seconds: TimeInterval) -> String {
        let totalMinutes = Int((seconds / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return hours > 0
            ? String(localized: "\(hours) h \(minutes) min", bundle: .module, comment: "Duration in hours and minutes")
            : String(localized: "\(minutes) min", bundle: .module, comment: "Duration in minutes")
    }

    /// Labels for the time-in-range bands in the display unit, e.g. "In range (70–180)".
    public func bandLabels(_ t: GlucoseThresholds) -> (veryLow: String, low: String, inRange: String, high: String, veryHigh: String, tight: String) {
        let g = { (value: Double) in self.glucose(value) }
        return (
            String(localized: "Very low (<\(g(t.veryLow)))", bundle: .module, comment: "Glucose band below the very-low threshold; the argument is that threshold"),
            String(localized: "Low (\(g(t.veryLow))–<\(g(t.low)))", bundle: .module, comment: "Glucose band between the very-low and low thresholds"),
            String(localized: "In range (\(g(t.low))–\(g(t.high)))", bundle: .module, comment: "Glucose band between the low and high thresholds"),
            String(localized: "High (>\(g(t.high))–\(g(t.veryHigh)))", bundle: .module, comment: "Glucose band between the high and very-high thresholds"),
            String(localized: "Very high (>\(g(t.veryHigh)))", bundle: .module, comment: "Glucose band above the very-high threshold"),
            String(localized: "Tight range (\(g(t.low))–\(g(t.tightHigh)))", bundle: .module, comment: "Glucose band for time in tight range (TITR)")
        )
    }

    /// `pattern` without a locale; with one, the locale's own way of writing `template`.
    private func format(_ date: Date, _ pattern: String, template: String) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        if let locale {
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate(template)
        } else {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = pattern
        }
        return formatter.string(from: date)
    }
}
