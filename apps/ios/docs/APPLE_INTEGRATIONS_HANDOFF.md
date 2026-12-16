# Tonight Redesign (#02), Visual Alarm Editor (#12), and Apple Integrations (#16) Handoff

## 1. Tonight Tab (#02) & #1 Fixture Handoff
- `Packages/NoctisCore/Sources/NoctisCore/TonightState.swift` models all 6 states via `TonightPresentation.build(...)`:
  1. `morning` (`tonightMorning`)
  2. `evening` (`tonightEvening`)
  3. `activeTracking` (`tonightTracking`)
  4. `noAlarm` (`tonightNoAlarm`)
  5. `stale` (`tonightStale`)
  6. `disconnected` (`tonightDisconnected`)
- `App/NOCTIS/Screens/TonightTab.swift` renders one consolidated `Next wake` card (wake time, date, wake window, preserved `alarmsConfirmedAt` timestamp, device-start guide when offline, and one `PillButton` primary action).
- `BedtimeSuggestionFixture.sample` (`#1`) is wired directly into `TonightTab` (`bedtimePlanPreview`), and `NoctisActions.editAlarm` opens `AlarmSheet` (`#12`) in `MainView.swift`.
- VoiceOver `accessibilityOverview` separates offline vs no-alarm states, and `ScreenshotTests.testTonightLargestDynamicType` + `AccessibilityAuditTests.testTonightDisconnectedLargeTextAudit` verify reachability at `UICTContentSizeCategoryAccessibilityXXXL`.

---

## 2. Visual Alarm Editor (#12) Simulated Test Script & Verification
- `App/NOCTIS/Screens/Alarms.swift` (`AlarmSheet` & `AlarmTimelineView`) edits time, repeat days vs one-off date (`YYYYMMDD`), wake window, sunrise glow (`Off` / `5 min` / `10 min` / `20 min`), tone, and Skip Once (`omit`).
- `AlarmTimeline.build(...)` plots **Earliest wake**, **Planned sunrise** (omitted cleanly when `Off`), and **Latest ring** on one proportional axis with midnight rollover flagging (`crossesMidnight`).
- Volume slider and live preview controls are gated on `RemoteState.capabilities` (`supportsVolume`, `supportsLivePreview`).
- `AppModel.saveAlarmsWithOutcome` attaches the latest `revision`; on conflict, it refreshes `model.alarms` and returns `.conflict(latest, revision, message)`, while `AlarmSheet` preserves all unsaved user edits so the owner can compare and retry or adopt NOCTIS's version.

### Simulated Verification Script (`Packages/NoctisCore/Tests/NoctisCoreTests/BenTasksTests.swift`)
Run locally via `swift test` (or CI `core.yml`):
1. Full 8-alarm list save and limit enforcement (`DeviceAlarm.limit == 8`).
2. Midnight rollover timeline (`00:15` alarm with `30 min` window -> `23:45` previous day, `crossesMidnight == true`).
3. Disabled sunrise (`sunrise = 0` -> `plannedSunrise == nil`, `sunriseFraction == nil`).
4. Rejected stale `revision` conflict -> auto-refresh fetches latest revision while returning `.conflict` without discarding draft edits.
5. Failed save & stale/offline connection flagging (`staleConnection == true`).
6. Confirmed view state matches server-returned normalized alarm list.
7. UI screenshots: `ScreenshotTests.testAlarmEditor` and `ScreenshotTests.testAlarmConflict` capture both states in Simulator UI tests.

---

## 3. Apple Integrations (#16) — Entitlement Checklist & Device-Only Verification

### Entitlements & Info.plist Checklist for Angelo

| Capability / File | Key / Value | Purpose | Status |
| --- | --- | --- | --- |
| `Config/NOCTIS.entitlements` | `com.apple.security.application-groups`: `group.tech.offhours.noctis` | Share `NextAlarmSnapshot` with widget | Checked in repo |
| `Config/NOCTIS.entitlements` | `com.apple.developer.healthkit`: `true` | Optional read-only HealthKit access | Checked in repo |
| `Config/NOCTIS-Widgets.entitlements` | `com.apple.security.application-groups`: `group.tech.offhours.noctis` | Widget extension reads `NextAlarmSnapshot` | Checked in repo |
| `Config/NOCTIS-AppleSignIn.entitlements` | Combines Apple Sign-In + App Group + HealthKit | Used when `SIGN_IN_WITH_APPLE = YES` | Checked in repo |
| `project.yml` (`NOCTIS` Info.plist) | `NSHealthShareUsageDescription` | Optional read-only `HKCategoryType(.sleepAnalysis)` | Checked in repo; allowed by `store_check.py` |
| Apple Developer Portal | App IDs `tech.offhours.noctis` & `.widgets` + App Group + HealthKit capability | Provisioning profiles for TestFlight/App Store | **Pending (requires paid Apple Developer Program)** |

### Unit-Tested vs Pending Device-Only Checks

**Verified in automated tests (`BenTasksTests`, `DesignTests`):**
- `NextAlarmSnapshot.displayState(...)` across `unlinked`, `noAlarm`, `stale`, `offline`, and `timeZoneChanged`, confirming cached snapshots never infer a live connection.
- `ShortcutActionRunner.startSleep(...)` returning `.failure(.disconnected)`, `.failure(.notLinked)`, `.failure(.sharingDisabled)`, `.failure(.refused(...))`, and `.success(...)`.
- Health access denied (`HealthAccess.denied`) keeps `AppModel` alarm editing, `TonightPresentation`, and `WeeklySleepReview` working without degradation.

**Marked Pending — Requires Signed Real iPhone Hardware:**
- Physical iPhone widget gallery installation & cross-process `WidgetCenter.shared.reloadTimelines` updates with signed `group.tech.offhours.noctis`.
- Live iOS HealthKit (`HKHealthStore`) permission sheet granting/denying `.sleepAnalysis` read access against real Health database records.
- Siri voice & Shortcuts app background trigger (`StartSleepShortcutIntent`) over relay to a live NOCTIS hardware unit.
