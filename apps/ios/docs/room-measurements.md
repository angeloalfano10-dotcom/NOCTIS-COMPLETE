# NOCTIS room measurements: what the numbers mean

The clock sends **one byte per 30-second interval**, not raw sleep audio. The upper nibble represents the relative level in steps of 2 dB above an adaptive background; the lower nibble counts bursts. `FF` means unavailable, including time when the microphone could not provide sufficient data. `00` is a real quiet reading. This is not a calibrated sound-pressure meter. A steady fan can become part of the baseline.

## What to display

- **Coverage** = duration of usable intervals / elapsed tracking duration. It is not the fraction of time someone slept, a confidence score or a measure of continuously sampled seconds. Double imports count once. Reject invalid levels, clip the last interval to session end, and never bridge gaps.
- **Quiet time** = combined duration of intervals below the 10 dB relative threshold with no burst. A louder period is a run of one or more adjacent active intervals. Someone else in the room, passing traffic or an open window can produce this activity. It is not an awakening. The longest quiet stretch ends on a gap or activity.
- **Report policy**: require ten minutes of usable intervals for a summary. For weekly comparisons require at least 30 minutes observed and at least 80% coverage. Among multiple qualifying sessions ending on the same local date, select the one with the greatest observed duration, not the one with the most quiet time. A fully measured noisy night contributes zero quiet time; a half-missing night contributes **nothing** to the average. The thresholds are display rules, not medical thresholds. Compare two weeks only when each has at least three qualifying nights.
- **Apple Health**: optional, read-only, separate from room observations. Intersect each record with the NOCTIS session; union overlapping sleep intervals independently from in-bed intervals. An absent category is not estimated. [Apple describes the overlapping categories](https://developer.apple.com/documentation/healthkit/hkcategoryvaluesleepanalysis).

## Repeatable checks

Run `swift test --filter RoomMeasurementTests` in `Packages/NoctisCore`. Fixtures cover all 256 wire values, missing gaps, coverage boundaries, duplicate/out-of-window imports, partial final intervals, weekly selection and overlapping external records. No private recordings or user accounts are needed.

For a hardware trial, use a fixed bedside position and synthetic room sounds, with timed event markers instead of stored audio. Repeat quiet, fan, isolated bursts, sustained music, clock playback and microphone-unavailable intervals. Include restart and delayed sync. Match sent and received slots one-for-one. Report false active intervals per quiet hour, burst-containing intervals detected / scripted burst intervals, and unavailable intervals correctly marked as missing. Check long gaps split sound periods and that the clock does not count its own alarm. Report per room and device, not just one pooled score. Do not claim a change in human sleep accuracy based on this bench test.

## How far the sleep stages can be trusted

The app shows estimated stages (`SleepStages.swift`), worked out from when noise happened and how sleep usually runs through a night. They are always called an estimate, a loud or patchy night is not read at all, and there is no score. The research below is why the words stay careful.

[Dafna et al., 2015](https://pmc.ncbi.nlm.nih.gov/articles/PMC4339734/) trained a breathing-sound model against simultaneous polysomnography. In validation it identified 92.2% of sleep intervals but only 56.6% of awake intervals. [HomeSleepNet, 2023](https://www.jmir.org/2023/1/e46216/) used richer smartphone audio and extensive training, achieving 76.2% three-class accuracy on its own home test set. Neither result validates NOCTIS's single-byte measurements.

To pursue sleep/wake inference later, first evaluate new locally calculated, non-reconstructable acoustic features in a consented, independently reviewed study against synchronized polysomnography. Hold out entire people, rooms and devices; report wake recall, sleep recall, balanced accuracy, total-time error, bias and limits of agreement alongside unusable-data rates. Do not label quiet as sleep, room noise as a wake-up, or wearable estimates as clinical ground truth.
