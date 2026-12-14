# How the numbers are calculated

The formulas are in the [README](../README.md#statistics). This page covers the rules behind
them: which clock a report keeps, what counts as a day, and how insulin, carbs and settings are
read. What each page shows is in [report-pages.md](report-pages.md).

## Units

Glucose is mg/dL inside the package. `GlucoseUnit` converts only for display, with HealthKit's
factor (18.015588, as in Loop and LoopKit).

## Time zone

Days, times of day, midnight and every printed time are on the clock of
`DataSourceInfo.timeZone`, never implicitly the device's.

- Loop and Trio run on the looper's phone, so that is the device time zone.
- A follower passes the looper's: `NightscoutTherapyDataSource.profile()` returns the time zone in
  the site's profile (Trio/AAPS region names, Loop's `ETC/GMT-1`, plain offsets) and
  `usingTimeZone(_:)` applies it.

The header prints it, e.g. `Generated 2026-11-14 23:33 (GMT+1)`.

## Partial days

A rolling range starts and ends mid-day. When the first or the last data point is more than 10
minutes from midnight (on the report's clock), every page with per-day values and the Data
Quality page carry a warning naming the short day(s) (`TherapyReport.partialDayWarning`,
`DataSpan`).

## Glucose

- **Every statistic weighs time, not readings.** Sensor readings are first averaged into
  5-minute slots (`GlucoseSlots`), and time in range, mean, SD, CV, GMI, eA1c, percentiles, GRI,
  the AGP and the ranges by time of day are computed from one value per slot. A 1-minute sensor,
  a change of sensor mid-period or a second uploader therefore does not make part of the period
  count several times. `readingCount` is still the number of readings as delivered.
- **CGM coverage** is the share of 5-minute slots with at least one reading, so it is correct for
  both 1-minute and 5-minute sensors. It is printed beside the Glucose heading on the Overview.
- **Below 70% coverage** (`ValidationConfiguration.minimumGlucoseCoverage`) the Overview, every
  glucose page and the Data Quality page carry a warning (`TherapyReport.lowCoverageWarning`).
  The numbers are still shown: they are what is known, and the warning says how far to trust them.
- **Band boundaries are cut in mg/dL** at 54 / 70 / 180 / 250, whatever unit the report is shown
  in, so time in range does not depend on the display unit. One consequence at the high end:
  180 mg/dL is 9.99 mmol/L, so 181 mg/dL prints as "10.0" and is high.
- **AGP** is the 5/25/50/75/95 percentiles by time of day (60-minute buckets by default) on the
  report's clock. It is drawn small on the Overview and at full size on its own page.
- **Daily overlay** draws each day as its own line from 5-minute slot means
  (`DailyGlucoseTrace`). A line breaks where readings are more than 20 minutes apart.
- **Ranges by time of day** are the time in ranges at night (00–06), in the morning (06–12),
  afternoon (12–18) and evening (18–24), all days overlaid (`TherapyReport.dayPeriods`, the same
  parts of the day as LoopFollow), with the mean glucose of each part from the same five-minute
  slots. They are drawn as four stacked bars on the Sensor Glucose Distribution page, each part's
  mean printed under its hours.
- **GRI** always uses the fixed consensus thresholds, even when the report's own thresholds are
  changed. Zones A–E are the scores up to 20, 40, 60, 80 and 100 (3 × hypo + 1.6 × hyper, capped
  at 100), as in Trio and LoopFollow. The overview draws them as a flat line from 0 to 100 in the
  zones' colors, with a dot at the score.
- **Daily heatmap** has one calendar cell per day, colored by where that day's mean glucose falls
  against the thresholds (consensus cut-offs by default): green in range (70–180), yellow high
  (> 180–250), red very high (> 250), dark red for a day averaging below 70. The band is decided
  on the average as printed (whole mg/dL, or mmol/L to one decimal), so a cell reading "180" or
  "10.0" is always green. The value is printed in every cell, so the page never relies on color
  alone. Days under 50% CGM coverage are marked `*`; days without data are grey.

## Insulin

- **What is counted:** total, basal (scheduled + temp), bolus split into manual, automatic (SMB)
  and external, average daily dose, suspended time and basal record coverage. Basal suspended
  time is the time without basal: pump suspensions and zero temp basals, an overlap of the two
  counted once (`basalSuspendedDuration`).
- **Programmed basal** is what the basal schedule passed in `ReportOptions.basalSchedule` would
  have delivered. It is counted from the first to the last data point, like delivered basal, so a
  period that starts before the data is not read as a shortfall. Without a schedule it is left
  out.
- **Delivered basal** is what was actually given: scheduled and temp basal, net of suspensions.
  The report shows it as a share of total daily dose and as a share of programmed basal.
- **Which schedule.** With `ReportOptions.basalScheduleHistory` each stretch of the period is
  filled and compared with the schedule in force at the time. Nightscout keeps every profile
  record Loop and Trio upload, so `NightscoutTherapyDataSource.basalScheduleHistory(in:)` gives
  LoopFollow that history. Loop and Trio keep none themselves: they pass today's schedule, and
  the report says so under "Programmed basal per day" and on the Insulin page
  (`TherapyReport.basalScheduleSource`, `basalScheduleNote`).

## Nutrition

- Total carbs, entries, and the average per entry and per day.
- Fat and protein per day, for those who log them.
- Trio's fat-protein (FPU) carb equivalents are reported separately and excluded from the totals.
- Only entries with carbs count as carb entries: a fat/protein-only meal (0 g) adds its fat and
  protein but not to the entry count.

## Per-day averages, not totals

Reports show insulin and carbs as per-day averages (dose, basal, bolus, automatic bolus, boluses,
carb grams, carb entries, suspended time), never period totals, so a week and three months read
the same way. The totals stay available on `InsulinStatistics` / `CarbStatistics` and in the JSON
export.

**The averages divide by the days with data, not the days in the period** (`daysWithData`). A
calendar day counts for insulin when it has any insulin record, and for nutrition when it has any
entry. Carbs logged on 2 of 14 days are averaged over those 2 days, and a 30-day report from an
app with 10 days of history averages insulin over 10 days. When days are left out, the page says
how many ("… 2 of 14 days in the period"), and the Overview prints "Over 10 of 30 days" under
total daily dose. A day without carb entries is taken as a day nothing was logged, not a day
without food.

**Medians rest on whole days** (`TherapyReport.wholeDays`, `DailyMedian`). Next to the averages,
the Insulin page prints the median total daily dose over the whole calendar days with insulin
records, and the Nutrition page the median carbs per day over the whole days with entries. A
rolling report's first and last days are partial and are left out, as are days without records;
each page says how many days its median rests on ("Over 13 whole days").

## Therapy settings

`TherapySettingsSnapshot` (passed as `ReportOptions.therapySettings`) holds carb ratios, ISF and
glucose targets by time of day in mg/dL, plus groups of other settings the app formats in its own
words. The Settings page prints all of them with the basal schedule: basal rates, carb ratios,
ISF and targets as bars across the day, then the groups.

They are the settings in force when the report is made: none of the apps keep a history of
changes. Loop maps LoopKit's `TherapySettings`, Trio its stored settings files and preferences,
LoopFollow the followed site's Nightscout profile.

## Mixed units

A dataset delivered wholly in mmol/L is caught by its median and gives no glucose statistics.
Single stray values are caught by their neighbours (`UnitMix`): a sensor reading below 39 mg/dL
is taken as mmol/L when getting to it from the reading next to it is faster than glucose moves,
while the same value read as mmol/L fits. Such readings are reported as errors and left out,
never converted. A low value is not rejected for being low: a fall that glucose can make is kept.

## Reading Nightscout

Nightscout is read the way LoopFollow reads it:

- The token goes as a query item, and responses are never taken from cache.
- The profile is the one in force now (`profiles.json` filtered on `startDate`, falling back to
  the newest record).
- The basal schedule history is every profile record up to the end of the period (at most 200,
  newest first). AAPS "Profile Switch" treatments are not read.
- Pump suspensions are taken from Loop's "Suspend Pump" / "Resume Pump" treatments and from
  Trio's "PumpSuspend" / "PumpResume" notes. One whose resume never reached the site ends at the
  next temp basal.
