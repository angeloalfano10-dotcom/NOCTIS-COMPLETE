# NOCTIS rapid navigation bench test

25 December 2026 · One Waveshare ESP32-S3-Touch-LCD-4B · USB application update only

The clock handled 2,000 individually checked taps in the correct order. Each pass started on the idle face and traversed Clock, Weather, Calendar and the face 250 times. The first pass compared a rotating page against a fresh rendering every fifth cycle. The repeat omitted those extra renders. A separate overload test sent another 200 taps in pairs.

## Release to panel timing

Each cell lists median / 95th percentile / maximum in milliseconds. The board measures from a synthetic release sampled by the real touch task to the panel acknowledging row zero of the next frame. This excludes finger contact, physical touch sensing, the remaining scan and the LCD pixel response.

| Destination | With comparison draws | Timing only |
| --- | ---: | ---: |
| Time | 70 / 87 / 87 | 70 / 87 / 87 |
| Weather | 70 / 87 / 98 | 70 / 87 / 87 |
| Calendar | 47 / 73 / 116 | 46 / 64 / 87 |
| Face | 26 / 64 / 65 | 26 / 64 / 65 |
| All | 64 / 87 / 116 | 63 / 87 / 87 |

- 3 of 1,000 timed transitions exceeded 100 ms with comparisons. 0 of 1,000 exceeded 100 ms without them. All three slower samples in the first pass came on Calendar immediately after a Weather comparison. The runs used the same board at different times.
- The first Clock release after one reboot took 70 ms. The preceding build measured 218 ms on its first release. A single reboot per build cannot establish a distribution.
- The largest available UI memory block held at 1,021 KiB throughout the checkpoints. Free UI memory fell from 1,132 KiB to 1,043 KiB across first use and testing. This short run cannot distinguish cache growth from a slow leak. The application partition has about 5% free. That figure measures flash capacity, separate from runtime RAM.

## Stress cases

- All 100 tap pairs reached the intended destination with press starts 105 to 130 ms apart. The timing counter recorded 197 individual presentations for 200 releases. Rapid input may replace a pending frame or its timing marker. The test checks the final page of each pair.
- 120 forced menu transitions included immediate reversals and delays of 18 to 80 ms. A separate sequence covered another 48 menu transitions.
- Five silent alarm exercises checked that a short tap left the alarm active and a hold reached the greeting. Alarm revision, enabled count, total count and volume matched before and after.
- Across these exercises, 143 scripted comparisons matched fresh renders. The panel counters recorded no missed refill budgets, long refill gaps, bounce-buffer corrections, dropped queue edges or delayed handoffs.
- The PC simulator passed alarmstorage, alarmflow, wake, flow, glowshots and shots, including a press spanning the automatic advance deadline.

## Release limits

This run covers one device. A physical observation of finger-to-screen latency and tearing, audible scheduled wake tests, overnight use and checks on additional units with network and voice traffic remain before release sign-off. The display comparison cannot see faults on the glass.

## Repeat the two timing passes

Use an idle bench clock with no scheduled wake or night session near the test window. See [the test guide](ALARM_STABILITY.md) for the counters and timing method.

    python tools/devcon.py COM3 health mem panel cmp
    python tools/glance_test.py COM3 --cycles 250
    python tools/glance_test.py COM3 --cycles 250 --timing-only
    python tools/devcon.py COM3 health mem panel cmp

Application SHA-256 is cb5e17d4d181eb79d246858964dcaff9fa112a1a6227cc571e56284c2af61659.
