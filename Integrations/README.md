# Integrating AIDReportKit

Each app gets an adapter that maps its own stored types onto `TherapyDataSource`. Adapters live
here, outside `Sources/`, because they compile inside the host app against that app's types
(LoopKit stores, Trio Core Data entities, LoopFollow's settings), and they reach those through
the app's own helpers rather than around them.

| App | Adapter | Reads | History | Basal schedule | Verified against |
| --- | --- | --- | --- | --- | --- |
| Loop | [`Loop/LoopTherapyDataSource.swift`](Loop/LoopTherapyDataSource.swift) | `GlucoseStore`, `DoseStore` (normalized doses), `CarbStore` | 7 days (`Bundle.main.localCacheDuration`), so the sheet offers D and W only | `BasalSchedule(_:)` from `LoopSettings.basalRateSchedule`: scheduled basal is only recorded between pump events | LoopKit/LoopWorkspace `dev` c50b6bb |
| Trio | [`Trio/TrioTherapyDataSource.swift`](Trio/TrioTherapyDataSource.swift), [`Trio/ReportExportSetup.swift`](Trio/ReportExportSetup.swift) | `GlucoseStored`, `PumpEventStored` (+ bolus/tempBasal), `CarbEntryStored` via `CoreDataStack.fetchEntitiesAsync` | 90 days | `BasalSchedule(trioProfile:)` from `Stat.Provider.basalProfile()` (today's profile; Trio keeps no profile history) | nightscout/Trio `dev` 7328085 |
| LoopFollow | [`LoopFollow/LoopFollowStats.swift`](LoopFollow/LoopFollowStats.swift) | Nightscout | Whatever the site holds | From the Nightscout profile | loopandlearn/LoopFollow `dev` 324076b |

Any app can additionally use `NightscoutTherapyDataSource`, `HealthKitTherapyDataSource`, or a
`MergedTherapyDataSource` combining them with its own adapter.

## Current wiring

Trio and LoopFollow each have a `feature/aid-therapy-report` branch: their `dev` plus one commit,
with the package as a git submodule at `AIDReportKit/` pinned to a commit, and the adapter
compiled into the app target. Loop has not been moved to the submodule yet.

| App | Package | Adapter location | Products linked to the app target |
| --- | --- | --- | --- |
| Trio | Submodule `AIDReportKit`, local package `AIDReportKit` in `Trio.xcodeproj`, also listed in `Trio.xcworkspace` | `Trio/Sources/Modules/Stat/TrioTherapyDataSource.swift`, `Trio/Sources/Modules/Stat/StatStateModel+Setup/ReportExportSetup.swift` | AIDReportKit, AIDReportUI |
| LoopFollow | Submodule `AIDReportKit`, local package `AIDReportKit` in `LoopFollow.xcodeproj` | `LoopFollow/Stats/LoopFollowStats.swift` | AIDReportKit, AIDReportNightscout, AIDReportUI |
| Loop | Not yet a submodule. Inside LoopWorkspace the package path from `Loop/Loop.xcodeproj` would be `../AIDReportKit` | `Loop/Loop/Managers/LoopTherapyDataSource.swift` | AIDReportKit, AIDReportUI |

Both Trio and LoopFollow keep their sources in synced folders, so an adapter file needs no entry
in the project file: only the package reference, the product dependencies and the link phase.
[`Scripts/wire-xcode-project.py`](../Scripts/wire-xcode-project.py) makes exactly those edits
(and, for a project without synced folders, the adapter's file and build entries):

```sh
Scripts/wire-xcode-project.py ../Trio/Trio.xcodeproj --target Trio --package-path AIDReportKit \
  --products AIDReportKit,AIDReportUI
```

The copies inside the apps are the ones that compile; the files in this folder are the templates
they were made from. Keep the code in sync when changing an adapter. Trio and LoopFollow run
SwiftFormat as a build phase, which rewrites the copies to house style and replaces the file
header comment, so the essentials are repeated as doc comments on the adapter types.

Trio's SwiftFormat build phase formats everything under the repository root, so the submodule
has to be on its exclude list (`--exclude AIDReportKit` in `scripts/swiftformat.sh`), or every
build rewrites the package's sources.

Trio builds for the iOS 26.1 simulator and LoopFollow for a device with these changes
(Xcode 26.1).

## Export button

Each app opens the shared `ReportExportView` (AIDReportUI): segmented range, an "Include" list
of expanding categories with per-page toggles, saved presets, then Export → patient name prompt → system share sheet. Presets are stored as JSON in the app's
Application Support folder.

| App | Where | Builds the report with |
| --- | --- | --- |
| Loop | Settings → Support → **Statistics Report** (once onboarding is complete) | `DeviceDataManager.makeStatisticsReport`: Loop's stores + basal schedule + therapy settings (`TherapySettingsSnapshot(loop:dosing:displayUnit:)`) + header, read when the report is made |
| Trio | Statistics → share icon, top right. It replaces Trio's own Statistics PDF export (nightscout/Trio#1777), which the branch removes | `Stat.StateModel.makeAIDReport`: Core Data + basal profile + therapy settings from the stored ISF, carb ratio, target and pump settings files and preferences + header |
| LoopFollow | Statistics → share icon next to Refresh (disabled without a Nightscout URL) | `LoopFollowStats.makeReport`: Nightscout + the site profile's basal schedule and settings, on the looper's clock |

## 1. Add the package

Add the package as a git submodule, the way LoopWorkspace and Trio already vendor their kits. A
submodule is pinned to one commit; moving to a newer version of the package is a deliberate bump
of that pin.

```sh
git submodule add https://github.com/codebymini/AIDReportKit.git AIDReportKit
```

Then, in Xcode:

1. Open the app's workspace (`LoopWorkspace.xcworkspace`, `Trio.xcworkspace`,
   `LoopFollow.xcworkspace`).
2. **File → Add Package Dependencies… → Add Local…** and pick the `AIDReportKit` folder.
3. Link the products the app needs to its app target:
   - Loop: `AIDReportKit`, `AIDReportUI` (+ `AIDReportHealthKit` / `AIDReportNightscout` if wanted)
   - Trio: `AIDReportKit`, `AIDReportUI`
   - LoopFollow: `AIDReportKit`, `AIDReportNightscout`, `AIDReportUI`
   - Each app's test target: `AIDReportTesting`

Xcode labels the package "local" because the project refers to it by path; the folder it points
to is the submodule. To work on the package while building an app, edit it in the submodule
folder, push, and commit the new pin in the app.

## 2. Add the adapter

Copy the app's adapter file(s) into the app target. Each file's header lists the wiring it
needs; the short version is:

```swift
let report = try await AIDReport.generate(definition, from: source, options: options)
let pdfURL = try PDFReportExporter.export(report)   // present in a share sheet
```

## 3. Check it

Add a conformance test to the app's test target so mapping mistakes (mmol/L delivered as mg/dL,
unclosed temp basals, double-fetched records) fail in CI rather than in a clinician's report:

```swift
let failures = try await AdapterConformance.check(source, interval: lastWeek)
XCTAssertEqual(failures, [])
```

## Notes per app

- **Localization**: the export sheet and PDF text come from the package's own String Catalogs
  (see the package README). Apps don't add those strings to their catalogs; translations ship with
  the package. Only the app-side entry points are the app's to localize: Loop's "Statistics Report"
  row, the "Export statistics report" accessibility label in Trio and LoopFollow, and LoopFollow's
  Nightscout-not-configured message. (Xcode adds those to the app catalog on build, together with
  unrelated catalog cleanup, so commit just those keys.)
- **Naming**: the carb model is `CarbIntake`, not `CarbEntry`, and the settings model is
  `TherapySettingsSnapshot`, not `TherapySettings`, because LoopKit (used by Loop and Trio) already
  has public `CarbEntry` and `TherapySettings` types and files importing both would be ambiguous.
  No other public AIDReportKit type collides with LoopKit or with types defined in the three apps.
- **Loop**: the stores keep 7 days (`LOOP_LOCAL_CACHE_DURATION_DAYS`); anything older lives only
  in Apple Health. The sheet therefore gets `ReportRange.presets(within:)`, because a longer range
  would average 7 days of insulin and carbs over 30 or 90. `DoseEntry.netBasalUnits` is relative
  to the scheduled rate; the adapter uses `unitsInDeliverableIncrements`, the absolute units
  Loop's own `totalDelivery` sums. Header strings come from Loop (`AutomaticDosingStrategy.title`,
  `Bundle.main.bundleDisplayName`), so renamed builds and translations read right.
