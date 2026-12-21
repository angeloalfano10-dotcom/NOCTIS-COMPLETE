# Updating NOCTIS over the internet and from a PC (OTA)

Written 2026-12-14. **Nothing here has run on a real NOCTIS yet.** What was checked, and what still needs a board, is in
"What was tested" at the bottom. Read that before you ship an update to anyone.

## In plain words

A NOCTIS can download new software from `https://www.offhours.tech/ota/`, check that it really comes from us, install it
into its spare half of the flash, and restart into it. If the new software doesn't start properly, the NOCTIS goes back to
the old one by itself. It never updates while an alarm is near or while it is tracking a night.

Once the board has been provisioned with the OTA-capable bootloader, slot layout and trusted public key, ordinary app-image
updates need Wi-Fi, not a cable. Developers can rehearse and verify a release locally without a board or production key.
The internet route is for owners. The PC/LAN route is a bench tool, not the customer update path.

## What keeps it safe

| Risk | What stops it |
|---|---|
| Someone else sends software to NOCTIS | Every update is **signed** with our private key. The NOCTIS only has the public half and refuses anything else (even if our website or GitHub were hacked: the file's size and fingerprint are inside the signed part, so the file can't be swapped). |
| A bad update bricks it | The flash has two program slots (A and B). The update goes into the unused one. The new one must run for **3 minutes** with the screen working before it is kept. A crash, a power cut or a frozen screen in the first 10 minutes sends the NOCTIS back to the old slot. A version that failed is never tried again, and a version is given up after 3 tries. |
| It updates while you sleep or at alarm time | Not when an alarm rings within 90 minutes (3 hours for automatic updates), not while a night is being tracked, not while someone is using the screen or talking to it. Automatic updates only start between 10:00 and 18:00 after 15 quiet minutes. A download that is under way stops if an alarm gets within 30 minutes or tracking starts. |
| Downgrade or replay of an old release | Only a **higher** version number is accepted. To undo a release, publish the old code again with a higher number. |
| The Xiaozhi service or the voice assistant flashing something | Both of Xiaozhi's own ways in are switched off for NOCTIS: the update address inside Xiaozhi's activation answer (including its "force" flag), and the assistant's `self.upgrade_firmware` tool. The only code that can write the program is `noctis_update_download()`, and it only takes the file named by a signed announcement. (Before this change, anyone controlling Xiaozhi's server could have put unsigned software on every NOCTIS.) |
| A wrong file | `publish.py` refuses anything that isn't a NOCTIS app image for the ESP32-S3, or is bigger than the slot (4,128,768 bytes), and the board checks the same again. |
| A broken release reaching everyone | `--rollout 10` lets only 10 % of boards take it first; `--pause` stops everyone. |

Production security overlay: `ai/noctis-overlay/board/sdkconfig.production` enables **Secure Boot v2** (`CONFIG_SECURE_BOOT_V2_ENABLED=y`)
and **Flash Encryption** (`CONFIG_SECURE_FLASH_ENC_ENABLED=y`, Release mode) with an eFuse provisioning runbook. Do **not** apply it to bench
dev boards unless you intend to permanently burn one-way eFuses. Updating the bootloader, partition table, or music/assets partition still
requires a cable.

## Where things are

| File | Job |
|---|---|
| `ai/noctis-overlay/board/noctis_update.cc` | The board side: when to check, the quiet-time rules, download, safety checks, rollback book-keeping, the numbers the phone sees. |
| `ai/noctis-overlay/board/noctis_ota_verify.c` | Reads the announcement and checks its signature. Plain C, tested on a PC. |
| `ai/noctis-overlay/board/noctis_ota_key.h` | The **public** key inside the firmware. All zeros until `make_keys.py` is run: updates stay **off** until then. |
| `ai/noctis-overlay/board/VERSION` | The firmware's version number (`1.1.0`). Change it for every release (keep `noctis_hw.h` aligned). |
| `ai/noctis-overlay/ota-changes.patch` | Small changes to Xiaozhi's own files (switches off its two ways in, adds the update round, reads VERSION). `ai/setup.bat` applies it after the old patch. |
| `tools/ota/make_keys.py`, `publish.py` | Make the signing key once; sign and publish a release. |
| `tools/ota/test/run_tests.py` | PC test of the signing and checking (35 checks). |
| website repo `public/ota/` | `noctis.json` (the signed announcement) and the last 3 `noctis-<version>.bin` files. |

