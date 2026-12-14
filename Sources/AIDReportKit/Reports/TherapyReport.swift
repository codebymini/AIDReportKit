import Foundation

/// A fully computed report: what renderers (Markdown, JSON, CSV, PDF) consume.
public struct TherapyReport: Hashable, Codable, Sendable {
    /// 2: `dayPeriods` and `settings` added.
    /// 3: `dailyTraces` added; the `glycemiaRiskIndex` section is gone (GRI is on the overview).
    /// 4: glucose statistics weigh time (five-minute slots), per-day insulin and carb averages
    ///    divide by `daysWithData`; `minimumGlucoseCoverage` and `basalScheduleSource` added.
    /// 5: `dayPeriods` carry their mean glucose.
    /// 6: insulin statistics carry `basalSuspendedDuration`; the `ambulatoryGlucoseProfile`
    ///    section is gone (the AGP is on the overview); `locale` added.
    public static let currentSchemaVersion = 6

    public var schemaVersion: Int
    public var definition: ReportDefinition
    public var interval: DateInterval
    public var generatedAt: Date
    public var source: DataSourceInfo
    public var metadata: ReportMetadata
    public var thresholds: GlucoseThresholds
    public var summary: TherapySummary
    public var daily: [DailySummary]
    public var agp: AGPProfile
    /// Time in ranges for night, morning, afternoon and evening, all days overlaid.
    public var dayPeriods: [DayPeriodRanges]
    /// Each day's sensor glucose by time of day, for the daily overlay; days without readings are left out.
    public var dailyTraces: [DailyGlucoseTrace]
    /// Issues found in the raw data, before sanitizing.
    public var validation: ValidationReport
    /// The first and last data point the statistics rest on; `nil` when there is no data.
    public var dataSpan: DataSpan?
    /// Basal rates, carb ratios, ISF, targets and other settings in force when the report was
    /// made; `nil` when the app supplied none.
    public var settings: TherapySettingsSnapshot?
    /// CGM coverage below this (a fraction; 0.70 by consensus) puts a warning on the glucose pages.
    public var minimumGlucoseCoverage: Double
    /// Which basal schedule programmed basal and filled basal gaps rest on.
    public var basalScheduleSource: BasalScheduleSource
    /// How dates and times are written: the reader's region and 12- or 24-hour clock, as the
    /// host passed them (`ReportOptions.locale`). `nil` writes them as "2026-01-31 14:05".
    public var locale: Locale?

    public var displayUnit: GlucoseUnit { source.displayUnit }

    /// The same for every report, whichever app made it and whatever preset it came from: the app
    /// is named under Software in the header, and a preset's name is only for finding it again.
    public var title: String {
        String(localized: "AID Therapy Report", bundle: .module, comment: "Report title, at the top of every PDF page and of text exports")
    }

    /// The definition's sections in order, minus those that do not fit the interval.
    public var renderableSections: [ReportSection] {
        let unsupported = Set(definition.unsupportedSections(for: interval))
        return definition.sections.filter { !unsupported.contains($0) }
    }
}

/// Where the basal schedule behind programmed basal and filled basal gaps comes from.
public enum BasalScheduleSource: Hashable, Codable, Sendable {
    /// The app supplied no schedule: no programmed basal, no gaps filled.
    case none
    /// One schedule, the one in force when the report was made, used for the whole period.
    /// Wrong for the days before it was last changed.
    case current
    /// The schedule in force at each time. `changes` are the times it changed inside the
    /// period; `knownFromStart` is `false` when the earliest known schedule starts inside the
    /// period and is assumed for the time before it.
    case history(changes: [Date], knownFromStart: Bool)
}

public struct ReportOptions: Sendable {
    public var thresholds: GlucoseThresholds
    public var validation: ValidationConfiguration
    /// Extra host-specific rules run after the standard ones.
    public var additionalRules: [any ValidationRule]
    /// Fills basal gaps (needed for Trio and Nightscout, which only record temp basals) and is
    /// the programmed basal reports compare delivered basal with.
    public var basalSchedule: BasalSchedule?
    /// The basal schedule over time, when the host knows it (Nightscout keeps every profile
    /// record). Used instead of `basalSchedule` for filling gaps and for programmed basal, so
    /// days before a schedule change are counted with the schedule in force then.
    public var basalScheduleHistory: BasalScheduleHistory?
    /// Carb ratios, ISF, targets and other settings printed on the Settings page.
    /// The basal schedule above is shown with them.
    public var therapySettings: TherapySettingsSnapshot?
    public var agpBucketMinutes: Int
    public var metadata: ReportMetadata
    /// How the report writes dates and times. Pass the reader's (`Locale.current`) so they read
    /// as everywhere else on their phone, 12- or 24-hour clock included. `nil` writes them as
    /// "2026-01-31 14:05" whatever the device's settings.
    public var locale: Locale?

