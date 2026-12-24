# NOCTIS OS: guide for AI agents (and new teammates)

Read this first. It explains what NOCTIS is, how the repo fits together, how to build and flash, and the
hard-won constraints that break things if you ignore them.

## What NOCTIS is
A bedside companion (school JA company project). Hardware: Waveshare **ESP32-S3-Touch-LCD-4B**, 480x480
RGB565 touch screen, 16 MB flash, 8 MB PSRAM, mic + speaker. It shows animated eyes, a clock, weather,
calendar, alarms with gentle sound and vibration, and talks (voice assistant) when you hold or double-tap it.

The shipping firmware = **Xiaozhi** (open-source ESP32 voice assistant, github.com/78/xiaozhi-esp32, pinned
commit) + our **NOCTIS board** + the **NX UI** (teammate's UI) + our **SleepOS** pages (onboarding, alarms).
Speech recognition, the LLM and the voice run on xiaozhi.me's servers; the board does wake word, audio and UI.

## Repo map
| Path | What |
|---|---|
| `nx/` | **The main UI** (teammate's "NX" OS): `nx_os.c` (screens, modes, animations, Wi-Fi picker, controls), `nx_eyes.c` (eye engine: springs, presets, behaviours), `nx_theme.c`, `nx_logic.c`, `nx_bridge.c` (**glue** between NX and our features: alarms engine, More page, chat memory, onboarding start, friendly tool text). Our edits in teammate files are marked `NOCTIS merge`. |
| `src/noctis/` | SleepOS pages that run as separate LVGL screens: `onboard.c` (first-start setup: Wi-Fi, then the first alarm; how it talks, the calendar and updates are set in the app or by voice), `alarms.c` (up to 8 alarms, days mask or date), `ui.c` (shared widgets, **dithered** gradients), `hal.h`/`noctis.h` (interfaces). `os.c` is the old standalone UI, excluded from the NX build. |
| `ai/` | Voice firmware. `setup.bat` clones Xiaozhi at the pinned commit, applies `noctis-overlay/xiaozhi-changes.patch`, copies `noctis-overlay/board` -> `main/boards/noctis` and the chimes. `build.bat [flash]` builds. `ai/xiaozhi-esp32/` itself is gitignored. |
| `ai/noctis-overlay/board/` | The NOCTIS board: `noctis_board.cc` (hardware, MCP tools for the AI, Wi-Fi picker backend, weather/calendar feeds, loud-noise detection), `noctis_display.cc` (display driver, chunked DMA copies, state timer), `sdkconfig.noctis`. **Edit in `ai/xiaozhi-esp32/main/boards/noctis/`, then copy back to the overlay** (and regenerate the patch with `git diff` in `ai/xiaozhi-esp32` if upstream files changed). |
| `ai/NOCTIS_assistant_prompt.md` | System prompt pasted into the xiaozhi.me agent console (personality, calendar and alarm rules). |
| `server/` | `noctis_bridge.py`, runs on a PC: an MCP server connected to the agent's MCP endpoint. Gives the AI Google Calendar (via Composio) and voice changes. Needs `server/.env` (COMPOSIO_API_KEY, XIAOZHI_CONSOLE_TOKEN) and `server/boards.json` (copy `boards.example.json`). **Both are secret and gitignored; never commit them.** Start with `server/run_bridge.bat`. |
| `firmware/` | Old SleepOS-only firmware (no voice). Not the shipping build. |
| `CMakeLists.txt`, `sim/`, `src/main.c`, `src/hal_sim.c`, `run.bat` | PC simulator (SDL2, builds the NX variant by default). `noctis_sim --shots DIR` saves screenshots of many screens. Needs `lvgl/` and `deps/` (not committed). |
| `tools/` | Icon/font/chime generators, `devcon.py` dev console. |
| `tools/ota/`, `docs/OTA.md` | **Over-the-air updates**: signing key, `publish.py`, PC tests. Board side: `ai/noctis-overlay/board/noctis_update.cc`, `noctis_ota_verify.c`, `ota-changes.patch`. `tools/ota/update_all.py` / `update-all.bat` updates every NOCTIS on the PC's Wi-Fi. Read `docs/OTA.md` before touching `ota.cc`, the partition table or `VERSION`. |

## Build and flash
- Needs ESP-IDF **6.1** at `C:\esp\esp-idf-v6.1` and Python 3.12.
- First time: `ai\setup.bat`, then `ai\build.bat` (build) or `set PORT=COM7 && ai\build.bat flash`.
- Board on native USB shows as e.g. COM7; on the CH343 UART as COM5 (build.bat default).
- Prebuilt image: GitHub Releases has `noctis-firmware.bin` (merged, flash at 0x0):
  `python -m esptool --chip esp32s3 -p COM7 write-flash 0x0 noctis-firmware.bin`
- Simulator: `run.bat`, or `cmake --build build` then `build/noctis_sim.exe`.
  - `noctis_sim --shots DIR`: the main screens, the setup and the alarm pages as BMPs.
  - `noctis_sim --more DIR [hour]`: the rest (clock pages with weather / events / room, Wi-Fi picker, ringing,
    briefing, full lists), with the clock moved to that hour (default 14).
  - `noctis_sim --alarmflow`: the alarm engine end to end, prints PASS / FAIL (exit code = failures).
  - `noctis_sim --flow DIR`: a walk through the UI by real taps and swipes (SDL mouse events, so LVGL's whole input
    path runs), every step saved and checked. It found what still pictures can't: a swipe down that started on a
    Controls tile pressed the tile instead of closing the sheet, and the alarm page's switch was a blank white pill.
  - `noctis_sim --wake`: volume restored after an alarm, hold to stop, snooze ringing again, delete asks first.
  - `noctis_sim --glowshots DIR`: the wake-up screen from first light on, and the big clock at four hours.
  - `noctis_sim --idletest`: a page left open returns to the face after 2 minutes (takes that long).
  - Look at every changed screen in these before flashing: most of the 2026-11-17 fixes were only visible there.

## How the pieces talk
- **AI -> board**: Xiaozhi device MCP tools registered in `noctis_board.cc` (`McpServer::AddTool`):
  `self.alarm.list/add/remove/switch`, `self.noctis.get_preferences` (incl. last conversation for memory),
  `self.noctis.set_personality`, `self.noctis.voice_applied`, `self.screen.show_qr` (only composio.dev links),
  `self.system.reconfigure_wifi`.
- **AI -> bridge (PC)**: `calendar.connect/disconnect/list_events/create_event/update_event/delete_event`
  (`move_event` still works as an alias), `noctis.apply_voice`.
  Calendar tools take **local wall-clock times + IANA timezone**; never pass UTC offsets (the model gets them wrong).
  The assistant fetches tool descriptions once per connection (can last days), so never put the date in them; replies
  carry `now` and so does `self.noctis.get_preferences`.
- **Board -> bridge**: More > Google Calendar > Disconnect posts `calendar_disconnect` to the feed topic + `-cmd`;
  the bridge listens there and publishes the unlinked state (with a new connect link) back on the feed.
- **Bridge -> board**: calendar changes come from a Composio trigger; the bridge publishes AES-256-GCM encrypted payloads over HTTPS to a topic derived via HMAC-SHA256(board_secret, mac). The board polls it in short requests (on change hints, after a conversation, every 30 min). Commands like `calendar_disconnect` are authenticated with HMAC-SHA256(board_secret, cmd:ts).
- **Offline fallback architecture**: Local clock, alarms, snooze, sound/vibration wake-up, and the touch UI run 100% locally on the ESP32-S3 with zero network dependency. If `xiaozhi.me` (voice) or `noctis_bridge.py` (calendar/voice-change bridge) is unreachable, background network tasks fail/back off cleanly without blocking the LVGL thread or delaying alarms.
- **Weather**: ip-api (location) + open-meteo, every 30 min when idle.
- **UI layering**: NX owns the main screen. SleepOS pages load their own screens; `ui_keep_scr` keeps NX's screen
  alive and NX pauses while it isn't active. `nx_hal` (in `nx_bridge.c`) is how NX calls our features.

## Constraints that will bite you
1. **Internal RAM is tiny (~16-34 KB free at runtime).** Wi-Fi, TLS, MQTT and the display DMA all need it.
   - Put big buffers/state in PSRAM (`nx_big()` in `nx_os.c`, `heap_caps_*(MALLOC_CAP_SPIRAM)`), task stacks in PSRAM where possible.
   - No long-lived sockets or extra always-on tasks: an always-open connection starved MQTT ("Error create mqtt task").
   - Don't start network work during the first TLS connect; wait until idle.
   - `CONFIG_SPIRAM_ALLOW_BSS_SEG_EXTERNAL_MEMORY` broke Wi-Fi scans (0 networks). Don't enable it.
   - DMA copies are split into 32-row chunks ("no mem for link list items" otherwise).
2. **PSRAM runs at 80 MHz only** on this board.
3. **Wi-Fi scanning**: while Xiaozhi's WifiStation runs it hijacks scan results (and may reconnect). Network
   listing goes through config mode (`/scan` on the local config server); the first scan can take ~20 s.
4. **RGB565 bands gradients into lines.** Never use LVGL gradients for large areas; use the dithered renderers
   (`ui.c` skies, `dawn_render` in `nx_os.c`).
5. **Full-screen redraws are slow** (~30 fps max). Avoid objects that invalidate the whole screen every frame
   (e.g. the edge glow is 4 thin strips, not a bordered full-screen object). Measured 2026-11-09 with `devcon`
   (face <-> clock repeatedly): ~26 ms render per frame, ~14 fps, after turning on `LV_OBJ_STYLE_CACHE`, a 16-entry
   circle cache and no style asserts (was ~40 ms, ~12 fps). NX's own per-frame `render()` costs ~12 ms of that cycle.
   So screen changes don't redraw per frame: **scan-out slides** (`noctis_display.cc`). The RGB panel runs with
   `no_fb`; `fill_rows` (bounce-buffer callback, IRAM) copies each 20-row chunk from our front buffer, or during a slide
   composes it from the old picture (front buffer) and the new one (drawn once with `lv_snapshot` into the hidden
   buffer) at the slide's offset, which `frame_start` advances every frame from the clock. Slides cost no drawing and
   run at the panel's 60 Hz, up/down/sideways. LVGL's refresh timer is paused during a slide (touch still works);
   at the end the hidden buffer goes on screen and LVGL redraws the whole screen into the other buffer (a DMA copy
   there left pieces of the old page on screen). **Every buffer must be written back from the CPU cache
   (`write_back`, C2M) before the scan-out reads it**: its cache preload otherwise brought back old pixels (ghost
   eyes, mixed screens). **During a slide LVGL must not draw at all** (`refresh_hold`): pausing its refresh timer is
   not enough, every invalidation resumes it (LV_EVENT_REFR_REQUEST), so invalidation is switched off and the
   pending/sync areas cleared. Check with devcon `cmp` (screen buffer vs a fresh drawing; must be 0) and `cap N` +
   `snapcap` (one real slide frame as sent to the panel). Users: SleepOS page
   loads (`ui_slide_hook`), NX sheets (`hal.sheet_slide`) and NX pages (`hal.page_slide`: face <-> clock, clock pages),
   which run the new state ~0.7 s ahead (`page_slide` in `nx_os.c`) before the snapshot. Actual panel config is
   **12 MHz pixel clock / 45.2 Hz refresh / 867 µs bounce-buffer wire budget** (see `config.h:DISPLAY_PCLK_HZ` and `BOUNCE_BUDGET_US`).
   The PERF log line reports the longest row fill and emits `PERF REGRESSION` warnings when any fill exceeds 867 µs or render avg exceeds 45 ms.
6. **Fonts**: TinyTTF renders glyphs on first use; `warm_voice_fonts` pre-renders the voice-screen sizes.
7. The eye RNG is seeded from `esp_random()`; animations are randomised (pace, size, sequences) on purpose.
8. Hold-to-ask / double-tap only (`CONFIG_WAKE_WORD_DISABLED=y` in `sdkconfig.noctis`) — NOCTIS never listens for a wake word until you touch it. (Both WakeNet "Hey Willow" and custom MultiNet "Hey Noctis" are disabled for privacy and internal RAM headroom.)
9. **Boot history**: `BOOTLOG` lines at every boot give the last 8 start reasons, run times and the AXP2101's
   power-off source. "power on" also means an EN-pin reset (the USB serial chip's reset line, flashing).
10. **One speaker output & hardware revisions**:
    - The Waveshare board's 2-pin speaker plug H4 (NS4150B mono amp from 3.3 V, enabled by TCA9554 EXIO3). Firmware can't pick between speakers; whatever is plugged into H4 plays.
    - **Hub v9 vs v10**: Hub v10 drives the vibration motor from a PCA9536 (`0x41` IO0), freeing `GPIO19`/`GPIO20` for native USB-C. Hub v9 drives the motor from `GPIO19` (native USB D- pin), which breaks native USB CDC/JTAG when enabled — use CH343 UART on Hub v9.
    - **RTC backup**: PCF85063 has no onboard backup battery/supercap by default; power loss resets wall time until Wi-Fi/SNTP or phone sync restores it (unless a coin cell/supercap is fitted).
11. **Audio outranks the screen** (2026-11-10): LVGL's task and draw threads run at priority 1, the Opus codec and
    the wake word's encoder at 2 and not pinned; the Opus codec's 24 KB stack is in PSRAM (it uses ~20 KB). Before,
    internal RAM was down to ~13 KB with a 4 KB largest block and the audio channel's `udp_receive` task (3 KB
    internal stack) failed to start: "Hey Willow" went connecting -> idle. Now ~32-36 KB free, 12.8 KB block. With LVGL at 3 the voice screen's drawing took 92 % of core 1 and
    audio input/AFE filled core 0: "Hey Willow" took 6.5 s to reach listening ("Encoded wake word ... in 6500 ms")
    and microphone frames were dropped ("Encode queue is full"), so the server misheard. Slides don't care (they're
    done by the scan-out). devcon `cpu` lists each task's share of its core, `tasks` each stack's place and use.
12. **Touch is sampled by its own task** (`touch_task` in `noctis_display.cc`, every 10 ms, queued presses/releases
    replayed with `continue_reading`), not `lvgl_port_add_touch`: LVGL only reads input between frames, and a slide's
    setup (60-130 ms) or a voice-screen frame (up to 120 ms) swallowed the quick second tap of a double tap.
    devcon `tap2 GAP` plays a double tap through LVGL's input path, `touchlog 1` prints every tap decision.

13. **Alarms must ring** (2026-11-17, `nx_bridge.c`, `alarms.c`):
    - The chime plays at the volume slider's level, so while an alarm rings the volume is raised to at least 60 and
      put back afterwards (a slider at 0 meant a silent alarm).
    - There is no sunrise light. An alarm missed by up to 30 minutes (power cut, restart) rings as soon as the board is
      back, and one that was ringing or snoozed rings again until it is really stopped (`ring_settled`).
    - `set_mode` in `nx_os.c` stops the alarm sound whenever the alarm screen is left; an unanswered alarm stops by
      itself after 30 minutes. One-off alarms more than an hour past (board was off) are removed once a minute.
    - `self.alarm.add` refuses past dates and impossible dates, and re-uses an identical alarm instead of adding a twin.
14. **LVGL's default theme has its own colours for states** (checked buttons are red, plain buttons blue). A style set
    only for the default state loses to the theme's style for `LV_STATE_CHECKED`: set it for that state too
    (`day_style` in `alarms.c`).
15. **Text that can be long gets one line and "..."**: `card_layout` (event titles) and `ui_row` (labels next to a
    value). `LV_LABEL_LONG_DOT` needs a fixed height (one line height), and the height must be set again if the font
    changes afterwards.
16. **Touches on the Controls tiles are passed on to the sheet** (`LV_OBJ_FLAG_EVENT_BUBBLE`), so `on_touch` sees the
    swipe and sets `swiped` (which stops the tile's click). LVGL sends CLICKED after any drag that ends on a
    press-locked object, so a widget whose parent handles swipes needs this.
17. **Pages over the NOCTIS UI go back to the face** after 2 minutes without a touch (10 minutes for a QR code;
    never during the setup or the board test): `conn_tick` in `nx_bridge.c`. Without it a page left open stayed at
    full brightness all night.
18. **Small on purpose** (2026-12-22, Angelo): whatever the app or a spoken request can do stays off the device. The
    screen keeps only what it needs to work without the app: alarms, alarm sound, volume, brightness, Start sleep,
    Wi-Fi, night display, time, set up again. Controls = swipe down, alarms = swipe up, clock = tap, talk = hold.
    - Weather faces belong to the weather page (second tap). The resting face is only the eyes: rain on it cost
      105 ms a frame, the plain face about 19.
    - Eyelids cut the eye's own shape (`eye_place`: a clipping parent). Never paint black boxes over the eyes: they
      show on every cloud and glow.
    - The face studio (`nx_emo.inc`) opens only by cable: `devcon.py COM3 "mode emo"`.
    - The system clock holds local time with TZ=UTC0. Never call `setenv("TZ")` with a real zone on the board: that
      moved the clock by hours after each start. `noctis_clock.h` does the correction.

## Rules for working on this repo
- Never commit the OTA signing key (`~/.noctis-ota/`). Bump `ai/noctis-overlay/board/VERSION` for every release. Xiaozhi's own update paths are switched off for NOCTIS on purpose.
- Don't commit secrets (`server/.env`, `server/boards.json`, tokens, API keys).
- In the xiaozhi.me console, only touch the NOCTIS agent ("Unnamed agent", id in `boards.example.json`).
- Keep teammate files' structure; mark changes with `NOCTIS merge`.
- After board changes: copy `ai/xiaozhi-esp32/main/boards/noctis/` to `ai/noctis-overlay/board/`; after upstream
  file changes, regenerate `ai/noctis-overlay/xiaozhi-changes.patch`.
- Test UI changes in the simulator first (`--shots`), then flash.

## Status / known open items
- Loud-noise reaction thresholds (peak > 18000 and > 5x background) are untested guesses.
- The bridge must be running on a PC for calendar and voice changes; it is not hosted yet.
- An OS/firmware teammate owns the low-level OS; website, app and hardware are Nick's.