## One-time setup (Nick, on his PC)

1. `pip install cryptography`
2. `python tools/ota/make_keys.py`. It writes the private key to `%USERPROFILE%\.noctis-ota\signing-key.pem` and the public key
   into `noctis_ota_key.h`.
3. **Back up the private key** (password manager and a USB stick). Never commit it, never send it in a chat. Whoever has it can
   put software on every NOCTIS. If it is lost, NOCTIS units that are already out can only be updated again with a cable.
4. Commit `noctis_ota_key.h`.
5. Build and flash by cable once: `ai\setup.bat`, then `set PORT=COM7 && ai\build.bat flash`. (An already set-up `ai\xiaozhi-esp32`
   folder needs `git apply --ignore-whitespace ..\noctis-overlay\ota-changes.patch` once, or delete the folder and run `setup.bat` again.)
   Every NOCTIS must get this one cable flash. From then on it updates itself.
6. Look at the serial log: it should say `NoctisOta` lines and no "no signing key" warning.

## Rehearse an update without a board

With Python and the existing `cryptography` dependency installed, run:

```shell
python tools/ota/publish.py --rehearse
```

That stages a synthetic app image, signs it with an ephemeral key, and checks the resulting files through the same
release pipeline. To check a real build before asking the signing PC to stage it, add
`--bin ai/xiaozhi-esp32/build/xiaozhi.bin`. Rehearsal never opens the production signing key, writes to a website
checkout, contacts a device or produces a file you can deploy.

## Publishing an update

1. Change the number in `ai/noctis-overlay/board/VERSION` (higher than the last release, like `1.0.1`), copy it to
   `ai/xiaozhi-esp32/main/boards/noctis/VERSION`, and build (`ai\build.bat`).
2. Rehearse the real app image as above and run the physical acceptance checks on a provisioned test clock before
   making it available to customers. Use the `build/xiaozhi.bin` app file, not the merged `noctis-firmware.bin`.
3. On the signing PC, run:
   ```shell
   python tools/ota/publish.py --bin ai/xiaozhi-esp32/build/xiaozhi.bin --site ../offhours-website --notes "Alarm reliability update." --rollout 10
   ```
   This validates the app and board-compatible manifest, signs the release and verifies the staged files before moving
   the local announcement into place. The default is 10% of boards. It neither pushes nor deploys.
4. On that checkout, run `python tools/ota/publish.py --verify ../offhours-website/public/ota` and review the website
   checkout diff. The verification needs the matching public key, not the private key. Only then commit and publish the
   site through its normal release process.
5. Confirm the pilot clocks successfully boot and are marked good, with working alarms and voice. Re-run step 3 with
   `--rollout 100` and the exact same image only when ready to expand. Reusing a version for different bytes is refused.
6. Trouble? Stage with `--pause` and the exact same image, then publish the paused announcement. It prevents new
   website installs; it cannot recall an update a clock has already started. To roll back behavior after launch, rebuild
   known-good code with a higher version and stage that as a new release. Do not rename an older binary.

Note: use `www.offhours.tech` (the board does not follow the redirect from `offhours.tech`). `publish.py` already does.

## Updating from a PC (developer builds only)

The production firmware must not enable the LAN update listener. For bench rehearsals, enable
`NOCTIS_LAN_DEV_UPDATES=1` as a firmware target compile definition on dev builds that include the LAN opt-in change.
Provisioned customer clocks use the signed internet path instead.

`python tools/ota/update_all.py` (or double-click `tools\ota\update-all.bat`; `--list` only looks). Only Python 3, no packages.
By default it takes the release the website serves; `--from <folder>` uses `public/ota` on the PC (e.g. before pushing to the site).

