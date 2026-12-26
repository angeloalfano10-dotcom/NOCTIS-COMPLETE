// What happens when something is slow, breaks, restarts or is asked twice.
import test from "node:test";
import assert from "node:assert/strict";
import { alarmRow, C, http, linkPhone, makeBridge, memoryStorage, pretendClock, settle, T } from "./helpers.mjs";
import { ipKey } from "../src/net.js";
import { Relay } from "../src/relay.js";
import { Google } from "../src/google.js";
import { Composio } from "../src/composio.js";
import { fleet, verifyOtaManifestSignature } from "../src/fleet.js";
import { toolList } from "../src/tools.js";

const withFetch = async (fake, run) => {
  const real = globalThis.fetch;
  globalThis.fetch = fake;
  try { return await run(); } finally { globalThis.fetch = real; }
};

// ---- restarts
test("a clock still hears the phone after the bridge restarts or a quiet day", async () => {
  const first = await makeBridge(["a"]);
  const clock = pretendClock(first.bridge, first.clocks[0], [alarmRow("x", 6)]);
  first.bridge.relay.publish("line-a-in", await C.seal(C.unhex(first.clocks[0].key), JSON.stringify({ op: "read", seq: 1 }), "line-a-in"), { quiet: true });
  await clock.poll();
  assert.equal(clock.handled.length, 1);
  const again = await makeBridge(["a"], { storage: first.storage });          // the relay's messages are gone
  const same = pretendClock(again.bridge, again.clocks[0], [alarmRow("x", 6)]);
  same.seen = clock.seen;                                                     // the clock did not restart
  const phone = await linkPhone(again.bridge, "a");
  const asked = phone.ask("inspect");
  for (let i = 0; i < 20 && !same.handled.length; i++) { await settle(); await same.poll(); }
  const r = await asked;
  assert.equal(r.ok, true, r.error);
  assert.equal(r.state.alarms[0].id, "x");
});

test("storage that refuses writes doesn't take the bridge down, and nothing is called saved", async () => {
  const storage = memoryStorage();
  storage.put = async () => { throw new Error("rows written limit"); };
  const { bridge } = await makeBridge(["a"], { storage });
  assert.equal((await http(bridge, "some-topic", { method: "POST", body: "hello" })).status, 200);
  await assert.rejects(bridge.updateOwner("a", (o) => { o.settings = {}; }), /couldn't save/);
});

// ---- email
const owner = { a: { contacts: [{ name: "Maria Lee", email: "maria@example.com" }], settings: { nickname: "Ann" } } };
async function mailBridge(run = async () => ({})) {
  const sent = [];
  const made = await makeBridge(["a"], { cal: { connected: async () => true, run: async (user, slug, args) => { sent.push({ user, slug, args }); return run(); } } });
  made.bridge.st.owners = structuredClone(owner);
  const send = (args) => made.bridge.callTool(made.bridge.boards[0], "email.send", args);
  const waited = () => { made.bridge.drafts.get("a").made -= 5000; };
  return { ...made, sent, send, waited };
}

test("an email is written down first, and goes out only when that note is confirmed", async () => {
  const { sent, send, waited, log } = await mailBridge();
  const draft = await send({ to: "maria", subject: "Tomorrow", body: "I will be late." });
  assert.equal(draft.sent, false);
  assert.equal(draft.body, "I will be late.");
  assert.equal(sent.length, 0);
  assert.match((await send({ draft_id: draft.draft_id })).error, /wait for their yes/);
  assert.equal(sent.length, 0, "nobody can have heard it yet");
  waited();
  assert.equal((await send({ draft_id: "00000000" })).sent, undefined);
  // whatever else the second call says, what was read aloud is what goes out
  const done = await send({ draft_id: draft.draft_id, to: "someone@else.example", body: "different" });
  assert.equal(done.sent, true);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].args.recipient_email, "maria@example.com");
  assert.match(sent[0].args.body, /^I will be late\./);
  assert.equal((await send({ draft_id: draft.draft_id })).already, true);
  assert.equal(sent.length, 1, "asked twice, sent once");
  assert.ok(!log.join("\n").includes("late") && !log.join("\n").includes("Maria"));
});

