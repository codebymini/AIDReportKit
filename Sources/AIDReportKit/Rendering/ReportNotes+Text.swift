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

    /// Which basal schedule programmed basal rests on; `nil` when there is none or it is known
    /// for the whole period and did not change.
    public var basalScheduleNote: String? {
        switch basalScheduleSource {
        case .none:
            return nil
        case .current:
            return String(localized: "Programmed basal, and basal between temp basals, use today's basal schedule for the whole period. Earlier changes to the schedule are not known.",
                          bundle: .module, comment: "Note on the overview and insulin pages when the app has no history of basal schedules")
        case let .history(changes, knownFromStart):
            var sentences: [String] = []
            if !changes.isEmpty {
                sentences.append(String(localized: "The basal schedule changed during the period (changes: \(changes.count)). Programmed basal follows the schedule in force at the time.",
                                        bundle: .module, comment: "Note on the overview and insulin pages; the argument is how many times the basal schedule changed"))
            }
            if !knownFromStart {
                sentences.append(String(localized: "The schedule at the start of the period is not known; the earliest known one is used there.",
                                        bundle: .module, comment: "Note on the overview and insulin pages when the basal schedule history starts inside the report period"))
            }
            return sentences.isEmpty ? nil : sentences.joined(separator: " ")
        }
    }

    /// What "Delivered basal" counts, so a reader comparing apps that give automatic insulin as
    /// temp basal (Loop) with apps that give it as small boluses (Trio, AndroidAPS) is not misled.
    /// `nil` without insulin data.
    public var deliveredBasalNote: String? {
        guard summary.insulin.totalUnits > 0 else { return nil }
        return String(localized: "Delivered basal is the scheduled basal and temp basals, with suspensions taken off. Automatic boluses (SMBs) count as bolus.",
                      bundle: .module, comment: "Note on the insulin page and under the overview's insulin numbers: what delivered basal includes")
    }

    /// The period an ambulatory glucose profile is usually read over.
    public static let agpMinimumDays = 14

    /// On the overview, under its AGP, when the report covers less than `agpMinimumDays`: the
    /// profile rests on fewer days than it is usually read over. `nil` for a long enough report.
    public var shortAGPNote: String? {
        // A rolling 14-day report is exactly 14 days long; allow a minute for clocks.
        guard interval.duration < Double(Self.agpMinimumDays) * 86400 - 60 else { return nil }
        return String(localized: "An AGP is usually read over \(Self.agpMinimumDays) days or more. This report covers less.",
                      bundle: .module, comment: "Note on the overview, which carries the AGP, for a short report; the argument is the usual minimum number of days")
    }

    /// `deliveredBasalNote` in fewer words, for under the overview's insulin numbers, where the
    /// page has little room to spare. `nil` without insulin data.
    public var deliveredBasalShortNote: String? {
        guard summary.insulin.totalUnits > 0 else { return nil }
        return String(localized: "Delivered basal is scheduled and temp basal. Automatic boluses count as bolus.",
                      bundle: .module, comment: "Under the overview's insulin numbers: what delivered basal includes, in few words")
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
        // The overview says both in a few words under the numbers themselves (`overviewMetrics`),
        // so the page still fits one sheet.
        if section == .insulinTotalDailyDose || section == .insulinBolusDistribution, let note = insulinDaysNote {
            notes.append(ReportNote(.note, note))
        }
        if section == .insulinTotalDailyDose, summary.insulin.programmedBasalUnits != nil, let note = basalScheduleNote {
            notes.append(ReportNote(.note, note))
        }
        if section == .insulinTotalDailyDose, let note = deliveredBasalNote {
            notes.append(ReportNote(.note, note))
        }
        if section == .overview, summary.glucose != nil, let note = shortAGPNote {
            notes.append(ReportNote(.note, note))
        }
        if section == .carbsTotals, let note = carbDaysNote {
            notes.append(ReportNote(.note, note))
        }
        return notes
    }
}
