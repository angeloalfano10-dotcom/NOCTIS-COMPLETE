import assert from "node:assert/strict";
import { Bridge3 } from "../src/index.js";
import { Relay } from "../src/relay.js";
import { wallSeconds } from "../src/time.js";
import { b64, seal, sha256hex, randomHex, unhex, unseal } from "../src/crypto.js";

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const zone = "Europe/Chisinau";

// NOCTIS merge. The device discards envelopes older than 45 seconds before dispatch.
{
  const relay = new Relay();
  const key = randomHex(32);
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    bedside: { topic: "clock", key }, relay, lastSeq: 0,
  });
  for (const op of ["read", "alarms"]) {
    const received = new Promise(resolve => relay.subscribe("clock-in", resolve));
    const pending = bridge.exchange({ op }, zone);
    const msg = await received;
    const cmd = JSON.parse(await unseal(unhex(key), msg.message, msg.topic));
    bridge.bedWait.resolve({ seq: cmd.seq });
    await pending;
    assert.equal(msg.time, cmd.wall);
    assert.ok(cmd.wall + 3 - msg.time <= 45);
    assert.ok(cmd.wall + 46 - msg.time > 45);
    assert.ok(Math.abs(Date.now() - relay.topics.get(msg.topic).at(-1).ms) < 5000);
    assert.ok(Math.abs(Date.now() / 1000 - relay.publish("phone", "hello").time) < 5);
  }
  console.log("PASS clock command timestamps and UTC retention");
}

// NOCTIS merge. A local alarm change wakes the paired owner only.
{
  const key = randomHex(32), phoneKey = unhex(randomHex(32)), dn = "clock-out";
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    bedside: { key, board: "b", owner: await sha256hex("owner") },
    byName: new Map([["b", { name: "b", timezone: zone }]]),
    snap: new Map([["b", [Date.now(), { revision: 10 }]]]),
    st: { links: { guest: { board: "b" }, owner: { board: "b", key: b64(phoneKey) } } },
    relay: new Relay(),
  });
  async function notify(alarmRevision, wall = wallSeconds(zone)) {
    const message = await seal(unhex(key), JSON.stringify({ alarmRevision, wall }), dn);
    await bridge.bedReply(dn, { message });
  }
  await notify(9);
  await notify(11, wallSeconds(zone) - 60);
  assert.equal(bridge.snap.get("b")[1].revision, 10);
  await notify(11);
  await notify(11);
  assert.equal(bridge.snap.has("b"), false);
  assert.equal(bridge.relay.latest("noctis-app-guest-dn"), null);
  const topic = "noctis-app-owner-dn";
  const messages = bridge.relay.since(topic, "all");
  assert.equal(messages.length, 1);
  const text = await unseal(phoneKey, JSON.parse(messages[0].message).box, topic);
  assert.deepEqual(JSON.parse(text), { alarmRevision: 11 });
  console.log("PASS sealed owner-only alarm revision notification");
}

// ---- instant delivery: a held request is answered the moment a message arrives
{
  const relay = new Relay();
  const first = relay.publish("t-in", "one", { quiet: true });
  const ask = (since, wait) => relay.handle(new Request(`https://x/t-in/json?poll=1&since=${since}&wait=${wait}`), new URL(`https://x/t-in/json?poll=1&since=${since}&wait=${wait}`));
  // nothing newer than `first`: the request waits, then gets the next message right away
  const began = Date.now();
  const held = ask(first.id, 10);
  await sleep(150);
  const second = relay.publish("t-in", "two", { quiet: true });
  const body = (await (await held).text()).trim().split("\n").map(JSON.parse);
  assert.equal(body.length, 1);
  assert.equal(body[0].message, "two");
  assert.equal(body[0].id, second.id);
  assert.ok(Date.now() - began < 1500, "delivered in well under a second after publishing");
  // nothing arrives: it ends empty after the wait, so the device simply asks again
  const t0 = Date.now();
  const empty = await (await ask(second.id, 1)).text();
  assert.equal(empty, "");
  assert.ok(Date.now() - t0 >= 900 && Date.now() - t0 < 3000);
  // a message already waiting is returned at once, and old behaviour (no wait=) still answers at once
  const third = relay.publish("t-in", "three", { quiet: true });
  const t1 = Date.now();
  assert.equal((await (await ask(second.id, 20)).text()).includes(third.id), true);
  assert.ok(Date.now() - t1 < 500);
  const plain = await relay.handle(new Request("https://x/t-in/json?poll=1&since=latest"), new URL("https://x/t-in/json?poll=1&since=latest"));
  assert.equal(JSON.parse((await plain.text()).trim()).message, "three");
  console.log("PASS instant delivery (long poll)");
}

