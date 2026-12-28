// How long a phone waits. A kept answer goes out at once while the clock is there, and the clock is kept listening while a
// phone is in use.
import test from "node:test";
import assert from "node:assert/strict";
import { alarmItem, alarmRow, C, http, linkPhone, makeBridge, pretendClock, settle, T } from "./helpers.mjs";
import { consoleRoute } from "../src/console.js";

// The clock's signed poll, as the firmware sends it: it is how the bridge knows the clock is there.
async function clockAsks(bridge, clock) {
  const topic = clock.topic + "-in", ts = T.wallSeconds("UTC");
  await http(bridge, topic + "/json?poll=1&since=latest", { headers: { "x-board-auth": `${ts}.${await C.hmacHex(C.unhex(clock.key), `feed:${topic}:${ts}`)}` } });
}

// Runs `ask` while the clock keeps looking for commands, until the answer is in.
async function served(clock, ask) {
  let done = false;
  const answer = ask().finally(() => { done = true; });
  while (!done) { await clock.poll(); await settle(); }
  return answer;
}

async function paired() {
  const made = await makeBridge(["a"], { env: { CONSOLE_TOKEN: "console-token-for-tests" } });
  const clock = pretendClock(made.bridge, made.clocks[0], [alarmRow("a1", 7)]);
  const phone = await linkPhone(made.bridge, "a");
  return { ...made, clock, phone };
}

const age = (bridge, ms) => { bridge.snap.get("a")[0] -= ms; };

test("a kept answer goes out at once while the clock is there, and a new read runs behind it", async () => {
  const { bridge, clocks, clock, phone } = await paired();
  await served(clock, () => phone.ask("hello"));
  age(bridge, 3600000);                                   // an hour later nothing has changed
  await clockAsks(bridge, clocks[0]);
  clock.handled.length = 0;
  const reply = await phone.ask("hello", { fresh: true });  // the clock is not polled here: nothing may wait for it
  assert.equal(reply.state.alarms[0].time, "07:00");
  assert.ok(!reply.state.boardOffline);
  await settle();                                         // the read goes out just after the answer
  await clock.poll();
  assert.deepEqual(clock.handled.map((c) => c.op), ["read"]);
  await settle();
  assert.ok(Date.now() - bridge.snap.get("a")[0] < 5000);
});

test("a change the read finds is announced to the phone", async () => {
  const { bridge, clocks, clock, phone } = await paired();
  await served(clock, () => phone.ask("hello"));
  age(bridge, 60000);
  await clockAsks(bridge, clocks[0]);
  clock.rows = [alarmRow("a1", 9)];
  clock.rev = 2;
  const before = bridge.relay.since(`noctis-app-${phone.channel}-dn`, "all").length;
  assert.equal((await phone.ask("hello")).state.alarms[0].time, "07:00");
  await settle();
  await clock.poll();
  await settle();
  const sent = bridge.relay.since(`noctis-app-${phone.channel}-dn`, "all").slice(before);
  const key = C.unb64(bridge.st.links[phone.channel].key);
  const notices = await Promise.all(sent.map(async (m) => JSON.parse(await C.unseal(key, JSON.parse(m.message).box, m.topic))));
  assert.deepEqual(notices, [{ alarmRevision: 2 }]);
  assert.equal((await phone.ask("hello")).state.alarms[0].time, "09:00");
});

test("after a refused save the phone waits for what the clock really has", async () => {
  const { bridge, clocks, clock, phone } = await paired();
  await served(clock, () => phone.ask("hello"));
  await clockAsks(bridge, clocks[0]);
  bridge.exchange = ((real) => async (cmd, ...rest) => {
    if (cmd.op === "alarms") throw new Error("NOCTIS could not validate or store this alarm.");
    return real.call(bridge, cmd, ...rest);
  })(bridge.exchange);
  const refused = await phone.ask("alarms", { list: [alarmItem("a1", "08:00")], revision: 1 });
  assert.equal(refused.ok, false);
  clock.rows = [alarmRow("a1", 6)];
  clock.rev = 3;
  const reply = await served(clock, () => phone.ask("hello", { fresh: true }));
  assert.equal(reply.state.revision, 3);
  assert.equal(reply.state.alarms[0].time, "06:00");
});

