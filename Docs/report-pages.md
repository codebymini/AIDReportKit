# What's on each report page

The PDF has one page per section, in this order. The export sheet preselects the pages marked
**default**; the by-day pages are opt-in and need at least two days. The AGP is on the overview, as large as the page allows; the GRI is a number and a colored line in the overview's GRI tile.
The sheet offers the last day, week, two weeks, month or three months, with two weeks (the period an
AGP is usually read over) preselected when the app keeps that much. Glucose is shown in the
user's unit (mg/dL or mmol/L). Insulin and carbs are per-day averages, never period totals.
Examples below are from 14 days of synthetic data. [`sample-report.pdf`](sample-report.pdf) has the seven default pages; the optional ones are described from the same data with every page switched on.

## On every page

Dates and times are written as the reader's phone writes them when the app passes its locale
(`ReportOptions.locale`): the region's date order and its 12- or 24-hour clock, e.g.
"1/15/2026, 3:05 PM" in the US. Without one they read "2026-01-15 15:05", as in the examples below.

- **Header:**
  - "AID Therapy Report", and the patient name if one was entered. The app is named under Software, and a preset's name is not printed.
  - Category · range, e.g. "Glucose · Last 14 days (2026-01-01 00:00 – 2026-01-15 00:00)".
  - "Generated *date time (GMT+x)* · Source · Units".
  - Three columns:
    - **Hardware:** CGM, pump, device.
    - **Software:** app, version, build date.
    - **Settings:** whatever the app passes (Trio: dosing mode, SMB, UAM, Dynamic ISF; Loop: closed loop, dosing strategy).
- **Footer:** "Not a medical device. Discuss therapy changes with your care team." and "Page *n* of *N*".
- **Partial-day warning:** shown on the pages with per-day values and on Data Quality, when the first or last data point is more than 10 minutes from midnight. Example: "The first day is partial: data starts at …, so that day shows less than a full day."
- **No sensor data:** glucose pages show "No sensor glucose in this period." instead of charts.
- **Everything fits:** the header, the notes and the numbers take the height they need, and the chart below them gives up height for it, so its axis and legend stay above the footer on A4 and US Letter. `PageLayoutTests` renders every page with all its notes on both.

## 1. Overview (default)

Small numbers (14 pt values, 8.5 pt labels, fixed sizes so it reads the same rendered on an iPhone
as on a Mac).

**Notes above the content.** Any page can open with sentences about what its numbers rest on
(`TherapyReport.notes(for:)`): a warning sign and "CGM coverage is 39% of the period, below the
70% needed for reliable statistics…" on the Overview, every glucose page and Data Quality when
coverage is under 70%; the partial-day warning on per-day pages; and, without a sign, how many
days insulin or carbs are averaged over (Insulin and Nutrition pages), which basal schedule
programmed basal uses (Insulin page), and what delivered basal counts (Insulin page): "Delivered
basal is the scheduled basal and temp basals, with suspensions taken off. Automatic boluses (SMBs)
count as bolus."

**Glucose** (five tiles across the page; "CGM coverage 99%" stands at the end of the heading row, followed
by "below the 70% minimum" when it is)

| Tile | Value | Line under it |
| --- | --- | --- |
| Time in range | 72.5% | Below 0.0% · above 27.5% |
| GRI | 22.0 | A flat line from 0 to 100 in the five zone colors, a dot at the score, then "Zone B" |
| CV | 24.7% | SD 38 mg/dL |
| GMI | 7.0% | 53 mmol/mol |
| eA1c | 7.0% | 53 mmol/mol |

- **Time in range bar:** one thin horizontal bar, very low → very high. Under it, each range with its cut-offs and share, e.g. "In range (70–180) 72.5%".
- **AGP:** median with 25–75% and 5–95% bands by time of day, plus the low and high threshold lines, with a legend and a caption that explains the median and the bands. It takes the height the rest of the page leaves; there is no separate AGP page. A report under 14 days opens the page with "An AGP is usually read over 14 days or more. This report covers less."

The GRI is only the number, its zone and the zone's color on the line: no risk grid, no legend and no worked sum, after the reviewers found the grid more than most clinicians need.

**Insulin** (three tiles across the page)

| Tile | Value | Line under it |
| --- | --- | --- |
| Total daily dose | 39.5 U | "Over 10 of 30 days" when some days have no insulin records |
| Programmed basal per day | 19.2 U | "Today's basal schedule, for the whole period", "Basal schedule in force at the time (changes: 2)" with a history, or "No basal schedule" with value "–" |
| Delivered basal per day | 19.0 U | 48% of total daily dose · 99% of programmed |

Under the three tiles, what delivered basal counts, in fewer words than on the Insulin page: "Delivered basal is scheduled and temp basal. Automatic boluses count as bolus."

## 2. Sensor Glucose Distribution (default)

- **Stacked time-in-range bar** with the bands listed beside it in fixed, evenly spaced rows (color dot, range, share), in the same place on every report whatever the shares:
  - Very high (>250)
  - High (>180–250)
  - In range (70–180)
  - Low (54–<70)
  - Very low (<54)
  - Tight range (70–140), listed under the bar.
- **Next to the bar:** mean, median, standard deviation, coefficient of variation, GMI, lowest / highest.
- **"By time of day":** the report's range stands at the right of the heading ("Last 14 days (…)"), as in the page header, since the page has two parts. One full-height stacked bar each for night (00–06), morning (06–12), afternoon (12–18) and evening (18–24), all days overlaid, as wide as the bar above. All four keep their place even when one has no readings. Under each part's hours stands its mean glucose (e.g. "142 mg/dL"). Each range's share is printed inside its segment when the segment is tall enough (6%, or more on a page whose notes make the chart lower); the legend names the ranges. These are the same parts of the day as LoopFollow's statistics.

