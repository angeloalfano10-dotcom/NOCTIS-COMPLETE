# NOCTIS software updates in the app

Device → Software displays the clock’s state. The phone does not download or flash firmware. Closing the app stops status polling, not a clock-side update.

| App action | Paired, sealed request |
| --- | --- |
| Check for an update | `fwcheck` |
| Update when safe | `fwinstall` with the exact `v` shown on the card |
| Cancel queued update | `fwcancel` with the exact queued `v` |
| Change automatic updates | `fwauto` with a Boolean `on` |

The `fw` block reports `v`, `state`, `latest`, `auto`, `checked`, `notes`, `pct`, `why`, `cable`, and newer fields `can_queue`, `queued`, `verified`, `rolled_back`. Missing queue support means the app cannot promise scheduling or cancellation. A missing auto preference is off. A cached offline reply or timeout does not confirm any mutation.

`queued` means waiting for the clock to decide it is safe. `installing` is installation in progress; `trial` means restarted, not verified. The running version changing is not proof of success. Only the clock can report verification after its boot checks or say that it rolled back. Cancel is available only while waiting. The clock can become busy between displaying and receiving a tap, so the device must enforce all safe windows itself.

## Verify before release

1. Open the NOCTIS tab in sample data: **Software → Update when safe → Cancel queued update**. See an actual queued version before cancelling, and a confirmation after cancellation.
2. Pair a hardware clock running the matching OTA firmware in a staging environment. Test checking and queueing near an alarm; close the app, then confirm that the clock continues over Wi-Fi when safe. Reopen the app and check the verified result.
3. On a staging clock only, validate a rejected image and a forced rollback. Confirm that neither says “verified” for the unsuccessful version and that local alarms, settings, and the link survive. Also check offline/stale states and a pre-OTA clock.
