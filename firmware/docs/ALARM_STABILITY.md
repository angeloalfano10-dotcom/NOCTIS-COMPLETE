# Alarm and display reliability

The NOCTIS application owns two display buffers. At row zero the panel accepts the next buffer and acknowledges a numbered request. The UI cannot reuse the old one until that acknowledgement. If the panel falls behind by 50 ms, a timer waits for the handoff and then requests a full redraw. Keep the existing bounce buffer correction in place. Memory snapshots cannot show physical tearing.

On the wake screen the moving glow holds its current image during Stop and for the first 450 ms of the greeting. The hold indicator and eyes keep moving. The USB Emotion Studio only builds on request, and leaving playback for an alarm cancels it.

## Rapid navigation

Glance taps update the page index immediately. The next refresh draws the eyes, clock or card, glow and progress together. Automatic advance waits for a held touch to finish. The colon starts inside the gap between digits. Weather props start after 220 ms, and particles stay clear of the forecast. The static clock light reuses the alarm image. Its geometry builds 14 rows at a time during boot. Keep an immediate completion path for alarms.

An opening menu snapshots the whole composed screen. During the slide the refresh timer must guard against LVGL waking it on invalidation. When the panel acknowledges the new frame, DIRECT mode copies the unchanged regions. An early close back to the idle face can reverse the same pair of buffers at a row-zero boundary. Do not reuse this path when coming from a different page.

## Storage compatibility

- Keep the 608-byte alarm_book3 format. A switch-only edit writes alarm_sw1, a single NVS uint64 with the base revision, edit count and eight switch bits. A full edit supersedes the switch record by changing the base revision. Read the live settings through alarm_book(), including on the phone and assistant paths.
- Firmware predating alarm_sw1 sees the switch positions from the last full save. Before downgrading, verify the alarms after boot. Keep the matching app image when doing bench tests.
- A pending alarm stays in RAM until Stop. An unrelated save during snooze must leave the original wake recoverable. The existing 30-minute catch-up window still applies. Moving or removing a snoozed alarm cancels the old countdown.
- Flash page erases can still interrupt panel refills. Do not enable XIP from PSRAM without measuring remaining space under voice, Wi-Fi and the heaviest screens.

## Checks

Run the simulator with --alarmstorage, --alarmflow, --wake, --shots DIR, --glowshots DIR and --flow DIR. The storage test uses the simulated HAL only. It exercises 1,000 switches and cold reloads, a stale edit, injected write failures, an unrelated edit during a pending alarm and eight simultaneous alarms.

For a USB bench check use devcon.py with health, mem and cmp. The health command reports the mode, saved alarm counts and revision, volume, LVGL space, acknowledged frame count and delayed handoffs. In idle, ringtest starts a silent screen exercise. A short tap at 240 403 should leave it ringing. A hold at the same point should open the greeting. Only run synthetic touches with the clock idle, no night session or snooze and no real alarm near. Do not run a toggle loop on a personal clock. Check the actual panel for artifacts as well as the log.

## Timing the physical board

Use an idle test unit outside any scheduled wake or sleep session. The instrumented interval begins when the synthetic release is sampled and ends when the panel acknowledges row zero of the next presented frame. It excludes contact duration, touchscreen acquisition, the remainder of scan-out and pixel response.

    python tools/devcon.py COM3 health mem panel cmp
    python tools/glance_test.py COM3 --cycles 250
    python tools/devcon.py COM3 health mem panel cmp

The 250 cycles check 1,000 releases against the expected page and the presentation count. Every fifth cycle compares one of the four pages against a fresh draw. The tester checks settings and frame stalls, and reports timing distributions and panel counters. Read any increases in counters and warnings separately from the exit code. Overruns count 20-row fills exceeding the transfer budget, gaps count unusually long refill intervals, corrections count detected bounce-buffer reversals, dropped counts lost touch edges and stalls count late frame acknowledgements. Compare counters across a single uninterrupted boot. A live snapfb transfer can span several redraws. Use cmp for consistency and observe the panel directly for visible bands.
