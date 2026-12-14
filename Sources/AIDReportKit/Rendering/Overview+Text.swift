import Foundation

extension TherapyReport {
    /// One headline number on the overview page: a label, the value and an optional line under it.
    public typealias OverviewMetric = (label: String, value: String, detail: String?)

    /// The overview every renderer shows first: glucose control at a glance, then insulin per day.
    ///
    /// Glucose: time in range (with time below and above), GRI, CV (with SD), GMI and eA1c (each
    /// with its mmol/mol value). Insulin: total daily dose, programmed basal (the basal schedule) and
    /// delivered basal, with its share of total daily dose and of programmed. Empty glucose means
    /// no sensor data.
    public func overviewMetrics(_ f: ReportFormatter) -> (glucose: [OverviewMetric], insulin: [OverviewMetric]) {
        var glucose: [OverviewMetric] = []
        if let g = summary.glucose {
            let tir = g.timeInRanges
            glucose = [
                (label: String(localized: "Time in range", bundle: .module, comment: "Statistic label: share of readings between the low and high thresholds"),
                 value: f.percent(tir.inRange),
                 detail: String(localized: "Below \(f.percent(tir.below)) · above \(f.percent(tir.above))", bundle: .module,
                                comment: "Under time in range: time below and time above range")),
                (label: String(localized: "GRI", bundle: .module, comment: "Statistic label: Glycemia Risk Index"),
                 value: f.number(g.gri.score),
                 detail: String(localized: "Zone \(g.gri.zone.rawValue)", bundle: .module, comment: "Under the GRI score: its zone letter A–E")),
                (label: String(localized: "CV", bundle: .module, comment: "Statistic label: coefficient of variation of glucose"),
                 value: f.percent(g.coefficientOfVariation),
                 detail: String(localized: "SD \(f.glucose(g.standardDeviation, withUnit: true))", bundle: .module,
                                comment: "Under the coefficient of variation: the standard deviation of glucose")),
                (label: String(localized: "GMI", bundle: .module, comment: "Statistic label: Glucose Management Indicator"),
                 value: String(format: "%.1f%%", g.gmi),
                 detail: String(localized: "\(f.number(g.gmiMmolMol, decimals: 0)) mmol/mol", bundle: .module,
                                comment: "Under GMI or eA1c in %: the same value in mmol/mol (IFCC)")),
                (label: String(localized: "eA1c", bundle: .module, comment: "Statistic label: estimated A1c from mean glucose"),
                 value: String(format: "%.1f%%", g.estimatedA1c),
                 detail: String(localized: "\(f.number(g.estimatedA1cMmolMol, decimals: 0)) mmol/mol", bundle: .module,
                                comment: "Under GMI or eA1c in %: the same value in mmol/mol (IFCC)")),
            ]
        }

        let i = summary.insulin
        let insulin: [OverviewMetric] = [
            (label: String(localized: "Total daily dose", bundle: .module, comment: "Statistic label: average insulin per day, basal and bolus"),
             value: f.insulin(i.averageDailyDose),
             detail: i.hasDaysWithoutData && i.daysWithData > 0
                 ? String(localized: "Over \(f.number(i.daysWithData, decimals: 0)) of \(f.number(i.days, decimals: 0)) days", bundle: .module,
                          comment: "Under total daily dose when some days have no insulin records; arguments are the days with insulin data and the days in the report")
                 : nil),
            (label: String(localized: "Programmed basal per day", bundle: .module, comment: "Statistic label: basal the basal schedule would deliver per day"),
             value: i.averageDailyProgrammedBasal.map(f.insulin) ?? "–",
             detail: i.averageDailyProgrammedBasal == nil
                 ? String(localized: "No basal schedule", bundle: .module, comment: "Under programmed basal when the app supplied no basal schedule")
                 : programmedBasalDetail),
            (label: String(localized: "Delivered basal per day", bundle: .module, comment: "Statistic label: basal actually delivered per day, temp basals and suspensions included"),
             value: f.insulin(i.averageDailyBasal),
             detail: deliveredBasalDetails(f).isEmpty ? nil : deliveredBasalDetails(f).joined(separator: " · ")),
        ]
        return (glucose, insulin)
    }

    /// How much of the period the glucose numbers rest on, for the overview: the share of time
    /// with sensor glucose, and the minimum when it is below it. `nil` without sensor data.
    public func overviewCoverage(_ f: ReportFormatter) -> OverviewMetric? {
        guard let g = summary.glucose else { return nil }
        return (label: String(localized: "CGM coverage", bundle: .module, comment: "Statistic label: share of time with sensor readings"),
                value: f.percent(g.coverage, decimals: 0),
                detail: hasLowGlucoseCoverage
                    ? String(localized: "below the \(f.percent(minimumGlucoseCoverage, decimals: 0)) minimum", bundle: .module,
                             comment: "After the CGM coverage on the overview when it is too low; the argument is the minimum coverage as a percentage")
                    : nil)
    }

    /// What stands under "Programmed basal per day": which basal schedule the number rests on.
    private var programmedBasalDetail: String {
        switch basalScheduleSource {
        case .current:
            return String(localized: "Today's basal schedule, for the whole period", bundle: .module,
                          comment: "Under programmed basal when only the schedule in force now is known")
        case let .history(changes, _) where !changes.isEmpty:
            return String(localized: "Basal schedule in force at the time (changes: \(changes.count))", bundle: .module,
                          comment: "Under programmed basal when the schedule changed during the report; the argument is how many times")
        case .history, .none:
            return String(localized: "Basal schedule", bundle: .module, comment: "Under programmed basal: where the number comes from")
        }
    }

    /// `units` of insulin as a share of all insulin: "21% of total daily dose". `nil` without insulin.
    public func shareOfTotalDailyDose(_ units: Double, _ f: ReportFormatter) -> String? {
        let total = summary.insulin.totalUnits
        guard total > 0 else { return nil }
        return String(localized: "\(f.percent(units / total, decimals: 0)) of total daily dose", bundle: .module,
                      comment: "Under delivered basal, or manual, automatic or external bolus: that insulin as a share of all insulin")
    }

    /// What stands under "Delivered basal per day", on the overview and the Insulin page: basal as
    /// a share of all insulin, then delivered as a share of programmed when there is a basal
    /// schedule. Both are named, so neither percentage is taken for the other. Empty without insulin.
    public func deliveredBasalDetails(_ f: ReportFormatter) -> [String] {
        let i = summary.insulin
        guard let share = shareOfTotalDailyDose(i.basalUnits, f) else { return [] }
        guard let delivered = i.deliveredBasalFraction else { return [share] }
        let programmed = String(localized: "\(f.percent(delivered, decimals: 0)) of programmed", bundle: .module,
                                comment: "Under delivered basal: delivered as a share of programmed basal")
        return [share, programmed]
    }
}
