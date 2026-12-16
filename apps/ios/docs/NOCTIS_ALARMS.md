# Alarms from the phone: what NOCTIS has to accept

The owner phone uses the sealed app channel. NOCTIS keeps and rings alarms even if the phone and bridge disconnect. The bridge adds a second authenticated channel to the board. A new pairing alone does not grant alarm or sleep access.

The updated app includes the last confirmed `revision` in a replace request. NOCTIS rejects stale revisions. State adds `boardZone`, optional `date` and `omit` (YYYYMMDD) per alarm, and `bedside` when available. Legacy clients can still send the original list. The bridge uses the last revision it returned to that channel. Refresh before editing. A one-off leaves the list after ringing.

`start` returns the UTC start second. `finish` takes that start and returns it with `wake` (UTC second or zero) and `data` (base64, one byte per 30 seconds, maximum 1920). The upper nibble is the relative level in 2 dB steps. The lower nibble counts bursts. FF means missing. A retry of finish returns the same report until restart or the next session. The production app never opens a microphone. The board evaluates stirring locally. The original wake command below remains for compatibility.

Each alarm may include `tone` (0 Chimes, 1 Birds, 2 Rain, 3 Waves) and `light` (0, 5, 10 or 20 minutes). Missing properties preserve existing settings. State can also include `night` as a UTC start second and `tracking` as a Boolean. A completed night started on the device can be fetched on the next refresh with finish.

## 1. Say that alarms can be set: `alarms` in the state

Add the list to the state that `hello`, `settings`, `contacts` and the others already return:

```json
"alarms": [
  {"id": "a1", "time": "06:45", "days": [1, 2, 3, 4, 5], "window": 30, "on": true},
  {"id": "a2", "time": "09:00", "days": [6, 7], "window": 0, "on": false}
]
```

- `id`: any short string, made by the phone for a new alarm. Keep it as it is.
- `time`: 24-hour `HH:MM`, in NOCTIS's own time zone (the one in `now`).
- `days`: 1 is Monday, 7 is Sunday. An empty list means once, at the next `time`, and then it leaves the list.
- `window`: minutes before `time` in which NOCTIS may ring early (0, 10, 20, 30 or 45). 0 means exactly at `time`.
- `on`: whether it rings.

An empty list (`"alarms": []`) means "I can take alarms, and there are none". **Leaving the key out** means "I can't take
alarms from the phone", which is how the app tells an old NOCTIS from a new one.

Alarms made on NOCTIS itself (on its face, or by voice) belong in this list too, so the phone shows them.

## 2. `alarms`: replace the list

```json
{"id": "…", "op": "alarms", "args": {"list": [ …up to 8 alarms as above… ]}}
```

Replace every alarm with the list, keep it through a restart, and answer with the new state:
`{"re": "…", "ok": true, "state": { …, "alarms": [ … ] }}`. The app shows what comes back, so if NOCTIS drops or
changes an alarm, say so by sending back what it really keeps.

## 3. `wake`: a light moment, now

```json
{"id": "…", "op": "wake", "args": {"id": "a1", "why": "light"}}
```

Sent at most once per alarm per morning, only inside the alarm's window, when the phone hears the stirring of light sleep.
If alarm `a1` is on and its window is open right now, ring it now, exactly as if its time had come (and don't ring it again
at `time`). Otherwise do nothing. Answer `{"re": "…", "ok": true}` either way, quickly: the phone gives up after 12
seconds and tries again at the next light moment.

If the phone never sends `wake` (it wasn't tracking, or no light moment came), NOCTIS rings at `time` as it always would.

## Tested in the app

`Packages/NoctisCore/Tests/NoctisCoreTests/SleepSessionTests.swift` runs these against a stand-in NOCTIS that does exactly
this (`FakeNoctis` in `Fakes.swift`), and checks that an old NOCTIS without `alarms` is told apart.
