# AIDReportKit

A Swift package that builds the **AID Therapy Report** for open-source automated insulin delivery
apps: **Loop**, **Trio** and **LoopFollow**. It reads glucose, insulin and carbs from each app's own
store, from **Nightscout**, or from **Apple Health**, checks the data, and produces the same numbers
and the same report everywhere.

- **The report:** [`Docs/sample-report.pdf`](Docs/sample-report.pdf) shows the seven default pages
  on synthetic data. [`Docs/report-pages.md`](Docs/report-pages.md) lists what is on each page.
- **Output:** a multi-page PDF, Markdown, JSON and CSV.
- **In the app:** `ReportExportView` is a ready-made export sheet with range, page selection and
  saved presets.

## How it works

```
            ┌──────────── TherapyDataSource ────────────┐
 Loop stores │  Trio Core Data │ LoopFollow │ Nightscout │ Apple Health │ Merged(…)
            └──────────────────────┬────────────────────┘
                                   ▼
                      TherapyDataset (mg/dL, absolute units)
                                   │
         DatasetValidator ─────────┤  issues on the raw data (errors / warnings / notes)
                                   ▼
         DatasetSanitizer          dedupe, drop implausible, end superseded temp basals,
                                   fill basal gaps from the schedule
                                   ▼
         StatsAggregator           summary · per day · time of day (AGP)
                                   ▼
         TherapyReport ──► Markdown · JSON · CSV · multi-page PDF
```

## Products

| Product | What it contains | Depends on |
| --- | --- | --- |
| `AIDReportKit` | Models, `TherapyDataSource`, merging, basal timeline, statistics, validation, report definitions/presets, Markdown/JSON/CSV | Foundation only |
| `AIDReportNightscout` | Nightscout v1 entries/treatments/profile parser and HTTP source | AIDReportKit |
| `AIDReportHealthKit` | Apple Health source (blood glucose, insulin delivery, carbohydrates) | AIDReportKit, HealthKit |
| `AIDReportUI` | A4/Letter multi-page PDF, one page per section, and `ReportExportView`, the report builder sheet the apps present (SwiftUI + Charts, iOS 16+) | AIDReportKit |
| `AIDReportTesting` | Deterministic synthetic data, in-memory source, adapter conformance checks | AIDReportKit |

## Add it to an app

The package never imports LoopKit, Trio's Core Data model or LoopFollow types. Each app adds the
package and a small adapter of its own.

1. Add the package as a git submodule, pinned to a commit like the app's other submodules:

   ```sh
   git submodule add https://github.com/codebymini/AIDReportKit.git AIDReportKit
   ```

2. In Xcode, add it as a local package at `AIDReportKit` and link the products the app needs.
3. Add the app's adapter from [`Integrations/`](Integrations/README.md), which also covers the
   export button and the notes per app.

If the app formats its sources in a build phase, leave `AIDReportKit` out of it, as for other
submodules.

## Quick start

```swift
import AIDReportKit
import AIDReportNightscout
import AIDReportHealthKit

let nightscout = NightscoutTherapyDataSource(
    configuration: NightscoutConfiguration(baseURL: siteURL, token: token)
)
let health = HealthKitTherapyDataSource()
try await health.requestAuthorization()

// Glucose fills gaps across sources; insulin and carbs come whole from the first
// source that has data, so nothing mirrored between Nightscout and Health counts twice.
let source = MergedTherapyDataSource([nightscout, health])

let definition = ReportDefinition(
    name: "Endo visit",
    range: .threeMonths,
    sections: [.overview, .glucoseDistribution, .glucoseDailyOverlay,
               .insulinTotalDailyDose, .carbsTotals, .dataQuality]
)
let profile = try await nightscout.profile()
// Every basal schedule the site has had over the period, so days before a change are counted
// with the schedule in force then. Without it the report uses today's schedule and says so.
let history = try? await nightscout.basalScheduleHistory(in: definition.range.resolve())
// The header a follower can read from the site: the looping app and version, the pump and CGM
// when the app uploads them, and its loop mode (Loop's closed loop and dosing strategy, Trio's
// dosing mode). Without a looping app's device status the header names the follower.
let device = try? await nightscout.deviceInfo()
let metadata = (device ?? NightscoutDeviceInfo()).metadata(follower: "LoopFollow", followerVersion: "9.0")
// Dates and times as the reader's phone writes them (region, 12- or 24-hour clock).
let options = ReportOptions(basalSchedule: profile.basalSchedule, basalScheduleHistory: history,
                            therapySettings: profile.therapySettings, metadata: metadata, locale: .current)
let report = try await AIDReport.generate(definition, from: source, options: options)

let markdown = MarkdownReportRenderer().render(report)
let json = try JSONReportRenderer().render(report)
let csv = CSVExporter().daily(report)
let pdfURL = try PDFReportExporter.export(report)   // import AIDReportUI
```

