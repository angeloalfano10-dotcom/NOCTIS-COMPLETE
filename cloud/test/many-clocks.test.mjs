// Several people, several clocks, one bridge: nobody reaches anyone else's.
import test from "node:test";
import assert from "node:assert/strict";
import { alarmItem, alarmRow, C, http, linkPhone, makeBridge, pretendClock, settle } from "./helpers.mjs";

async function while_(clocks, promise) {
  let done = false;
  const out = promise.finally(() => { done = true; });
  while (!done) { for (const c of clocks) await c.poll(); await settle(); }
  return out;
}

test("ten clocks: each phone reads and saves the alarms of its own clock only", async () => {
  const names = Array.from({ length: 10 }, (_, i) => "clock" + i);
  const { bridge, clocks } = await makeBridge(names);
  const toys = clocks.map((c, i) => pretendClock(bridge, c, [alarmRow("own" + i, 6)]));
  for (const t of toys) await t.poll();
  const phones = [];
  for (const n of names) phones.push(await linkPhone(bridge, n));
  const seen = await while_(toys, Promise.all(phones.map((p) => p.ask("inspect"))));
  seen.forEach((r, i) => { assert.equal(r.ok, true, r.error); assert.deepEqual(r.state.alarms.map((a) => a.id), ["own" + i]); assert.equal(r.state.alarmOwner, true); });

  const saved = await while_(toys, phones[7].ask("alarms", { list: [alarmItem("new7", "08:00")], revision: 1 }));
  assert.equal(saved.ok, true, saved.error);
  toys.forEach((t, i) => assert.equal(t.rows[0].id, i === 7 ? "new7" : "own" + i));
  toys.forEach((t, i) => assert.equal(t.handled.length, i === 7 ? 2 : 1));
});

test("a phone linked to one clock is not the owner of another, and sees only its own settings", async () => {
  const { bridge, clocks } = await makeBridge(["a", "b"], { cal: { connected: async (u) => u === "user-a", run: async () => ({ summary: "a@example.com", items: [] }), disconnectAll: async () => 1 } });
  const toys = clocks.map((c) => pretendClock(bridge, c, []));
  for (const t of toys) await t.poll();
  const a = await linkPhone(bridge, "a"), b = await linkPhone(bridge, "b");
  assert.equal((await while_(toys, a.ask("settings", { nickname: "Ann" }))).ok, true);
  const other = await while_(toys, b.ask("settings", { nickname: "Ben" }));
  assert.equal(other.ok, true, other.error);
  assert.equal(other.state.settings.nickname, "Ben");
  assert.equal(other.state.calendar.linked, false);
  assert.equal(bridge.settingsOf("a").nickname, "Ann");
  assert.equal(await bridge.isOwner(a.channel, "b"), false);
  // a forged request that names the other clock has nowhere to say so: the board comes from the link, not from the message
  assert.equal((await while_(toys, b.ask("forget", { board: "a" }))).ok, true);
  assert.equal(bridge.settingsOf("a").nickname, "Ann");
  assert.equal(await bridge.isOwner(a.channel, "a"), true);
  assert.equal(await bridge.isOwner(b.channel, "b"), false);
});

test("one clock that never answers does not make another person wait", async () => {
  const { bridge, clocks } = await makeBridge(["a", "b"]);
  const [silent, awake] = clocks.map((c) => pretendClock(bridge, c, [alarmRow("x", 6)]));
  silent.silent = true;
  for (const t of [silent, awake]) await t.poll();
  const a = await linkPhone(bridge, "a"), b = await linkPhone(bridge, "b");
  const stuck = a.ask("inspect");
  await settle();
  assert.equal(bridge.bedBusy, true);
  const began = Date.now();
  const r = await while_([silent, awake], b.ask("inspect"));
  assert.equal(r.ok, true, r.error);
  assert.ok(Date.now() - began < 2000);
  bridge.bedWait.resolve(null);
  assert.equal((await stuck).ok, false);
});

test("owners of every clock survive a restart", async () => {
  const first = await makeBridge(["a", "b"]);
  const a = await linkPhone(first.bridge, "a"), b = await linkPhone(first.bridge, "b");
  const again = await makeBridge(["a", "b"], { storage: first.storage });
  assert.equal(await again.bridge.isOwner(a.channel, "a"), true);
  assert.equal(await again.bridge.isOwner(b.channel, "b"), true);
  assert.equal(await again.bridge.isOwner(a.channel, "b"), false);
});