test("a changed note needs a new yes, and an old one runs out", async () => {
  const { bridge, sent, send, waited } = await mailBridge();
  const one = await send({ to: "Maria Lee", body: "First" });
  const two = await send({ to: "Maria Lee", body: "Second" });
  waited();
  assert.ok((await send({ draft_id: one.draft_id })).error);
  bridge.drafts.get("a").made -= 6 * 60000;
  assert.ok((await send({ draft_id: two.draft_id })).error);
  assert.equal(sent.length, 0);
});

test("Gmail going quiet halfway is never sent twice; a clear no can be tried again", async () => {
  const timeout = await mailBridge(async () => { throw Object.assign(new Error("The operation timed out"), { name: "TimeoutError" }); });
  let d = await timeout.send({ to: "maria", body: "Hi" });
  timeout.waited();
  assert.match((await timeout.send({ draft_id: d.draft_id })).error, /may or may not/);
  assert.match((await timeout.send({ draft_id: d.draft_id })).error, /may already/);
  assert.equal(timeout.sent.length, 1);
  let first = true;
  const refused = await mailBridge(async () => { if (first) { first = false; throw new Error("Quota exceeded"); } return {}; });
  d = await refused.send({ to: "maria", body: "Hi" });
  refused.waited();
  await assert.rejects(refused.send({ draft_id: d.draft_id }), /Quota/);
  assert.equal((await refused.send({ draft_id: d.draft_id })).sent, true);
});

test("a day has a highest number of emails", async () => {
  const { bridge } = await mailBridge();
  for (let i = 0; i < 30; i++) await bridge.countEmail("a");
  await assert.rejects(bridge.countEmail("a"), /as many notes/);
  await bridge.countEmail("b");
});

test("the assistant is told about the two steps, and tool calls are logged without their contents", async () => {
  const tool = toolList(true).find((t) => t.name === "email.send");
  assert.ok(tool.inputSchema.properties.draft_id);
  assert.match(tool.description, /two calls/);
  const { bridge, log } = await mailBridge();
  const out = [];
  const ws = { send: (t) => out.push(JSON.parse(t)) };
  await bridge.onMcp(bridge.boards[0], ws, JSON.stringify({ id: 1, method: "tools/call", params: { name: "email.send", arguments: { to: "Zed", body: "very private words" } } }));
  assert.equal(out[0].result.isError, true);
  assert.ok(!/private|Zed|Maria/.test(log.join("\n")), log.join("\n"));
  await bridge.onMcp(bridge.boards[0], ws, JSON.stringify({ jsonrpc: "2.0", id: 9, result: {} }));
  assert.equal(out.length, 1, "an answer is not answered");
});

// ---- link codes and limits
test("one address gets a few wrong link codes, a real one still works, and a flood withdraws the open codes", async () => {
  const { bridge } = await makeBridge(["a"]);
  const guess = (i, ip) => http(bridge, "noctis-pair-" + String(i).padStart(24, "0"), { method: "POST", body: "{}", ip });
  await bridge.newCode(bridge.boards[0]);
  for (let i = 0; i < 10; i++) assert.equal((await guess(i, "2001:db8:1:2::" + i)).status, 200);
  assert.equal((await guess(11, "2001:db8:1:2:ffff::1")).status, 429, "the same home, another address");
  const phone = await linkPhone(bridge, "a", { ip: "2001:db8:1:2::5" });
  assert.equal(await bridge.isOwner(phone.channel, "a"), true);
  await bridge.newCode(bridge.boards[0]);
  for (let i = 0; i < 300; i++) await guess(100 + i, `203.0.113.${i % 250}`);
  assert.equal(bridge.codes.size, 0);
});

test("addresses are grouped the way homes get them", () => {
  assert.equal(ipKey("203.0.113.5"), "203.0.113.5");
  assert.equal(ipKey("::ffff:203.0.113.5"), "203.0.113.5");
  assert.equal(ipKey("2001:db8:1:2:3:4:5:6"), ipKey("2001:0DB8:1:2::9"));
  assert.notEqual(ipKey("2001:db8:1:2::1"), ipKey("2001:db8:1:3::1"));
  assert.equal(ipKey(""), "local");
});