1. The tool broadcasts `NOCTIS?` on UDP 47821. Each board answers `{"noctis":1,"v","state","pct","id","why","last"}`.
2. It downloads the release, checks size and SHA-256 against `noctis.json`, and starts a small web server for the image.
3. To each board that is behind it sends `NOCTIS-UPDATE <port> <file>\n<noctis.json>`.
4. The board checks the signature, the version rule and its gates (not in use, no alarm within 90 minutes, not tracking), then
   fetches `http://<the PC's address>:<port>/<file>` and checks the image against the signed size and SHA-256 as always.
   It answers `accepted` or says why not. The tool follows `state`/`pct` until the board reports the new version.

Safety: the tool holds no key and the board trusts only NOCTIS's signature, so anyone else on the Wi-Fi can't install their
own software. They could at worst (a) make a genuine newer release install a bit earlier, (b) make one attempt fail (3 failures
and the board gives up on that version). Plain http on the LAN is fine because the image is checked against a signed SHA-256.
The `pause`/`rollout` fields of the website don't apply to a push from the PC (you are the owner asking); everything signed does.

Limits: the PC and the NOCTIS must be on the same network, and the router must not isolate Wi-Fi devices ("client isolation"
is common on guest networks and phone hotspots; if the tool finds nothing, that is the first suspect, and `--also <address>` asks one
NOCTIS directly). A NOCTIS that doesn't have this firmware yet needs one cable flash first. Windows asks once to allow Python
on the network.

## What the owner sees

Once the board and bridge support the same update protocol, the owner can check and install from the app. For builds with
the auto-install opt-in change, automatic installs stay off until the owner enables them. When available, the phone shows
the version, "Update 1.0.1 is ready" with the one-line notes, and an Install button that says why when it can't ("Not now:
an alarm rings within 90 minutes."). While it downloads (about 4 MB, a minute or two) Xiaozhi's own "Upgrading" message and progress are shown (how that looks on the NOCTIS screen is not checked yet),
then it restarts. Nothing in the NOCTIS UI itself has a button yet (see "Open").

### Messages between the phone and NOCTIS (for whoever owns the bridge)

The state NOCTIS already sends (the `read` snapshot with alarms and night) now also carries, when updates are set up:

```json
"fw": {"v": "1.0.0", "state": "idle|available|checking|installing|trial", "auto": true, "checked": 1765720000,
       "latest": "1.0.1", "notes": "Smoother sunrise.", "size": 3012345, "why": "an alarm rings within 90 minutes",
       "cable": false, "pct": 40, "last": "Updated to 1.0.0"}
```

`latest`, `notes`, `size` only when an installable update exists. `why` = it can't start this minute. `pct` while installing.
`last` = the last thing worth telling the owner ("Update 1.0.1 didn't work, NOCTIS went back to 1.0.0"). **A NOCTIS without
the `fw` key can't take updates** (old firmware, or no key yet).

New operations, same sealed channel and same replay protection as `alarms` / `start` / `finish`:

| op | extra fields | what happens |
|---|---|---|
| `fwcheck` | none | look for an update on the next quiet moment; the state then shows it |
| `fwinstall` | `v`: the version the phone showed | install that version if it is still the announced one and it is a good moment; error text otherwise |
| `fwauto` | `on`: 1 or 0 | automatic updates on or off |

All three answer with the fresh state, or `{"error": "..."}` with words the owner can read. **The bridge (the Cloudflare worker)
is not in any repo I could see; it has to pass these three ops to the board and the `fw` key back unchanged.** If it filters
ops or state keys by name it needs those names added.

## Test plan before the first real release

Do these on a board you can reach by cable. None of it has been done.

1. Flash the new firmware by cable. Serial log: `NoctisOta` lines, no key warning. Phone/devcon shows `fw.v`.
2. Publish `1.0.1` with `--rollout 100`. Ask for a check. `fw.latest` appears. Press Install with the board idle: it should
   show Upgrading, download, restart. After 3 minutes the log says "marked good". Wake word, voice, alarms, clock and the
   screen all still work (the round stops the audio for a few seconds and restarts it: **check that hold-to-ask voice still works
   after a check that found nothing**).
3. Set an alarm 40 minutes ahead and press Install: refused with the reason. Start a night: refused.
4. Start an install, then (while it downloads) start sleep tracking: the download stops, nothing is flashed.
5. Publish a deliberately broken `1.0.2` (for example a build that hangs in `app_main`). Install it: the board must come back on
   `1.0.1` within about 10 minutes, `fw.last` says it went back, and `1.0.2` is not offered again.
