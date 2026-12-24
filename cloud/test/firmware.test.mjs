import assert from "node:assert/strict";
import test from "node:test";
import { firmwareArgs, readFirmware, requireFirmwareReply, firmwareRequest, isFirmwareOp } from "../src/firmware.js";

const board = { name: "desk", timezone: "Asia/Nicosia" };
const fw = { v: "1.0.0", state: "available", latest: "1.1.0", can_queue: true, queued: "1.1.0",
  verified: "1.0.0", rolled_back: "0.9.7", extra: { future: true } };
const raw = { fw, rev: 0, rows: [] };

test("only known operations and their own arguments pass", () => {
  assert.deepEqual(firmwareArgs("fwcheck"), {});
  for (const op of ["fwinstall","fwcancel"])
    assert.deepEqual(firmwareArgs(op, { v: "1.1.0-rc.1" }), { v: "1.1.0-rc.1" });
  assert.deepEqual(firmwareArgs("fwcancel", {}), {});
  assert.equal(isFirmwareOp("fwrestart"), false);
  assert.throws(() => firmwareArgs("fwrestart"));
  assert.throws(() => firmwareArgs("fwinstall", {}));
  for (const v of ["", "1".repeat(17), null, true, "1\n", "../bad", "a/b", { v: "1" }])
    assert.throws(() => firmwareArgs("fwinstall", { v }));
  assert.throws(() => firmwareArgs("fwcancel", { v: null }));
  assert.throws(() => firmwareArgs("fwcheck", { op: "install" }));
  assert.throws(() => firmwareArgs("fwinstall", { v: "1.1.0", url: "invalid" }));
});

test("false and zero survive automatic-update controls", () => {
  for (const on of [true, false, 0, 1]) assert.deepEqual(firmwareArgs("fwauto", { on }), { on });
  for (const on of [null, 2, "false", "0", {}]) assert.throws(() => firmwareArgs("fwauto", { on }));
});

test("a release, missing board or old clock is not a firmware acknowledgment", () => {
  for (const reply of [null, { build: "1.1.0" }, { firmware: "1.1.0" }, { ...raw, boardOffline: true },
      { ...raw, fw: { v: "1.0.0" } }, { ...raw, fw: null }, { fw }, { ...raw, rev: "1" }])
    assert.throws(() => requireFirmwareReply(reply), /confirm/);
  assert.equal(readFirmware({ boardOffline: true, fw }), undefined);
  assert.equal(readFirmware({ build: "1.0.0" }), undefined);
  assert.throws(() => requireFirmwareReply({ error: "Alarm due soon." }), /Alarm due soon/);
});

test("only the device supplies install, trial, verification, queue and rollback status", () => {
  for (const state of ["idle","checking","available","installing","trial","future"]) {
    const current = { ...fw, state };
    const reply = { ...raw, fw: current };
    requireFirmwareReply(reply);
    assert.deepEqual(readFirmware(reply), current);
  }
  const trial = { v: "1.1.0", state: "trial" };
  assert.deepEqual(readFirmware({ fw: trial }), trial);
});

test("reject other boards and non-owners before any dispatch", async () => {
  const b = { bedside: { board: board.name }, bedRequest() { assert.fail(); } };
  const ask = (target, owner) => firmwareRequest(b, target, owner, "phone", "r", "fwcheck", {});
  await assert.rejects(ask(board, false), /owner/);
  await assert.rejects(ask({ ...board, name: "other" }, true), /owner/);
  b.bedside = null;
  await assert.rejects(ask(board, true), /owner/);
});

test("preserve owner target, channel and request ID; use the new board snapshot", async () => {
  const b = { bedside: { board: board.name }, snap: new Map(), appState: async () => ({ name: "clock", fw: null, boardOffline: true }),
    bedRequest: async (...args) => {
      assert.deepEqual(args, [true, "phone", "r", "fwinstall", { v: "1.1.0" }, board.timezone, board.name]);
      return { fw, alarms: [], revision: 0 };
    } };
  const out = await firmwareRequest(b, board, true, "phone", "r", "fwinstall", { v: "1.1.0" });
  assert.deepEqual(out, { name: "clock", fw, alarms: [], revision: 0 });
  assert.deepEqual(b.snap.get("desk")[1].fw, fw);
});

test("lost contact never turns into a cached success or automatic retry", async () => {
  let sent = 0;
  const b = { bedside: { board: board.name }, snap: new Map([["desk", [0, { fw }]]]),
    appState: async () => { assert.fail(); }, bedRequest: async () => { sent++; throw new Error("No reply."); } };
  const ask = () => firmwareRequest(b, board, true, "phone", "r", "fwinstall", { v: "1.1.0" });
  await assert.rejects(ask(), /No reply/);
  assert.equal(sent, 1);
  b.bedRequest = async () => ({ fw, boardOffline: true });
  await assert.rejects(ask(), /Refresh/);
  assert.equal(b.snap.get("desk")[0], 0);
});