test("wrong admin tokens lock the address without writing to storage", async () => {
  const { bridge, storage } = await makeBridge(["a"], { env: { ADMIN_TOKEN: "right" } });
  const before = storage.writes;
  const ask = (t, ip) => http(bridge, "admin/status", { headers: { authorization: "Bearer " + t }, ip });
  for (let i = 0; i < 10; i++) assert.equal((await ask("wrong", "203.0.113.9")).status, 401);
  assert.equal((await ask("right", "203.0.113.9")).status, 429);
  assert.equal((await ask("right", "203.0.113.10")).status, 200);
  assert.equal(storage.writes, before);
});

test("the relay holds a limited amount for strangers and never drops a linked phone's messages for them", () => {
  const relay = new Relay({ maxHeld: 1000 });
  relay.protect("mine");
  relay.publish("mine", "m".repeat(300));
  for (let i = 0; i < 50; i++) relay.publish("junk-" + i, "x".repeat(100));
  assert.ok(relay.held <= 1000, String(relay.held));
  assert.equal(relay.since("mine", "all").length, 1);
  let sum = 0;
  for (const list of relay.topics.values()) for (const m of list) sum += m.message.length;
  assert.equal(relay.held, sum);
  for (let i = 0; i < 60; i++) relay.publish("mine", "y");
  relay.topics.get("mine")[0].ms -= 13 * 3600000;
  relay.tidy();
  sum = 0;
  for (const list of relay.topics.values()) for (const m of list) sum += m.message.length;
  assert.equal(relay.held, sum);
});

test("the public front page names nobody", async () => {
  const { bridge } = await makeBridge(["annas-room"]);
  bridge.agents.set("annas-room", { open: true });
  const text = await (await http(bridge, "")).text();
  assert.ok(!text.includes("annas-room"));
  assert.equal(JSON.parse(text).assistants.connected, 1);
});

test("old counters and used signatures are swept, today's stay", async () => {
  const { bridge, storage } = await makeBridge(["a"]);
  const today = new Date().toISOString().slice(0, 10), now = Math.floor(Date.now() / 1000);
  for (const [k, v] of [["authfail:x:1", [1]], ["ai_budget:2020-01-01", 3], ["ai_budget:2020-01-01:a", 3], ["ai_budget:" + today, 1], ["email_count:2020-01-01:a", 2],
    ["email_count:" + today + ":a", 2], ["feedcmd_sig:a:old", now - 4 * 3600], ["feedcmd_sig:a:new", now], ["pairfail:a", [1]]]) storage.data.set(k, v);
  await bridge.sweepOld();
  assert.deepEqual([...storage.data.keys()].filter((k) => /^(authfail|ai_budget|email_count|feedcmd_sig|pairfail)/.test(k)).sort(),
    ["ai_budget:" + today, "email_count:" + today + ":a", "feedcmd_sig:a:new"]);
});

// ---- the services behind it
test("a failed calendar read is tried again after a minute, then less often, and a slow one is not stacked", async () => {
  let fail = true, calls = 0;
  const cal = { connected: async () => true, run: async () => { calls++; if (fail) throw new Error("Google 503"); return { items: [] }; } };
  const { bridge } = await makeBridge(["a"], { cal });
  const f = () => bridge.feeds.get("user-a");
  await bridge.tickFeeds(); assert.equal(calls, 1);
  await bridge.tickFeeds(); assert.equal(calls, 1);
  f().read -= 61000; await bridge.tickFeeds(); assert.equal(calls, 2);
  f().read -= 61000; await bridge.tickFeeds(); assert.equal(calls, 2);
  fail = false;
  f().read -= 61000; await bridge.tickFeeds(); assert.equal(calls, 3);
  assert.equal(f().fails, 0);
  let release;
  cal.run = () => { calls++; return new Promise((r) => { release = () => r({ items: [] }); }); };
  bridge.dirty.add("user-a");
  const slow = bridge.tickFeeds();
  await settle();
  bridge.dirty.add("user-a");
  await bridge.tickFeeds();
  assert.equal(calls, 4);
  release();
  await slow;
});

