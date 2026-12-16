# NOCTIS Wi-Fi updates: owner and release acceptance

The clock downloads the signed image directly over Wi-Fi. The companion app and bridge can request or display a job; neither is in the binary download path. You do not have to keep the app open or near the clock. Older boards must get the OTA-capable factory firmware, trusted public key and A/B partition layout once, over USB. The current prototype must pass the hardware acceptance below before this is advertised to buyers.

## Owner controls

- **Check for updates** requests a fresh signed release check. The clock also checks in the background at safe daytime times, whether or not automatic installation was enabled.
- **Install** names the displayed version. The clock stores that exact verified version and image fingerprint. If this moment is unsafe, it waits for a safe daytime window. Closing the app or restarting the clock while it is waiting does not discard the saved choice. A newly published version or a changed fingerprint never silently replaces the one chosen.
- **Scheduled** and **Checking** mean a request is waiting or being checked, not downloaded. **Installing** can carry progress. **Checking the restart** means the new firmware is on trial. The clock only reports a confirmed version after the bootloader acknowledges health; after a failed trial it reports the version it rolled back from.
- **Cancel scheduled update** applies only while waiting; it can't interrupt an active write or the first-boot health check. Automatic installs require owner opt-in. Disabling automatic installation does not cancel a version the owner already selected explicitly.
- The update won't start while the clock is in use, tracking a night, ringing or snoozed, or within the alarm safety margin. It stops downloading if an alarm gets close, rings, is snoozed or sleep tracking begins. Unsafe and offline retries back off. A mismatched or unbootable release will not be repeatedly installed.
- Local PC broadcast is developer-only and off in customer firmware. Explicit owner settings travel over the existing authenticated bridge. A firmware without an update key intentionally does not expose those controls.

## Bridge contract

Forward `fwcheck`, `fwinstall` (with the selected `v`), `fwcancel` (optional expected `v`), and `fwauto` (`on` as a boolean, legacy 0/1 accepted). Return the board's complete response, including `fw` and errors; don't synthesize "installed". In addition to legacy states, firmware can return `state: "queued"` and optional `can_queue`, `queued`, `verified`, `rolled_back`, and `why`.

## Hardware acceptance, before customer rollout

1. Provision one shipped-like clock. Set repeating and one-off alarms, pair it, and verify wake and sound first. Run this on internal hardware, not on a customer's clock.
2. Stage an update in the test cohort. Open Software, check for the version, request it with an alarm too close, and close the app. Reboot before the safe window. Verify the original version remains scheduled and starts later without a phone. Check progress, trial, healthy confirmation, alarms and pairing.
3. Repeat with Wi-Fi lost or power pulled mid-download. Confirm the old firmware still runs and no alarm/pairing is erased. Before an active alarm or tracked night, verify it defers or aborts. Use an internal bad-start candidate to prove rollback; the rejected version must no longer be offered and the old clock must remain usable.
4. Verify cancel, repeat tap, stale version, corrupt image, wrong target, paused and off-cohort cases. Keep the test and first customer cohort small; promote only after validated results and never bypass the signature checks.

Follow [the developer rehearsal instructions](OTA.md) before touching the live release. Desktop/host verification does not substitute for these hardware checks.
