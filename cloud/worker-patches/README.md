# Cloud Worker patches (historical reference)

These patches were originally staged before `cloud/src/` was consolidated into this monorepo.
Both patchsets (`relay/` and `software/`) are now integrated directly into `cloud/src/relay.js`, `cloud/src/firmware.js`, and `cloud/src/index.js` — treat `cloud/src/` as the single source of truth.

- `relay/`: integrated into `cloud/src/relay.js` (covered by `cloud/test/relay.test.mjs`).
- `software/`: integrated into `cloud/src/firmware.js` (covered by `cloud/test/firmware.test.mjs` and `cloud/test/firmware.integration.mjs`).

Each folder retains its own README and `offline/` tests (`node --test offline/test/*.test.mjs`).
Nothing here deploys the Worker. Never push a release without approval.
