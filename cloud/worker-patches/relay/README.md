# NOCTIS relay delivery fix

Use **one** patch for each checkout you maintain. Nothing here deploys, flashes a device or changes an account.

- **Worker checkout:** If you already have `cloud/src/relay.js`, run these commands from the parent of `cloud/` (the folder that contains it). This updates the source in your checkout, not the live Worker.
  ```sh
  git apply --check /path/to/cloud-relay.patch
  git apply /path/to/cloud-relay.patch
  node --test cloud/test/relay.test.mjs
  ```
- **Noctis-ios handoff:** On `codex/bedside-experience` at `3f3b3ce42111c9071ad9c324b97c6744ad46dd4d`, run from that repo's root:
  ```sh
  git apply --check /path/to/noctis-ios-relay.patch
  git apply /path/to/noctis-ios-relay.patch
  ```
  This updates the Worker bundled in `docs/bedside-controls.patch`, including the new regression tests in its test script. It is not the app's main branch. Do not reapply the entire bedside patch to an already-patched checkout.
- If a check fails, stop and compare the current file against the source version. Do not force the patch over newer work.

Replace `/path/to/` with the folder where you extracted the zip. To try the fix with no checkout, run `node --test offline/test/relay.test.mjs` from this folder using Node 22 or 24. No packages, secrets, network or hardware are needed.

## Changes

- Recognise all-digit 12-character message IDs as cursors, not timestamps.
- Page queued clock commands by complete lines, at most four normal commands and 5,000 bytes per cursor poll. A clock that reconnects after a burst can now ask for the next batch instead of discarding an oversized reply. Explicit all/latest requests and phone poll sizes are unchanged.
- Release abandoned polls and cancelled phone streams without waiting for a subsequent publish.

## Checks and limits

The six offline tests exercise the actual HTTP relay handler, using the same encryption helper from the Noctis-ios release-console snapshot. They check ordered delivery, timestamp compatibility, UTF-8 byte counts, cancellations and a full 16-hour synthetic night with missing and measured-quiet intervals. The sleep check verifies transport, not sleep-stage accuracy. Existing retention and queue limits still apply. Nothing here verifies a live account, production Worker, physical device or microphone.