## Building a report

- **`ReportSection`** is the catalogue of pages a report can contain. Case order is the page
  order. Each section has a category, a short `menuTitle` and a minimum span (by-day pages need
  at least two days). See [`Docs/report-pages.md`](Docs/report-pages.md).
- **`ReportDefinition`** is a name (for the preset; not printed), a `ReportRange` and an ordered
  list of sections. Renderers emit one section or page per entry, in order.
- **`ReportRange`** is a rolling window ending now (day, week, two weeks, month, three months) or
  a custom interval.
- **`ReportPreset` / `ReportPresetStore`** are saved definitions for recurring reports. Back the
  store with the host's own storage, or use `JSONFileReportPresetStore`.
- **`ReportOptions`** carries what the data alone cannot tell: the basal schedule, the therapy
  settings, and `ReportMetadata` (patient name, hardware, software and key settings) so a printed
  report stands on its own.
- **`ReportExportView`** is the export sheet: a segmented range, an "Include" list where each
  category expands to per-page toggles, "Save as Preset…", and an Export button that asks for
  the patient name before building the PDF. By-day pages are disabled for the one-day range.
  Hosts can pass their own sheet background (`background:`) and the ranges they can honour
  (`ranges:`). Loop's stores keep 7 days, so it passes `ReportRange.presets(within:)` and offers
  day and week only.
- **`PDFReportExporter`** renders one page per section with a shared header and footer, A4 or
  US Letter, always in light appearance. Hosts can add their own SwiftUI pages wrapped in
  `ReportPage`.

## Statistics

All glucose values are mg/dL internally; `GlucoseUnit` converts only for display.

| Metric | Definition |
| --- | --- |
| Time in ranges | Share of sensor readings: very low < 54, low 54–< 70, in range 70–180, high > 180–250, very high > 250 mg/dL; tight range 70–140 (2019 international consensus; thresholds configurable) |
| Mean, SD, CV | Sample SD (n − 1); CV = SD / mean (target ≤ 36%) |
| GMI | 3.31 + 0.02392 × mean mg/dL |
| eA1c | (mean mg/dL + 46.7) / 28.7 (ADAG), and in mmol/mol 10.929 × (eA1c − 2.152) |
| GRI | 3.0 × (VLow + 0.8 × Low) + 1.6 × (VHigh + 0.5 × High), capped at 100, zones A–E |
| CGM coverage | Share of 5-minute slots with at least one reading |
| AGP | 5/25/50/75/95 percentiles by time of day |
| Insulin | Total daily dose, basal, bolus split manual / automatic / external, programmed vs delivered basal |
| Nutrition | Carbs, fat and protein per day; carb entries |

The rules behind these (which clock a report keeps, partial days, programmed vs delivered basal,
how Nightscout is read) are in [`Docs/statistics.md`](Docs/statistics.md).

## Validation

`DatasetValidator` runs on the **raw** data so adapter and data problems are reported, not hidden.
Issues carry a stable `ValidationCode`, severity and timestamp; the report keeps them alongside the
statistics. Add host-specific rules by conforming to `ValidationRule`.