test("the clock is read every 20 s while a phone is in use, and left alone afterwards", async (t) => {
  const { bridge, clocks, clock, phone } = await paired();
  t.mock.timers.enable({ apis: ["setTimeout", "Date"], now: Date.now() });
  const reads = [];
  bridge.readBoard = async (channel, board) => { reads.push(board.name); };
  bridge.snap.set("a", [Date.now(), { alarms: [], revision: 1 }]);
  await clockAsks(bridge, clocks[0]);
  await phone.ask("hello");
  for (let i = 0; i < 4; i++) { await clockAsks(bridge, clocks[0]); t.mock.timers.tick(20000); }
  assert.equal(reads.length, 4);
  for (let i = 0; i < 5; i++) { await clockAsks(bridge, clocks[0]); t.mock.timers.tick(20000); }
  assert.equal(reads.length, 4, "a minute and a half after the last request the beat stops");
  assert.equal(bridge.awake.size, 0);
});

test("only a poll signed with the clock's key counts as the clock being there", async () => {
  const { bridge, clocks } = await paired();
  const topic = clocks[0].topic + "-in", ts = T.wallSeconds("UTC");
  const poll = (headers) => http(bridge, topic + "/json?poll=1&since=latest", { headers });
  await poll({});
  await poll({ "x-board-auth": `${ts}.${"0".repeat(64)}` });
  assert.equal(bridge.clockAlive("a"), false);
  await clockAsks(bridge, clocks[0]);
  assert.equal(bridge.clockAlive("a"), true);
  bridge.clockSeen = {};
  await poll({ "x-board-auth": `${ts}.${"0".repeat(64)}` });    // the clock's time is known by now: still not enough
  assert.equal(bridge.clockAlive("a"), false);
});

// Opening the app and changing a time at once: the save must not leave the opening without an answer ("NOCTIS is offline").
for (const [name, first] of [["a save sent while the app is still opening leaves neither unanswered", "hello"],
  ["an app opened while a save is on its way waits for the clock instead of calling it offline", "alarms"]]) {
  test(name, async () => {
    const { clocks, clock, phone, bridge } = await paired();
    await clockAsks(bridge, clocks[0]);
    const send = (op) => phone.ask(op, op === "alarms" ? { list: [alarmItem("a1", "08:00")], revision: 1 } : {});
    let done = 0;
    const one = send(first).finally(() => done++);
    await new Promise((r) => setTimeout(r, first === "alarms" ? 1500 : 30));     // past the second a background read waits
    const two = send(first === "hello" ? "alarms" : "hello").finally(() => done++);
    await new Promise((r) => setTimeout(r, first === "alarms" ? 1500 : 30));
    while (done < 2) { await clock.poll(); await settle(); }
    for (const reply of await Promise.all([one, two])) {
      assert.equal(reply.ok, true, reply.error);
      assert.ok(!reply.state.boardOffline, "the clock is there");
      assert.ok(reply.state.alarms, "and its alarms are shown");
    }
  });
}

test("the control center calls a clock that is asking for commands online, however old its last answer", async () => {
  const { bridge, clocks, clock, phone } = await paired();
  await served(clock, () => phone.ask("hello"));
  age(bridge, 3600000);
  await clockAsks(bridge, clocks[0]);
  const res = await consoleRoute(bridge, new Request("https://bridge.test/admin/console/overview", { headers: { authorization: "Bearer console-token-for-tests" } }), new URL("https://bridge.test/admin/console/overview"));
  assert.equal((await res.json()).device.online, true);
  await settle();
  await clock.poll();                                     // answers the read the overview started
});

test("an idle clock that needs 25 s to look and answer is still heard", async (t) => {
  const { bridge, clocks, clock, phone } = await paired();
  await served(clock, () => phone.ask("hello"));
  const sent = () => bridge.relay.since(clocks[0].topic + "-in", "all").length, before = sent();
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const turn = () => new Promise((r) => setImmediate(r));
  let reply;
  phone.ask("alarms", { list: [alarmItem("a1", "08:00")], revision: 1 }).then((r) => { reply = r; });
  while (sent() === before) await turn();               // the save is on its way to the clock
  t.mock.timers.tick(25000);
  await clock.poll();
  while (!reply) await turn();
  assert.equal(reply.ok, true, reply.error);
});

test("a reply never waits for the calendar service once it has been asked", async () => {
  let asked = 0, slow = false;
  const cal = { connected: async () => { asked++; if (slow) await new Promise(() => {}); return true; }, disconnectAll: async () => false };
  const { bridge } = await makeBridge(["a"], { cal });
  bridge.account = async () => "someone";
  const board = bridge.byName.get("a");
  assert.equal((await bridge.conn(board, "gmail")).linked, true);
  slow = true;
  bridge.conns.get("user-a|gmail")[0] -= 60000;
  assert.equal((await bridge.conn(board, "gmail")).linked, true);   // would hang for ever if it waited
  assert.equal(asked, 2);
});
