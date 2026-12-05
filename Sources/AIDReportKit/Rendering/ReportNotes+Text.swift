import Foundation

/// A sentence a page carries above its content: what the numbers below rest on.
public struct ReportNote: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The numbers may mislead; drawn with a warning sign.
        case warning
        /// Worth knowing when reading the numbers.
        case note
    }

    public var kind: Kind
    public var text: String

    public init(_ kind: Kind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

extension TherapyReport {
    /// Whether sensor glucose covers less of the period than `minimumGlucoseCoverage`.
    /// `false` without any sensor glucose: the pages then say there is no data.
    public var hasLowGlucoseCoverage: Bool {
        guard let coverage = summary.glucose?.coverage else { return false }
        return coverage < minimumGlucoseCoverage
    }

    /// Warning for every page with glucose statistics when CGM coverage is too low to rely on.
    public var lowCoverageWarning: String? {
        guard hasLowGlucoseCoverage, let coverage = summary.glucose?.coverage else { return nil }
        let f = ReportFormatter(report: self)
        return String(localized: "CGM coverage is \(f.percent(coverage, decimals: 0)) of the period, below the \(f.percent(minimumGlucoseCoverage, decimals: 0)) needed for reliable statistics. The glucose numbers may not represent the whole period.",
                      bundle: .module, comment: "Warning on glucose pages; arguments are the CGM coverage and the minimum coverage, as percentages")
    }

    /// Said where insulin is averaged per day, when some days of the period have no insulin records.
    public var insulinDaysNote: String? {
        let i = summary.insulin
        guard i.hasDaysWithoutData, i.daysWithData > 0 else { return nil }
        let f = ReportFormatter(report: self)
        return String(localized: "Insulin per day is averaged over the days with insulin records: \(f.number(i.daysWithData, decimals: 0)) of \(f.number(i.days, decimals: 0)) days in the period.",
                      bundle: .module, comment: "Note on insulin pages; arguments are the number of days with insulin data and the number of days in the report")
    }

    /// Said where carbs are averaged per day, when some days of the period have no entries.
    public var carbDaysNote: String? {
        let c = summary.carbs
        guard c.hasDaysWithoutData, c.daysWithData > 0 else { return nil }
        let f = ReportFormatter(report: self)
        return String(localized: "Carbs, fat and protein per day are averaged over the days with entries: \(f.number(c.daysWithData, decimals: 0)) of \(f.number(c.days, decimals: 0)) days in the period.",
                      bundle: .module, comment: "Note on the nutrition page; arguments are the number of days with carb entries and the number of days in the report")
    }

    /// What `section` carries above its content, warnings first.
    public func notes(for section: ReportSection) -> [ReportNote] {
        var notes: [ReportNote] = []
        if section == .overview || section == .dataQuality || section.category == .glucose, let warning = lowCoverageWarning {
            notes.append(ReportNote(.warning, warning))
        }
        if let warning = partialDayWarning(for: section) {
            notes.append(ReportNote(.warning, warning))
        }
        // The overview says it in a few words under the number itself (`overviewMetrics`), so
        // the page still fits one sheet.
        if section == .insulinTotalDailyDose || section == .insulinBolusDistribution, let note = insulinDaysNote {
            notes.append(ReportNote(.note, note))
        }
        if section == .carbsTotals, let note = carbDaysNote {
            notes.append(ReportNote(.note, note))
        }
        return notes
    }
}