| Code | Severity | Meaning |
| --- | --- | --- |
| `glucose.likelyMmolL` | error | Median below 30: mmol/L values delivered as mg/dL |
| `glucose.implausibleValue` | error | Outside 20–600 mg/dL |
| `glucose.duplicate` | warning | Same sourceID, or same value < 30 s apart |
| `glucose.rateOfChange` | warning | > 6 mg/dL/min between consecutive readings |
| `glucose.gap` / `glucose.lowCoverage` | info / warning | Sensor gaps > 15 min; coverage < 70% |
| `insulin.negative` / `insulin.endBeforeStart` | error | Malformed doses |
| `insulin.bolusAboveMax` / `insulin.basalRateAboveMax` | warning | > 25 U bolus, > 10 U/h basal |
| `insulin.basalOverlap` | warning | Temp basals not ended when superseded |
| `insulin.lowBasalCoverage` | warning | Basal records cover < 90%: provide a `BasalSchedule` |
| `carbs.negative` / `carbs.aboveMax` / `carbs.duplicate` | error / warning | |
| `dataset.futureTimestamp` | error | Clock or time-zone problem |
| `dataset.shortSpan` | info | Under 14 days |

All limits live in `ValidationConfiguration`.

## Testing

```sh
xcrun swift test                                                    # macOS
AIDREPORT_PDF_OUTPUT=/tmp/sample.pdf xcrun swift test --filter PDF  # also writes a sample PDF
```

`Tests/AIDReportEndToEndTests` runs one hand-computed two-day scenario (`GoldenScenario.swift`,
every expected number is derived in comments) through the whole pipeline: pump-history,
Nightscout (paged fake server), Apple Health and merged sources must all produce the same
statistics, dirty input must not change them, and the Markdown, CSV, JSON and PDF output must
show them. Change a calculation and these tests tell you which reader-visible number moved.

Host apps can use `AIDReportTesting` in their own test targets:

```swift
import AIDReportTesting

func testTrioAdapterConformance() async throws {
    let failures = try await AdapterConformance.check(TrioTherapyDataSource(context: testContext, displayUnit: .mgdL),
                                                      interval: lastWeek)
    XCTAssertEqual(failures, [])
}
```

`SyntheticTherapyGenerator(seed:days:)` produces a deterministic, realistic dataset (CGM with daily
rhythm and meal excursions, meal boluses, 30-minute loop temp basals, SMBs) that validates cleanly.

## Localization

Every user-facing string (export sheet, PDF pages, section and range names, validation messages,
Markdown report) comes from a String Catalog inside the package, so one translation serves Loop,
Trio and LoopFollow. The catalogs are `Sources/<target>/Resources/Localizable.xcstrings` for
`AIDReportKit`, `AIDReportUI` and `AIDReportNightscout`.

- **Adding a string:** `String(localized: "…", bundle: .module, comment: "context for translators")`.
  Always pass `bundle: .module` (a SwiftUI `Text("…")` literal would look in the *app's* catalog)
  and a comment. Chart plot labels go through `plotLabel(_:)` so they stay out of the catalog.
- **Updating catalogs:** `Scripts/update-string-catalogs.sh` extracts the strings and merges the
  keys into each catalog, keeping existing translations.
- **Translating:** import the `.xcstrings` files into Crowdin (Trio) or Lokalise (Loop) like the
  apps' own catalogs, or edit them in Xcode. `StringCatalogTests` fails if a key lacks a comment,
  a key is stale, or a translation changes the placeholders (`%@`, `%lld`).
- **At runtime:** Xcode compiles the catalogs into each package resource bundle when building the
  app; hosts need no setup. Command-line builds only copy the catalog, so the tests run in
  English.
- **Not yet localized:** numbers and dates use fixed formats (`yyyy-MM-dd`, `6.8%`). CSV and JSON
  exports are machine-readable and stay English by design.

## Requirements

Swift 5.9+, iOS 15 (PDF: iOS 16), macOS 13, watchOS 8 (no PDF).