test("the newest linked phone is the owner; the one before stays linked", async () => {
  for (const name of ["a", "b"]) {
    const { bridge, clocks } = await makeBridge(["a", "b"]);
    const toys = clocks.map((c) => pretendClock(bridge, c, []));
    for (const t of toys) await t.poll();
    const old = await linkPhone(bridge, name);
    assert.equal(await bridge.isOwner(old.channel, name), true);
    const fresh = await linkPhone(bridge, name);          // a new or reinstalled phone, the old one never unlinked
    assert.equal(await bridge.isOwner(fresh.channel, name), true);
    assert.equal(await bridge.isOwner(old.channel, name), false);
    assert.equal((await while_(toys, fresh.ask("settings", {}))).ok, true);
    assert.equal((await while_(toys, old.ask("settings", {}))).ok, false);
    assert.equal((await while_(toys, old.ask("inspect"))).ok, true);
    assert.equal(await bridge.isOwner(fresh.channel, name === "a" ? "b" : "a"), false);
  }
});

test("an owner mark whose phone is no longer linked does not lock everyone out", async () => {
  const { bridge } = await makeBridge(["a"]);
  bridge.bedside.owner = "f".repeat(64);
  const phone = await linkPhone(bridge, "a");
  assert.equal(await bridge.isOwner(phone.channel, "a"), true);
});

test("a mistake in the list of extra clocks leaves the first clock working", async () => {
  const { bridge } = await makeBridge(["a", "b"], { env: { NOCTIS_FLEET: JSON.stringify([{ name: "b", topic: "line-a", key: "02".repeat(32) }]) } });
  assert.equal(bridge.beds.size, 0);
  const phone = await linkPhone(bridge, "a");
  assert.equal(await bridge.isOwner(phone.channel, "a"), true);
});

test("each clock's calendar feed opens with its own key, and a clock without a key gets none", async () => {
  const cal = { connected: async () => true, run: async (user) => ({ summary: user, items: [{ id: "1", summary: "Day of " + user, start: { dateTime: new Date(Date.now() + 3600000).toISOString() }, end: {} }] }) };
  const boards = ["a", "b", "c"].map((name, i) => ({ name, user_id: "user-" + name, timezone: "UTC", mac: "02:00:00:00:00:0" + i }));
  const { bridge, clocks } = await makeBridge(["a", "b"], { cal, env: { BOARDS_JSON: JSON.stringify(boards.slice(0, 2)), BOARDS_JSON_2: JSON.stringify(boards.slice(2)) } });
  await bridge.tickFeeds();
  const feeds = bridge.boards.map((b) => bridge.relay.latest(b.feed));
  const open = async (i, k) => C.unseal(C.unhex(clocks[k].key), feeds[i].message, bridge.boards[i].feed);
  assert.match(await open(0, 0), /Day of user-a/);
  assert.match(await open(1, 1), /Day of user-b/);
  assert.equal(await open(0, 1), null);
  assert.equal(feeds[2], null);
  assert.equal(bridge.boards.length, 3);
});

test("everyone behind one address can still use their linked phone", async () => {
  const { bridge } = await makeBridge(["a"]);
  const phone = await linkPhone(bridge, "a");
  for (let i = 0; i < 121; i++) await http(bridge, "stranger-topic-" + i, { method: "POST", body: "x", ip: "198.51.100.7" });
  assert.equal((await http(bridge, "stranger", { method: "POST", body: "x", ip: "198.51.100.7" })).status, 429);
  assert.equal((await http(bridge, `noctis-app-${phone.channel}-up`, { method: "POST", body: "{}", ip: "198.51.100.7" })).status, 200);
});

test("a second phone or tablet can start and end the night, on its own clock only", async () => {
  const { bridge, clocks } = await makeBridge(["a", "b"]);
  const toys = clocks.map((c) => pretendClock(bridge, c, []));
  for (const t of toys) await t.poll();
  const tablet = await linkPhone(bridge, "b");
  await linkPhone(bridge, "b");                        // linked later, so this one is now the owner
  assert.equal(await bridge.isOwner(tablet.channel, "b"), false);
  for (const [op, args] of [["start", {}], ["finish", { start: 1700000000 }], ["receipt", { start: 1700000000, slices: 4 }]]) {
    const r = await while_(toys, tablet.ask(op, args));
    assert.equal(r.ok, true, op + ": " + r.error);
  }
  assert.deepEqual(toys[1].handled.map((c) => c.op), ["start", "finish", "receipt"]);
  assert.equal(toys[0].handled.length, 0);
});
