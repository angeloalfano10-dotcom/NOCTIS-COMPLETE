# Field recordings for NOCTIS

Each recording's own file page lists the rights information. The credits below apply to the sound recordings. The firmware and the assistant's spoken prompts have separate terms.

| Setting | Recording and recordist | Dedication |
| --- | --- | --- |
| Chimes | [Windglockenspiel.Koshi.ogg](https://commons.wikimedia.org/wiki/File:Windglockenspiel.Koshi.ogg) by Membeth | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| Birds | [Réveil des oiseaux](https://commons.wikimedia.org/wiki/File:R%C3%A9veil_des_oiseaux.ogg) by Joseph Sardin | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| Rain | [Rain.ogg](https://commons.wikimedia.org/wiki/File:Rain.ogg) by ジダネ | Public domain, released by the author |
| Waves | [Waves.ogg](https://commons.wikimedia.org/wiki/File:Waves.ogg) by Dsw4, recorded on Lake Ontario | Public domain, released by the author |

OFFHOURS cut three 7.92 second excerpts per sound, filtered out rumble, softened the edges, adjusted dynamics and set three rising levels. Each file uses mono Opus at 16 kHz with 60 ms frames for the ESP32 decoder. The Waves files retain the internal name tide to preserve compatibility.

The short interface sounds popup, success, low_battery, vibration and exclamation use the same Koshi recording. NOCTIS suppresses the ready sound and spoken network alerts. The success cue is available in the overlay and compiled out of this board build. The vibration audio asset is separate from the optional physical vibration motor.

## Rebuilding the assets

The prepared files are in `ai/noctis-overlay/chimes`. No download is needed to build or use NOCTIS.

1. For a fresh render, download **Original file** from each of the four pages into `deps/field`. Keep the original file names, including underscores and accents.
2. Install `imageio-ffmpeg` and run `python tools/build_sounds.py`. The script verifies source hashes, renders 17 files and decodes each one to check duration, peak and level. It does not play audio.
3. For an existing pinned firmware checkout, copy the new Ogg files to `ai/xiaozhi-esp32/main/assets/common` before rebuilding. A clean checkout uses `ai/setup.bat` to copy them.

Digital levels cannot predict sound pressure in the enclosure. Test each sound in a quiet room during the day, starting at low volume. Check audibility across the room, harshness, rattles, the transition to each louder phrase and immediate Stop and Snooze response.

## Studio music on NOCTIS

Open Settings > Alarm defaults > Sound or edit an alarm and tap the tile
beside Sunrise, then Sound. Tap any title to preview it. Defaults save
immediately. A single alarm changes only after Save.

IDs 0 through 3 remain the field recordings. IDs 4 through 12 follow the
numbered Studio masters. The six mono Opus phrases per song are under
`ai/noctis-overlay/music`. The assets build packs these directly into the
existing mapped partition. Flash both the app and generated assets together.
Missing songs fall back to embedded Chimes.

For the 1 minute fade, all six phrases play in order. The 15 second option
plays phrases 1 and 3 before the final pair. The 2 minute option repeats
each of the first two pairs three times. All modes loop the last two phrases
until dismissal or timeout. Audio starts when the alarm rings. The sunrise
light still runs before the scheduled time. Legacy phone sync omits music
IDs to preserve compatibility with the four-sound bridge.

Open [the listening gallery](music/Studio/index.html) locally to compare
the nine full tracks. See [instrument credits](music/Studio/Credits.txt)
for sample authors and licenses. Run `python tools/pack_wake.py` with
numpy, scipy, soundfile and imageio-ffmpeg to rebuild the 54 device clips
from the numbered Studio FLACs. No raw samples are needed for that step.
