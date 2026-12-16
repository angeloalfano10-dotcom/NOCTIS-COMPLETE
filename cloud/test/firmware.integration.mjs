import assert from "node:assert/strict";
import test from "node:test";
import { Bridge3 } from "../src/index.js";
import { firmwareRequest } from "../src/firmware.js";

const board = { name: "desk", timezone: "Asia/Nicosia" };
const fw = { v: "1.0.0", state: "available", latest: "1.1.0", can_queue: true, queued: "1.1.0" };
function clock() {
  const sent = [], claimed = [];
  return Object.assign(Object.create(Bridge3.prototype), {
    bedside: { board: board.name }, snap: new Map(), sent, claimed, log() {},
    claim: async (channel, rid) => { claimed.push([channel, rid]); },
    appState: async () => ({ name: "desk" }),
    exchange: async cmd => { sent.push(cmd); return { rev: 1, rows: [], fw }; },
  });
}

test("phone actions use the real owner-only bedRequest and fresh snapshot path", async () => {
  const b = clock();
  for (const [op, args] of [["fwcheck", {}], ["fwinstall", { v:"1.1.0" }], ["fwcancel", { v:"1.1.0" }],
                          ["fwcancel", {}], ["fwauto", { on:false }]]) {
    const id = "r" + b.sent.length;
    const result = await firmwareRequest(b, board, true, "phone", id, op, args);
    assert.deepEqual(result.fw, fw);
    assert.deepEqual(b.sent.at(-1), { op, ...args });
    assert.deepEqual(b.claimed.at(-1), ["phone", id]);
    assert.equal(b.bedBusy, false);
    assert.equal(b.sent.length, b.claimed.length);
  }
  const normal = await b.bedRequest(true, "phone", "", "read", {}, board.timezone);
  assert.deepEqual(normal.fw, fw);
  assert.equal(b.claimed.length, 5);
});

test("reject invalid requests before exchange and preserve board refusals", async () => {
  const b = clock();
  const send = (op, args = {}, owner = true) => b.bedRequest(owner, "phone", "r", op, args, board.timezone);
  await assert.rejects(send("fwinstall", {}), /Refresh/);
  await assert.rejects(send("fwcheck", {}, false), /owner/);
  assert.equal(b.sent.length, 0);
  assert.equal(b.claimed.length, 0);
  let attempts = 0;
  b.exchange = async () => { attempts++; return { error: "Not now: alarm due." }; };
  await assert.rejects(send("fwinstall", {v:"1.1.0"}), /alarm due/);
  assert.equal(attempts, 1);
  b.exchange = async () => ({ rev: 2, rows: [] });
  await assert.rejects(send("fwcheck"), /confirm/);
  const old = await send("read");
  assert.equal("fw" in old, false);
  assert.equal(b.bedBusy, false);
});