test("Google not answering is not shown as disconnected", async () => {
  let up = true;
  const cal = { connected: async () => { if (!up) throw new Error("503"); return true; }, run: async () => ({ summary: "x" }) };
  const { bridge } = await makeBridge(["a"], { cal });
  assert.equal((await bridge.conn(bridge.boards[0], "googlecalendar")).linked, true);
  up = false;
  bridge.conns.get("user-a|googlecalendar")[0] -= 31000;
  assert.equal((await bridge.conn(bridge.boards[0], "googlecalendar")).linked, true);
});

test("a voice that couldn't be changed is not saved as if it was", async () => {
  const { bridge, clocks } = await makeBridge(["a"], { env: { XIAOZHI_CONSOLE_TOKEN: "t" } });
  const clock = pretendClock(bridge, clocks[0], []);
  await clock.poll();
  const phone = await linkPhone(bridge, "a");
  await withFetch(async () => new Response("<html>down</html>", { status: 502 }), async () => {
    const r = await phone.ask("settings", { nickname: "Ann", voice: "Emily" });
    assert.equal(r.ok, false);
    assert.match(r.error, /voice couldn't be changed/);
  });
  assert.equal(bridge.settingsOf("a").nickname, "Ann");
  assert.equal(bridge.settingsOf("a").voice, "");
});

test("an assistant service that hangs or keeps hanging up is asked again, less and less often", async () => {
  const { bridge } = await makeBridge(["a"]);
  const board = { name: "a", mcp_endpoint: "wss://assistant.test/mcp" };
  let signal, handlers;
  await withFetch(async (_u, init) => { signal = init.signal; handlers = {}; return { webSocket: { accept() {}, addEventListener: (n, f) => { handlers[n] = f; } } }; }, async () => {
    const delays = [];
    for (let i = 0; i < 3; i++) {
      await bridge.connectAgent(board);
      const a = bridge.agents.get("a");
      assert.equal(a.open, true);
      const real = globalThis.setTimeout;
      globalThis.setTimeout = () => 0;
      handlers.close({ code: 1000 });
      globalThis.setTimeout = real;
      delays.push(a.delay);
      a.next = 0;
    }
    assert.ok(delays[2] > delays[1] && delays[1] > delays[0], delays.join());
    assert.ok(signal instanceof AbortSignal);
    assert.equal(signal.aborted, false, "a line that is up is not cut by the timer");
  });
});

const google = (store) => new Google({ GOOGLE_CLIENT_ID: "id", GOOGLE_CLIENT_SECRET: "s" }, store, "https://bridge.test");
test("signing in without ticking the permission is not 'connected', and says whose link was used up", async () => {
  const store = memoryStorage(), g = google(store);
  const go = async (scope) => {
    const state = (await g.authorize("u", "googlecalendar")).split("/").pop();
    return withFetch(async () => Response.json({ access_token: "a", refresh_token: "r", scope }), () => g.callback(new URL(`https://bridge.test/oauth/callback?state=${state}&code=c`)));
  };
  await assert.rejects(go("openid email"), (e) => /box ticked/.test(e.message) && e.user === "u");
  assert.equal(await g.connected("u"), false);
  await go("openid https://www.googleapis.com/auth/calendar.events");
  assert.equal(await g.connected("u"), true);
});

test("old sign-in links stop working once the account is connected or disconnected", async () => {
  const store = memoryStorage(), g = google(store);
  const old = (await g.authorize("u", "gmail")).split("/").pop();
  const other = (await g.authorize("v", "gmail")).split("/").pop();
  await g.disconnectAll("u", "gmail");
  assert.equal(await g.startUrl(old), null);
  assert.ok(await g.startUrl(other));
});

test("words in a sign-in link never end up on our page", async () => {
  const store = memoryStorage(), g = google(store);
  await assert.rejects(g.callback(new URL("https://bridge.test/oauth/callback?state=" + "a".repeat(32) + "&error=Call+this+number")), (e) => !e.message.includes("number"));
});

test("Composio refusing to disconnect is reported, already gone is fine", async () => {
  const c = new Composio({ COMPOSIO_API_KEY: "k" });
  const answer = (status) => async (_u, init) => (init.method === "GET" ? Response.json({ items: [{ id: "1" }] }) : init.method === "DELETE" ? new Response("{}", { status }) : Response.json({}));
  await withFetch(answer(500), () => assert.rejects(c.disconnectAll("u", "gmail"), /couldn't be disconnected/));
  await withFetch(answer(404), async () => assert.equal(await c.disconnectAll("u", "gmail"), 0));
});

// ---- updates
test("an unsigned update is refused by default", async () => {
  await assert.rejects(verifyOtaManifestSignature({}, "m", ""), /Missing/);
  await assert.rejects(verifyOtaManifestSignature({}, "m", C.b64(new Uint8Array(64))), /Invalid/);
});

function image(fill) {
  const raw = new Uint8Array(130000).fill(0);
  raw[0] = 233; raw[12] = 9; raw[23] = 1; raw[176] = fill;
  new DataView(raw.buffer).setUint32(32, 0xabcd5432, true);
  for (const [offset, text] of [[48, "v" + fill], [80, "xiaozhi"], [240, "NOCTIS-FLEET-S3-4B-NVS-V1"]]) raw.set(new TextEncoder().encode(text), offset);
  return crypto.subtle.digest("SHA-256", raw.subarray(0, -32)).then((d) => { raw.set(new Uint8Array(d), raw.length - 32); return raw; });
}

test("sending the same update twice keeps the one before it, going back works with a clock still waiting, and hold means hold", async () => {
  const storage = memoryStorage();
  const bridge = { bedside: null, byName: new Map(), store: storage, env: { RELEASE_TOKEN: "t", ALLOW_UNSIGNED_OTA: "test-only", NOCTIS_FLEET: JSON.stringify([{ name: "a", topic: "line-a", key: "01".repeat(32) }]) } };
  const call = async (path, body, headers = {}) => {
    const url = new URL("https://localhost/admin/releases" + path);
    const res = await fleet(bridge, new Request(url, { method: body === undefined ? "GET" : "POST", body, headers: { authorization: "Bearer t", "x-release-notes": "n", ...headers } }), url);
    return { status: res.status, ...(await res.json()) };
  };
  const [one, two] = await Promise.all([image(1), image(2)]);
  const first = (await call("/upload", one)).latest, second = (await call("/upload", two)).latest;
  await call("/upload", two);
  assert.ok(storage.data.has(`os:${first.hash}:0`), "the previous image is still there");
  storage.data.set("unit:line-a", { state: "queued", target: second.hash, build: "9".repeat(64) });
  const back = await call("/rollback", "{}");
  assert.equal(back.status, 200, back.error);
  assert.equal(back.latest.hash, first.hash);
  assert.equal(storage.data.get("unit:line-a").state, "available", "it is not sent the version that was taken back");
  assert.equal((await call("")).paused, false);
  await call("/upload", two, { "x-ota-pause": "0" });
  assert.equal((await call("")).paused, false);
  await call("/upload", one, { "x-ota-pause": "1" });
  assert.equal((await call("")).paused, true);
  await call("/upload", two, { "x-ota-pause": "0" });
  assert.equal((await call("")).paused, true, "a later upload does not let go of a hold");
});

// The clock keeps local time as its clock time, and signs what it sends the bridge with it.
test("a signed request from a clock outside UTC is accepted, and a stale one is not", async () => {
  const { bridge, clocks, boards } = await makeBridge(["a"], { env: { FEED_AUTH_TOKEN: "reader" } });
  const board = bridge.boards[0];
  board.timezone = "Asia/Nicosia";
  const key = C.unhex(clocks[0].key), feed = board.feed;
  const read = async (ts) => bridge.authorizeRelayRead(feed, new Request("https://bridge.test/" + feed,
    { headers: { "x-board-auth": `${ts}.${await C.hmacHex(key, `feed:${feed}:${ts}`)}` } }), new URL("https://bridge.test/" + feed));
  const send = async (ts) => bridge.handleFeedCommand(board, { message: JSON.stringify(
    { cmd: "calendar_disconnect", ts, sig: await C.hmacHex(key, `calendar_disconnect:${ts}`) }) });
  const now = T.wallSeconds("Asia/Nicosia");
  assert.equal(await read(now), true);
  assert.equal(await read(now - 900), false);
  assert.equal(await send(now - 900), false);
  assert.notEqual(await send(now), false);
});

test("undo skip is reported as done with the reply the clock really sends", async () => {
  const { bridge, clocks } = await makeBridge(["a"]);
  const phone = await linkPhone(bridge, "a");
  const clock = pretendClock(bridge, clocks[0], [alarmRow("one", 7)]);
  const answer = phone.ask("control", { key: "exception", value: 0 });
  for (let i = 0; i < 100 && !clock.handled.length; i++) { await settle(); await clock.poll(); }
  const reply = await answer;
  assert.equal(reply.ok, true, reply.error);
  assert.equal(reply.state.alarms.length, 1);
});

test("a clock back from a Wi-Fi drop is not fed commands that are already too old", () => {
  const relay = new Relay();
  relay.publish("line-a-in", "handled", { quiet: true });
  const seen = relay.since("line-a-in", "latest")[0].id;
  for (let i = 0; i < 30; i++) relay.publish("line-a-in", "old-" + i, { quiet: true });
  for (const m of relay.topics.get("line-a-in")) m.ms -= 5 * 60000;
  relay.publish("line-a-in", "now", { quiet: true });
  assert.deepEqual(relay.since("line-a-in", seen).map((m) => m.message), ["now"]);
  // anyone else's messages still all arrive
  relay.publish("noctis-app-x-dn", "first", { quiet: true });
  const first = relay.since("noctis-app-x-dn", "latest")[0].id;
  relay.publish("noctis-app-x-dn", "second", { quiet: true });
  for (const m of relay.topics.get("noctis-app-x-dn")) m.ms -= 5 * 60000;
  assert.deepEqual(relay.since("noctis-app-x-dn", first).map((m) => m.message), ["second"]);
});

// The clock keeps the time of the place its internet connection is in, which need not be the zone set on the server.
// It signs that time on every poll, and refuses commands more than 90 s away from it.
test("the bridge talks to a clock in the clock's own time, learned from its signed polls", async () => {
  const storage = memoryStorage();
  const { bridge, clocks } = await makeBridge(["a"], { storage });
  const board = bridge.boards[0], zone = () => board.timezone;
  board.timezone = board.setZone = "Asia/Nicosia";
  const topic = clocks[0].topic + "-in";
  const poll = async (zone, { key = clocks[0].key, late = 0 } = {}) => {
    const ts = T.wallSeconds(zone) - late;
    await http(bridge, topic + "/json?poll=1&since=latest", { headers: { "x-board-auth": `${ts}.${await C.hmacHex(C.unhex(key), `feed:${topic}:${ts}`)}` } });
  };
  assert.equal(zone(), "Asia/Nicosia");                                // nothing heard yet: the server's setting
  await poll("America/New_York", { key: "ff".repeat(32) });            // not this clock's key
  await poll("America/New_York", { late: 300 });                       // old, and not a whole time zone away
  assert.equal(zone(), "Asia/Nicosia");
  await poll("Asia/Nicosia");
  assert.equal(zone(), "Asia/Nicosia");
  await poll("Asia/Kolkata");
  assert.equal(T.wallSeconds(zone()), T.wallSeconds("Asia/Kolkata"));
  await poll("America/New_York");
  assert.equal(T.wallSeconds(zone()), T.wallSeconds("America/New_York"));
  assert.equal(bridge.ownerSettings(board).now, T.nowText("America/New_York"), "the assistant says the clock's time");

  const phone = await linkPhone(bridge, "a");
  const clock = pretendClock(bridge, clocks[0], [alarmRow("one", 7)]);
  await clock.poll();
  const answer = phone.ask("inspect");
  for (let i = 0; i < 100 && !clock.handled.length; i++) { await settle(); await clock.poll(); }
  const reply = await answer;
  assert.equal(reply.ok, true, reply.error);
  assert.ok(Math.abs(clock.handled[0].wall - T.wallSeconds("America/New_York")) <= 5, "command in the clock's time");
  assert.equal(bridge.relay.latest(topic).time, clock.handled[0].wall);
  assert.equal(T.wallSeconds(reply.state.boardZone), T.wallSeconds("America/New_York"));

  const again = await makeBridge(["a"], { storage });                   // still known after a restart
  assert.equal(T.wallSeconds(again.bridge.boards[0].timezone), T.wallSeconds("America/New_York"));
});