- **Trio**: pump history writes a new temp basal each loop cycle without closing the previous one;
  the adapter ends each where the next starts (`BasalTimeline.truncatingOverlaps`). Scheduled-basal
  rows are open-ended markers and are skipped with Trio's own `NSPredicate.notScheduledBasal`. A
  finalized temp basal carries the pump-reported total, already net of suspensions, so it is
  spread over its unsuspended time before the report clips suspended time (as `TDDSetup` does).
  A fat/protein-only meal is stored as a carb entry with 0 g and is not counted as a carb entry;
  FPU carb equivalents (`isFPU`) are tagged and kept out of carb totals. The CGM is named from
  `DeviceCatalog` and the dosing mode by `DosingMode.displayName`. The branch removes Trio's own
  Statistics PDF export (nightscout/Trio#1777) and opens this report from the same button.
- **LoopFollow**: holds only `downloadDays` of data in memory, so reports read Nightscout, with
  the same requests LoopFollow itself makes (token as a query item, no cached responses, the
  profile in force now), plus the site's profile records over the period as the basal schedule
  history. The report keeps the looper's clock (see `reportTimeZone(profile:)`),
  so its days can differ from the Statistics screen, which keeps this device's. It also uses
  the consensus ranges rather than the screen's TIR/TITR/custom setting, and the sample standard
  deviation. Its existing `Stats/` TIR, AGP and GRI calculators can move onto AIDReportKit after
  a parity test on the same data.