// ---- a person's action beats a background refresh, and "finish" retries once
{
  const key = randomHex(32);
  const published = [];
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    bedside: { board: "b", topic: "t", key }, byName: new Map([["b", { name: "b", timezone: zone }]]), log() {},
    store: { get: () => undefined, put: () => {} }, relay: { publish: (topic, msg) => published.push(topic) },
    lastSeq: 0, bedBusy: false, snap: new Map(),
  });
  const started = Date.now();
  const read = bridge.bedRequest(true, "phone", "", "read", {}, zone);          // the board never answers this one
  await sleep(100);
  assert.equal(bridge.bedOp, "read");
  const finish = bridge.bedRequest(true, "phone", "rid-1", "finish", { start: 1700000000 }, zone);
  await assert.rejects(read, /hasn.t confirmed/);
  assert.ok(Date.now() - started < 3000, "the refresh was dropped at once instead of holding the line for 7 s");
  await sleep(100);
  assert.equal(bridge.bedOp, "finish");
  assert.equal(published.length, 2, "the finish command went out right after");
  bridge.bedWait.resolve({ seq: bridge.bedWait.seq, start: 100, wake: 200, data: "AAAA" });
  const night = await finish;
  assert.equal(night.data, "AAAA");
  assert.equal(night.wake - night.start, 100, "start and wake keep their distance after the time-zone conversion");
  assert.equal(bridge.bedBusy, false);
  console.log("PASS a person's action beats a background refresh");
}
{
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    bedside: { board: "b", topic: "t", key: randomHex(32) }, byName: new Map(), log() {},
    store: { get: () => undefined, put: () => {} }, bedBusy: false, snap: new Map(),
  });
  let calls = 0;
  bridge.exchange = async () => {
    calls++;
    if (calls === 1) throw new Error("NOCTIS hasn’t confirmed. Check its screen and refresh before trying again.");
    return { start: 5, wake: 6, data: "AB" };
  };
  assert.equal((await bridge.bedRequest(true, "phone", "rid-2", "finish", { start: 1700000000 }, zone)).data, "AB");
  assert.equal(calls, 2, "finish asked the board a second time");
  calls = 0;
  bridge.exchange = async () => { calls++; throw new Error("NOCTIS hasn’t confirmed. Check its screen and refresh before trying again."); };
  await assert.rejects(bridge.bedRequest(true, "phone", "rid-3", "read", {}, zone), /hasn.t confirmed/);
  assert.equal(calls, 1, "a background refresh is never retried");
  calls = 0;
  bridge.exchange = async () => { calls++; throw new Error("Check the clock and time zone on NOCTIS."); };
  await assert.rejects(bridge.bedRequest(true, "phone", "rid-4", "finish", { start: 1700000000 }, zone), /clock/);
  assert.equal(calls, 1, "a board that answered with an error is not asked again");
  console.log("PASS finish retries once, refreshes never do");
}

{
  const board = { name: "clock", timezone: zone };
  const token = randomHex(32);
  const old = await sha256hex("old");
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    bedside: { board: board.name, owner: old }, byName: new Map([[board.name, board]]),
    st: { links: { old: { board: board.name }, guest: { board: board.name, pairedAt: 1 } } },
    store: { async put(k) { if (typeof k === "object") assert.ok(!k.app_state.alarmResume); } },
    log() {}, snap: new Map(), appState: async () => ({}),
    boardSnapshot: async () => ({ revision: 12, alarms: [] })
  });
  const request = (ch, op, args) => bridge.appRequest(ch, bridge.st.links[ch], { op, args });
  assert.ok((await request("old", "unlink", { release: await sha256hex(token) })).ok);
  assert.ok(!bridge.st.links.old);
  assert.equal((await request("guest", "hello", { resume: token })).state.alarmOwner, false);
  for (const ch of ["first", "second"]) bridge.st.links[ch] = { board: board.name, pairedAt: Date.now()+1 };
  assert.equal((await request("first", "hello", { resume: randomHex(32) })).state.alarmOwner, false);
  const grant = bridge.st.alarmResume;
  grant.until = 0;
  assert.equal((await request("first", "hello", { resume: token })).state.alarmOwner, false);
  grant.until = Date.now()+10000;
  const replies = await Promise.all(["first","second"].map(ch => request(ch, "hello", { resume: token })));
  assert.equal(replies.filter(r => r.state.alarmOwner && r.state.revision === 12).length, 1);
  assert.ok(!bridge.st.alarmResume);
  assert.equal((await request("guest", "alarms", {})).ok, false);
  console.log("PASS alarm ownership resumes once on a newly paired phone");
}