    public init(
        thresholds: GlucoseThresholds = .consensus,
        validation: ValidationConfiguration = ValidationConfiguration(),
        additionalRules: [any ValidationRule] = [],
        basalSchedule: BasalSchedule? = nil,
        basalScheduleHistory: BasalScheduleHistory? = nil,
        therapySettings: TherapySettingsSnapshot? = nil,
        agpBucketMinutes: Int = 60,
        metadata: ReportMetadata = ReportMetadata(),
        locale: Locale? = nil
    ) {
        self.thresholds = thresholds
        self.validation = validation
        self.additionalRules = additionalRules
        self.basalSchedule = basalSchedule
        self.basalScheduleHistory = basalScheduleHistory
        self.therapySettings = therapySettings
        self.agpBucketMinutes = agpBucketMinutes
        self.metadata = metadata
        self.locale = locale
    }

    /// The settings a report prints: `therapySettings` with the basal schedule filled in.
    var reportedSettings: TherapySettingsSnapshot? {
        var settings = therapySettings ?? TherapySettingsSnapshot()
        if settings.basalSchedule == nil {
            settings.basalSchedule = basalSchedule ?? basalScheduleHistory?.current
        }
        return settings.isEmpty ? nil : settings
    }
}

/// Validate (raw) → sanitize → aggregate.
public struct ReportBuilder: Sendable {
    public var options: ReportOptions

    public init(options: ReportOptions = ReportOptions()) {
        self.options = options
    }

    public func build(_ definition: ReportDefinition, from raw: TherapyDataset, now: Date = Date()) -> TherapyReport {
        let validator = DatasetValidator(
            rules: DatasetValidator.standardRules + options.additionalRules,
            configuration: options.validation
        )
        var validation = validator.validate(raw, now: now)
        if options.basalSchedule != nil || options.basalScheduleHistory != nil {
            // Gaps are filled from the schedule, so low raw coverage no longer skews totals.
            validation.issues.removeAll { $0.code == .insulinLowBasalCoverage }
        }

        var clean = DatasetSanitizer(
            configuration: options.validation,
            basalSchedule: options.basalSchedule,
            basalScheduleHistory: options.basalScheduleHistory
        ).sanitize(raw, now: now)
        // Time that has not happened yet is not missing data: statistics run up to `now`.
        if raw.interval.end > now, now > raw.interval.start {
            clean = clean.restricted(to: DateInterval(start: raw.interval.start, end: now))
        }
        let aggregator = StatsAggregator(
            thresholds: options.thresholds,
            timeZone: raw.source.timeZone,
            agpBucketMinutes: options.agpBucketMinutes,
            basalSchedule: options.basalSchedule,
            basalScheduleHistory: options.basalScheduleHistory
        )
        let scheduleSource: BasalScheduleSource
        if let history = options.basalScheduleHistory {
            scheduleSource = .history(changes: history.changes(in: raw.interval), knownFromStart: history.isKnown(at: raw.interval.start))
        } else {
            scheduleSource = options.basalSchedule == nil ? .none : .current
        }

        return TherapyReport(
            schemaVersion: TherapyReport.currentSchemaVersion,
            definition: definition,
            interval: raw.interval,
            generatedAt: now,
            source: raw.source,
            metadata: options.metadata,
            thresholds: options.thresholds,
            summary: aggregator.summary(clean),
            daily: aggregator.daily(clean),
            agp: aggregator.agp(clean),
            dayPeriods: aggregator.dayPeriods(clean),
            dailyTraces: aggregator.dailyTraces(clean),
            validation: validation,
            dataSpan: clean.dataSpan,
            settings: options.reportedSettings,
            minimumGlucoseCoverage: options.validation.minimumGlucoseCoverage,
            basalScheduleSource: scheduleSource,
            locale: options.locale
        )
    }
}

/// Entry point for hosts.
public enum AIDReport {
    /// Fetches `definition.range` from `source` and builds the report.
    public static func generate(
        _ definition: ReportDefinition = .standard,
        from source: some TherapyDataSource,
        options: ReportOptions = ReportOptions(),
        now: Date = Date()
    ) async throws -> TherapyReport {
        let raw = try await source.dataset(in: definition.range.resolve(now: now))
        return ReportBuilder(options: options).build(definition, from: raw, now: now)
    }
}
