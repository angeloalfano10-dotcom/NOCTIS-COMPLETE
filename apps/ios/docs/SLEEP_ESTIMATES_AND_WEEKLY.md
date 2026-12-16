# Credible Sleep Estimates (#06) & Weekly Sleep Review (#18)

## 1. Room-Sound Semantics & Missing (`0xFF`) Handling (#06)

Every 30-second interval returned by NOCTIS is classified into `RoomSampleState`:
- `.quiet`: observed slice with `level < SleepEpoch.quietLevelThreshold` (`10`) and `movements == 0`.
- `.disturbed`: observed slice with short sound bursts (`movements > 0`) or elevated room sound (`level >= 10`).
- `.missing`: missing (`0xFF`) bytes returned by the board and omitted when decoding `SleepEpoch`.

Critical guarantees in `Sleep.swift` (`SleepNight`):
1. Missing (`0xFF`) slots stay `.missing` and **never** contribute to `observedQuietTime`, `asleep`, or `isValidForReview`.
2. `SleepNight.isSoundOnly` defaults to `true` (including all decoded legacy nights unless explicitly flagged otherwise). Sound-only reports return `0` for `.deep` and `.rem`, empty `runs`, and never render Deep / REM / Dream stage claims in `NightReport`, `RoomSoundChart`, `SleepTab`, or `TonightTab`.
3. Legacy `SleepSound` tags (`snoring`, `talking`, `coughing`) remain readable under a clearly separated `"Legacy sound labels"` section in `NightReport` without inventing medical claims.
4. Onboarding (`SetupView.swift`), bedtime promise (`DeviceTab.swift`), and `HowItWorks` (`SleepTab.swift`) explain clearly that NOCTIS estimates rest from room sound alone and does not measure sleep stages or diagnose sleep conditions.

### Fixture Definitions for Angelo (#14 Handoff)

Defined in `Packages/NoctisCore/Sources/NoctisCore/SleepFixtures.swift` (`SleepNightFixtures`):

| Fixture | Span | Observed Quiet | Disturbances | Missing (`0xFF`) | Valid for Review |
| --- | --- | --- | --- | --- | --- |
| `SleepNightFixtures.silent(start:)` | `8 h` (`960` slots) | `8 h` (`960` slots) | `0` | `0` | `true` |
| `SleepNightFixtures.noisy(start:)` | `8 h` (`960` slots) | `< 8 h` (`quiet` interspersed with bursts) | `>= 192` bursts / elevated slots | `0` |Depends on quiet slots |
| `SleepNightFixtures.partial(start:)` | `8 h` (`960` slots) | `5 h` (`600` slots) | `>= 0` (2h missing window excluded) | `2 h` (`240` slots) | `true` (`observedQuietTime = 5h`) |
| `SleepNightFixtures.allMissing(start:)` | `8 h` (`960` slots) | `0` (`0` slots) | `0` | `8 h` (`960` slots) | `false` (`hasObservedData = false`) |

### Website Copy Updates (`Nickx777/offhours-website`)
Submitted in a separate reviewable branch/PR (`ben/sleep-and-identity`) on `Nickx777/offhours-website`:
- Updated `public/details.html` spec rows, FAQ copy, disclaimer, and JSON-LD `FAQPage` structured data so sleep estimates are consistently described as rough room-sound observations (not measurements, not brain-stage tracking, and not a medical device), verified by `sleep-faq.test.mjs`.

---

## 2. Weekly Sleep Review (#18)

Implemented in `Packages/NoctisCore/Sources/NoctisCore/SleepReview.swift` and rendered by `App/NOCTIS/Screens/Sleep/WeeklyReviewCard.swift`:

- **Documented local date rule (`WakeDateRule`)**: each completed valid night (`isValidForReview == true`) is grouped under the local calendar date (`year`, `month`, `day`) on which the session ended (`night.end`) in the active `Calendar`. Stepping across days uses `Calendar.date(byAdding: .day, ...)` to handle midnight crossings, DST transitions, and time-zone changes.
- **Duplicate import deduplication**: duplicate imports sharing the same session start timestamp or wake date collapse cleanly to a single entry (preferring the higher observed sample count), keeping averages accurate. Please ask Angelo to replay `#14` imports against `WeeklySleepReview.build(from:endingOn:calendar:)`.
- **Missing-night exclusion**: missing days remain empty in the 7-day bar chart and never reduce or pad `averageEstimatedDuration`.
- **Week-over-week comparison threshold (`WeekComparison`)**: compares the current 7-day average against the preceding 7-day window only when **both** weeks have at least `WeeklySleepReview.minimumNightsForComparison` (`3`) valid nights; otherwise shows `.limitedData(reason:)` explicitly.
- **Neutral observation**: `WeeklySleepReview.neutralSuggestion` summarizes observed consistency, missing nights, or start-time spread with zero medical claims.

### Sample Review Fixtures (`SampleSleep`)
- `SampleSleep.fullWeek(endingOn:)` -> 14 nights (`sleepFullWeek` UI demo)
- `SampleSleep.partialWeek(endingOn:)` -> `6 h` + `8 h` valid nights = `7 h` average across 2 valid nights + `.limitedData` comparison (`sleepPartialWeek` UI demo)
- `SampleSleep.emptyWeek()` -> 0 nights (`sleepEmptyWeek` UI demo)