## 3. Daily Glucose Overlay (default)

- **Chart:** every day's sensor glucose drawn over the others by time of day, midnight to midnight, one line per day, each day in its own color. A line breaks where the sensor was away for more than 20 minutes.
- **Also drawn:** the target range shaded, and the low and high threshold lines. No median or average; that is the AGP page.
- **Legend:** each day's date (MM-dd) with its color, for up to 31 days. Longer periods keep the colors but have no legend.
- **Caption:** says what the lines are and how many days are drawn.
- **Text export:** the number of days only; the chart is in the PDF.

## 4. Glucose Percentiles by Day (by day)

- **Chart:** one box per day.
  - Whisker 5–95%, box 25–75%, dot at the median.
  - Threshold lines.
  - Days labelled on the looper's clock.
- **Caption:** "Per day: whisker 5–95%, box 25–75%, dot median (mg/dL)."
- **No numbers on the page.**

## 5. Sensor Glucose Distribution by Day (by day)

- **Chart:** one 100% stacked bar per day: very low, low, in range, high, very high.
- **No numbers or caption on the page.**

## 6. Average Glucose by Day (by day)

- **Numbers:**
  - Days with data, e.g. "14 of 14".
  - Lowest daily average, with its date.
  - Highest daily average, with its date.
- **Calendar:**
  - One row per week, weekdays starting on the user's first weekday.
  - Each cell holds the date and that day's average glucose, colored by consensus band: green in range, yellow high, red very high, dark red low, grey no data.
  - Week labels on the left.
- **Legend:** each band with how many days fell in it. "Low" only appears when a day was low.
- **Caption:** explains the colors and counts.
- **Low coverage:** days under 50% CGM coverage are marked `*`, with the note "Under 50% CGM coverage that day."

## 7. Nutrition (default)

Carbohydrates, with fat and protein for those who log them. The export sheet lists it as "Total Meals" under "Nutrition".

- **Numbers:**
  - Carbs per day.
  - Median carbs per day, with "Over 12 whole days with entries" under it: partial first and last days and days with nothing logged are left out.
  - Carb entries per day.
  - Average per entry.
  - Largest entry.
  - Fat per day and protein per day, only when any was logged.
  - Fat/protein carb equivalents per day (Trio FPU), only when there are any.
- **Chart:** carbs per day. When fat or protein was logged, three bars side by side per day (carbs orange, fat brown, protein teal) with a legend. They are not stacked, since the grams do not add up to anything useful.
- **Not counted as carb entries:** fat/protein-only meals.

## 8. Insulin (default)

- **Numbers** (named as on the Overview):
  - Total daily dose.
  - Median total daily dose, with "Over 13 whole days" under it: partial first and last days and days without insulin records are left out.
  - Delivered basal per day, with "48% of total daily dose" and "99% of programmed" under it (the second only with a basal schedule).
  - Programmed basal per day ("–" without a basal schedule).
  - Bolus per day.
  - Basal suspended per day, with "Zero temp basals and pump suspensions" under it: the time without basal. Loop and Trio stop insulin with zero temp basals, so pump suspensions alone would read 0 min.
  - Manual bolus per day and automatic bolus per day (SMB), each with its share of total daily dose under it ("42% of total daily dose"); external bolus per day the same way, only when there was any.
- **Chart:** stacked basal + bolus per day.

## 9. Settings (default)

Every setting is on this page.

- **Schedules**, each as one horizontal bar across the day, split where the value changes:
  - Basal rates (U/h, blue), with the range and what the schedule delivers in a day, e.g. "0.70–0.90 · 19.2 U per day".
  - Carb ratios (g/U, orange), with the range.
  - Insulin sensitivity (mg/dL or mmol/L per U, purple), with the range.
  - Glucose targets (green): one value, or low–high.
  - Each part is shaded by its value (darker is higher) and carries the value when it is wide enough; the range covers parts too narrow for a label.
  - A shared hour axis (00:00–24:00 every three hours) above the bars.
- **The app's other settings in groups**, two groups to a row, under the app's own names:
  - **Loop:** Delivery Limits; Glucose Settings (safety limit, pre-meal and workout ranges); Insulin Model; Dosing.
  - **Trio:** Limits; Insulin Model; SMB; Algorithm (dosing mode, UAM, Dynamic ISF, adjustment factor, autosens).
  - **LoopFollow:** whatever the followed site's Nightscout profile holds (insulin action time).
- "Settings in force when the report was made. Changes during the period are not shown."
- **Nothing supplied:** "The app supplied no settings."

## 10. Bolus Distribution (opt-in)

- **Numbers:**
  - Manual bolus per day.
  - Automatic bolus per day.
  - External bolus per day.
  - Boluses per day.
  - Automatic boluses per day.
- **Chart:** stacked manual / automatic (SMB) / external per day.

## 11. Data Quality (default)

- **Numbers:**
  - CGM coverage.
  - Basal record coverage.
  - Errors, warnings and notes from validation (counts only).
- **"No issues found."** when validation found nothing. The individual issues are not listed (removed on purpose).

## Markdown / text export

Same sections in the same order, as tables instead of charts. By-day sections become per-day
tables, and the heatmap becomes one table with a row per week.

## Things to look at in review

These are my notes from putting this list together, not decisions:

- **Repeats of the overview:** CV and SD appear on both the Overview and Sensor Glucose Distribution.
- **Nutrition page title:** the page is "Nutrition", but the export sheet calls it "Total Meals" (Trio's name).
- **External bolus:** "External bolus per day" shows 0.0 U even when there are no external boluses.
- **Pages with only a chart:** Percentiles by Day and Distribution by Day have no numbers.
- **Data Quality:** says how many problems there are, not which ones.
