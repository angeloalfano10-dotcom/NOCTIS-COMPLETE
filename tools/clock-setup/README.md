# Set up a new clock

One clock at a time, on a computer with a USB cable. The tool writes the software and the clock's own sync key in one
go, remembers the key, and prepares the cloud entries. It was tested against a pretend clock only: **try it on one spare
clock first** and tick the last step before you rely on it.

It never deploys the cloud or uploads secrets. You do that yourself in step 4.

## Once per computer (step 0)
```
pip install -r tools/clock-setup/requirements.txt
python tools/clock-setup/setup_clock.py init --boards firmware/server/boards.json
```
`init` takes over the clocks that already exist, so their cloud entries are not lost later. With more than one existing
clock, add `--fleet <current NOCTIS_FLEET list>`. Keys are kept in `~/.noctis-fleet` (Windows:
`C:\Users\<you>\.noctis-fleet`). **Back that folder up privately.** Use one computer for setup, so there is one list.

## Once per software version: build the image
In the ESP-IDF 6.1 terminal, after `firmware\ai\setup.bat`, from a clean build (PowerShell):
```
$env:CFLAGS="-DNOCTIS_FLEET_BUILD=1"; $env:CXXFLAGS=$env:CFLAGS
cd firmware\ai\xiaozhi-esp32
idf.py -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;sdkconfig.defaults.esp32s3;main/boards/noctis/sdkconfig.noctis" set-target esp32s3
idf.py build
idf.py merge-bin
```
The image is `build\merged-binary.bin`. The tool refuses the app-only `xiaozhi.bin`.

## For each clock
Print this and tick it off. Replace `COM7` and `noctis-02`. Run from the repo folder.

- [ ] **1. Write it.** Plug in the clock.
      `python tools/clock-setup/setup_clock.py flash --port COM7 --image firmware/ai/xiaozhi-esp32/build/merged-binary.bin --name noctis-02`
      Add `--dry-run` to check without writing. A clock that already has NOCTIS settings is refused; `--wipe` erases its
      alarms, Wi-Fi and voice activation, and then its assistant has to be added again.
- [ ] **2. Give it an assistant.** Join Wi-Fi on the clock. Read the code under **Board test > About**. In the
      xiaozhi.me console make a new agent for this clock, add the device with that code, and paste
      `firmware/ai/NOCTIS_assistant_prompt.md` as its prompt.
- [ ] **3. Record it.** Take the agent's number and its MCP endpoint (Extensions tab):
      `python tools/clock-setup/setup_clock.py assistant --name noctis-02 --agent-id 1234567`
      Paste the endpoint when asked. Nothing shows while you paste.
- [ ] **4. Put it in the cloud** (can be done once for a whole batch).
      `python tools/clock-setup/setup_clock.py cloud`
      Before uploading:
      - The online service must be the version in this repo (24 Dec 2026 or later). Deploying it is Angelo's decision:
        see "Before a deploy" in `cloud/README.md`.
      - Uploading **replaces** the lists. Cloudflare can't show you the old ones, so check that the board names the tool
        prints include every clock listed by `GET /admin/status`.

      Then run the printed `wrangler secret put` lines from `cloud/`, and `POST /admin/restart`.
- [ ] **5. Test.** `GET /admin/status` lists the clock. `POST /admin/code {"board":"noctis-02"}`, link a phone, set an
      alarm from the phone and see it appear on the clock. Ask the clock to connect the calendar.
- [ ] **6. Quality check** with `firmware/docs/BATCH1-QC-SHEET.md`. **In its step 10, do not erase the whole settings
      area or the flash**: that removes this clock's key. Forget the test Wi-Fi and delete the test alarms on the clock.
      If a clock was erased anyway, run step 1 again with the same name (it gets the same key back).

`python tools/clock-setup/setup_clock.py list` shows what each clock still needs.

## Limits
- Five-KB secrets: the fleet list holds roughly 35 clocks. The tool stops before that is exceeded.
- The first clock's key lives in the cloud (`SEED_BEDSIDE`), not in this list. This tool does not re-flash it.

## For whoever changes the clock software
Nothing needs to change in the firmware for this tool. It relies on: namespace `sleepos`, string `sync_route`, 32-byte
blob `sync_secret` (`night_sync.inc`), the `nvs` area named in the image's partition table, and the fleet marker. If any
of those change, or a "factory reset" is added that erases `sleepos`, update this tool.
