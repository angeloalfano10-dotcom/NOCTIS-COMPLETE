# Cloud Worker patches (not applied by this repo)

The live NOCTIS cloud Worker (`cloud/`) is not stored in this repository, so these two patches are kept here until they are applied to the real Worker checkout.

- `relay/`: cursor paging and cancelled polls fix. Apply `cloud-relay.patch`, then `node --test cloud/test/relay.test.mjs`.
- `software/`: the bridge for the app's Software screen (fwcheck, fwinstall, fwcancel, fwauto). Apply `cloud-software.patch`, then `npm test` in `cloud/`.

Each folder has its own README and an `offline/` test that runs with Node 22+ and no packages: `node --test offline/test/*.test.mjs`.
Nothing here deploys the Worker. Never push a release without approval.
