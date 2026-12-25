# NOCTIS monorepo: notes for Claude

Read README.md first (folder map). Each part keeps its own guide: `firmware/AGENTS.md`, `apps/ios/README.md`,
`apps/android/README.md`, `website/README.md`.

- Run `scripts/check.sh` before saying anything works.
- Never commit secrets (see README, "Things to know").
- Wording rules: NOCTIS wakes with sound and vibration (no sunrise light); voice is hold-to-ask, no wake word; the price is
  EUR 80 launch, EUR 100 regular, never higher; plain words a friend or parent would understand.
- Workflows live in `.github/workflows` and use `apps/ios` / `apps/android` as working directories.
- The website deploys from Nick's `Nickx777/offhours-website` repo until Vercel's Root Directory is switched to `website`.

## Wireless Cloud OTA Releases (for AI agents)

To build and push a new NOCTIS OS update **wirelessly** (no local PC or manual upload needed):

1. Push a tag starting with `fw-v`:
   ```bash
   git tag fw-v1.0.2 && git push origin fw-v1.0.2
   ```
   This triggers `.github/workflows/ota-release.yml`, which builds the ESP32-S3 firmware in the `espressif/idf:v6.1` container with `-DNOCTIS_FLEET_BUILD=1` (embedding the required `NOCTIS-FLEET-S3-4B-NVS-V1` fleet marker) and uploads it straight to:
   `https://noctis-bridge.noctis-bridge.workers.dev/admin/releases/upload`
   using the GitHub Actions secret `NOCTIS_RELEASE_TOKEN` (must match Cloudflare Worker secret `RELEASE_TOKEN`).
2. Or upload an already-built fleet binary directly via CLI:
   ```bash
   RELEASE_TOKEN=... node firmware/tools/ota/push_cloud.mjs <xiaozhi.bin> "Release notes"
   ```
3. Release console & rollout status: `https://noctis-bridge.noctis-bridge.workers.dev/releases`

## Cloud Backend & Multi-Device Notes

- Live Worker: `https://noctis-bridge.noctis-bridge.workers.dev` (deploy with `cd cloud && npx wrangler deploy`).
- Every paired phone/iPad/Android linked to a board can sync alarms (`alarms`, `inspect`) and start/stop sleep (`start`, `finish`, `receipt`). The newest device linked with a code from the clock becomes `bedside.owner` (Angelo, 25 Dec 2026).
- Google Calendar & Gmail accounts are linked to the **NOCTIS board** (`board.user_id`), shared across all connected devices.
- Private OTA signing key (`~/.noctis-ota/signing-key.pem`) must **never** be committed. Store it in GitHub Actions secret `NOCTIS_OTA_SIGNING_KEY` and a private backup.
