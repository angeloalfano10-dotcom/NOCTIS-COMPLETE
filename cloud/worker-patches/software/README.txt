NOCTIS | signed update bridge
=============================

This is the connector between the Software screen and a clock with signed OTA support.
No live Worker, account, release, signing key, clock or store build has been changed.

Which file to use
-----------------
1. For a Worker checkout already containing the bedside controls from 3f3b3ce:
   From the folder containing cloud/src/index.js:

   git apply --check "/path/to/cloud-software.patch"
   git apply "/path/to/cloud-software.patch"
   cd cloud
   node --test test/firmware.test.mjs test/firmware.integration.mjs
   npm test

2. For the Noctis-ios handoff at 3f3b3ce42111c9071ad9c324b97c6744ad46dd4d
   (codex/bedside-experience), from the repo root:

   git apply --check "/path/to/noctis-ios-software-bridge.patch"
   git apply "/path/to/noctis-ios-software-bridge.patch"

   This modifies the Worker inside docs/bedside-controls.patch, not the Swift app.
   It is an ALTERNATIVE to step 1. Do not reapply the entire bedside patch to an
   already-patched checkout. Do not replace the signed OTA branch with the fleet
   console firmware. These are different firmware branches, not a stack.

Both formats contain the same bridge logic. If a patch check fails, stop and
review the actual Worker differences rather than forcing it. The separate relay
fix can be applied independently. Replace /path/to with the extracted folder.

What the connector does
-----------------------
- Routes fwcheck, fwinstall (exact v), fwcancel (v optional) and fwauto (on)
  only for the signed-in owner's own paired clock via the existing sealed path.
- Forwards the board's fw object, including can_queue, queued, verified and
  rolled_back, without generating install success from a cached version.
- Requires a fresh board reply. Offline snapshots omit fw. No automatic
  replay of update commands. A lost reply calls for a refresh, not a resend.
- No update image, release URL or signature comes from the phone. The board
  handles signed downloads, quiet windows, trial boot, confirmation and rollback.

Verification
------------
From this unzipped folder, run (Node 22+):

node --test offline/test/firmware.test.mjs

Seven standalone cases run with no packages, credentials, network or clock.
Three additional checks passed locally with the published Worker dispatch,
owner checks, bedRequest, snapshot and cache code in a reconstruction harness.
Only portions of the Worker are published; this is not a production Worker test.
Both patches were applied to matching source hunks and produced identical files.

Before rollout run the two test files on the complete Worker, then a staging
clock with a paired owner. Confirm (1) automatic updates can be switched off,
(2) queue an exact version during a busy period, cancel it, and re-check,
(3) disconnect during a request: no stale installed state, (4) after a signed
test update the app shows trial, then board-confirmed verified or rollback.
A board without the required signed updater, partitions and provisioning still
needs an initial bootstrap or service. Never push a release without approval.
