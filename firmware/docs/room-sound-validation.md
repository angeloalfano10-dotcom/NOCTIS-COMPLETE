# Room sound, not sleep stages

NOCTIS stores a relative room-sound level and small burst count for each 30-second slice. A slice is excluded if fewer than 24 distinct one-second observations were present. Catch-up ticks cannot increase coverage; completely elapsed, unsampled windows stay missing. Audible speaker output suppresses room sampling briefly so a NOCTIS alarm or voice response isn't represented as room activity. The packed report is unchanged: `FF` is missing and not quiet. Peaks are relative to the room's rolling noise floor, not a calibrated sound-pressure reading.

The clock's morning card now uses observations from a recent completed tracker session, instead of inferring "time asleep" from when the display dimmed. Quiet is the proportion of **observed** time under the board's relative threshold with no detected burst. Unknown periods are excluded; quiet does not identify a sleeping person, sleep stage, snore, apnea, or other health condition. The app can show Health/Watch measurements separately.

## Acceptance on an actual clock

1. In a quiet room, begin tracking on the clock. Keep a second known-audible event marker (a phone timer with sound off, logging times only). Make controlled audible events in marked windows and verify the report against the marker times.
2. Repeat with the clock playing a sound, with a fan/road noise, and at different microphone distances. A NOCTIS sound should not increase reported room noise; verify missing coverage if it occupies most of a slice.
3. Temporarily interrupt input, then restore it. Verify missing periods do not improve the quiet percentage.
4. Repeat with separate nights and check the recorded response across multiple devices. Treat audio-only sleep/wake as future research, not a shipping claim. Any staging claim requires a separate reference validation study, not comparison to another consumer score.

The bench acceptance above is not an accuracy claim. See [AASM statement on validation of consumer sleep technology](https://pmc.ncbi.nlm.nih.gov/articles/PMC5940440/) and [primary study of staged sleep from spectral data validated against polysomnography](https://pubmed.ncbi.nlm.nih.gov/35783665/). NOCTIS's existing two numbers per interval do not contain the breathing and spectral features used by that study.