6. Pull the power while downloading: it must start normally on the old version.
7. Publish with a tampered `noctis.json` (change the notes by one letter): the board must log "SIGNATURE CHECK FAILED" and do nothing.
8. Check internal RAM during the check and download (devcon `tasks` and the `NoctisOta` serial log lines: `OTA SRAM headroom before TLS` and `OTA SRAM peak usage`):
   confirm `free_internal >= 20480` B before TLS and peak free internal SRAM stays safely above MQTT/audio starvation. The download buffer allocates from PSRAM first (`MALLOC_CAP_SPIRAM`).
9. Check the size: `build/xiaozhi.bin` must be smaller than 0x3F0000 bytes (`publish.py` says so if not).
10. **Pre-release hardware validation sign-off checklist** (must be completed on a real ESP32-S3 before any customer rollout):
    - [ ] Cable flash with `noctis_ota_key.h` enrolled -> no `"no signing key"` warning
    - [ ] Full download + flash write + reboot -> `fw.state` transitions cleanly
    - [ ] 3-minute healthy confirm -> serial logs `"marked good"`
    - [ ] Deliberately broken image -> automatic rollback within 10 minutes
    - [ ] Peak internal SRAM during TLS OTA logged and verified >= 16 KB free
    - [ ] Audio playback, alarm ringing/snooze, UI responsiveness verified post-OTA

## What was tested (2026-12-14, in the cloud, no board)

- The signing and checking code (`noctis_ota_verify.c` and `publish.py`'s signing): 35 checks on a PC against signatures made by
  the Python side, using Mbed TLS 3.6. Includes a changed field, a wrong key, the empty placeholder key, a flipped bit, broken
  JSON, version ordering, the streamed fingerprint.
- `publish.py` end to end with a fake image, and its output accepted by the C checker.
- Dev workflow: `python tools/ota/test/test_publish.py` tests the real CLI against isolated synthetic files and temporary
  keys, including rehearsal, read-back verification, rollout changes, and rejection of older, changed or tampered images.
- Compiled with ESP-IDF 6.1 (Mbed TLS 4.1) against the pinned Xiaozhi commit: `noctis_update.cc`, `noctis_ota_verify.c`,
  the patched `ota.cc`, `application.cc`, `mcp_server.cc`, and `noctis_board.cc` (its only errors are the old, unrelated
  `OGG_NOCTIS_*` sound names, which also need `night_transport.inc`, a file that is not in the repo).
- `setup.bat`'s patch order applies cleanly on LF and CRLF checkouts.
- PC route (2026-12-14): `tools/ota/test/run_lan_test.py` runs `update_all.py` against a FAKE board that speaks the same UDP messages
  (23 checks: nothing found, `--list`, behind board updated, up-to-date board left alone, "not now" refusal, wrong key, damaged
  download, release that doesn't match its announcement never sent). `noctis_update.cc` with the listener compiles with ESP-IDF 6.1.
  The listener's C code itself has only been compiled, not run.

**Not tested:** the board's UDP listener and the plain-http download on a real board, whether the open UDP port costs too much
internal RAM next to the wake word (AGENTS.md rule 1: it is one small socket, polled from the 1 s tick, no extra task, but unmeasured),
a full firmware build and anything on a real board: the download, the flash write, the restart, the rollback,
the audio restart after a check, the "Upgrading" screen, the phone messages through the bridge, the RAM use of the check.

## Open

- On-device trigger hook: Settings > Device can call `noctis_update_request("check", nullptr, why, sizeof why)` and `noctis_update_request("install", ver, why, sizeof why)` directly (same guarded entrypoints used by the paired phone app). Full UI layout placement in Settings > Device awaits simulator/hardware review.
- `night_transport.inc` and `server/private-sync/sync.example.h` are present in the repo. Production boards load per-device `sync_route`/`sync_secret` from NVS (`sleepos` namespace); the leaked dev `sync.h` was removed and gitignored.
- Updating the music/assets partition, the bootloader or the partition table still needs a cable.
