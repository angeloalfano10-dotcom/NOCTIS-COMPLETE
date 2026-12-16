# NOCTIS assistant firmware

NOCTIS with a voice: the Xiaozhi firmware (MIT, `xiaozhi-esp32/`, upstream github.com/78/xiaozhi-esp32)
with a NOCTIS board that runs the SleepOS UI from `../src/noctis`.

## Build and flash
First run `setup.bat` (downloads Xiaozhi at a pinned commit and applies our changes, kept in `noctis-overlay/`).
`build.bat` builds, `build.bat flash` builds, flashes COM5 and opens the monitor.
Needs ESP-IDF 6.1 in `C:\esp\esp-idf-v6.1` and Python 3.12 (IDF 6 doesn't run on Python 3.9).
The first build downloads Xiaozhi's components.

Back to the SleepOS-only firmware: `..\firmware\build.bat flash` (it writes its own partition table).

## What we added to Xiaozhi
- `main/boards/noctis/`: board (hardware setup, clock chip, hub motor, alarm tools for the AI, board test pages in `noctis_test.c`),
  `NoctisDisplay` (SleepOS UI, double-buffered display, 60 fps page slides, dev console),
  `sdkconfig.noctis` (English, "Hey Noctis", speed settings).
- `main/CMakeLists.txt` and `main/Kconfig.projbuild`: the `noctis` board entry and the SleepOS sources.

## Using it
- Double-tap the face: start talking (tap again to stop). Hold the face: talk, let go to send.
- "Hey Willow": Espressif's trained WakeNet model. (A custom "Hey Noctis" through MultiNet was tried:
  it missed most of the time and overloaded the audio core, so the board froze.)
- Speech recognition, the AI and its voice run on xiaozhi.me's servers; the board does the wake word,
  noise cleanup and audio compression. Set the agent's language to English in the console.
- First start: connect your phone to the board's NOCTIS-xxxx hotspot and enter your Wi-Fi.
- Linking (team only, before shipping): customers never see Xiaozhi. An unlinked board just says
  "NOCTIS is getting ready"; its code is under Board test > About. Add it at xiaozhi.me to the
  board's own agent (one agent per board, so customers' memory never mixes).
- Swipe up on the face for the menu.

## The assistant's personality
Paste `NOCTIS_assistant_prompt.md` into your agent's settings at xiaozhi.me.
