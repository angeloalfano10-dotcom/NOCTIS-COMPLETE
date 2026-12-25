# Four improvements Angelo picked (25 Dec 2026)

The iPhone "Ready for tonight" card is done (`apps/ios`, `TonightReadiness`). The clock changes below are **not made yet**:
another agent (Codex) was working on the clock software. Apply them on top of its newest version.

## 1. Darker night (only for clocks with nothing saved)
- `nx/nx_bridge.c`, `noctis_start`: the fallback for `night_mode` becomes `1` (Dim clock), not `0` (Eyes).
  Keep the reset for out-of-range values.
- `nx/nx_os.c`: draw `lbl_sleep_time` in red (`0xFF453A`). The backlight is already 5% there. Check it on the glass.

## 2. A melodic first wake sound (only for clocks with nothing saved)
- `nx/nx_bridge.c`, `noctis_start`: `wake = (wake_options){4, 1, 1, 1};` (4 = First Light).
  Listen to it on the real speaker first.

## 3. "Ready for tonight" on the clock
For about 8 seconds after Start sleep, show one of, worst first:
- "Time not set"
- "No alarm set"
- "On battery only. Plug me in"
- "Alarm 7:00 saved"

Do not write "rings without Wi-Fi" until that is tested on a real clock.

## 4. Power cut screen
- Add a HAL call that says whether the board runs on its battery (`Pmic::IsDischarging`, already used by `GetBatteryLevel`).
- During a night on battery show "Power is out", "Running on battery", "Alarm 7:00 is still on", at low backlight.
- Charging is switched on only if the battery is found at start-up (`noctis_board.cc`, class `Pmic`).
- Later: send the power state to the phone so the app's card can show it.

## Battery test on one clock
1. Get one protected 3.7 V lithium cell with a PH2.0 2-pin lead. Example: 103450, 2000 mAh, 50 x 34 x 10 mm.
2. **Check polarity with a meter** against the `+` mark at the board's battery socket. Cells are wired both ways.
3. With USB unplugged, connect the battery, then plug in USB. The boot log should say the battery was detected
   (or run `devcon.py <port> pmic`).
4. Set an alarm 10 minutes ahead, pull USB. It must stay on and ring. Repeat with Wi-Fi off.
5. Charge full, set an alarm 8 hours ahead, pull USB. Note whether it rings, or when it dies.
6. While charging, the cell must stay cool and must not be squeezed by the case.

Not checked: whether the cell fits in the case, how long it lasts, and the rules for selling or posting a product with
a lithium battery.
