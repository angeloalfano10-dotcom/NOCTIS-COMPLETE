import test from "node:test";
import assert from "node:assert/strict";
import { Bridge3 } from "../src/index.js";
import { Relay } from "../src/relay.js";
import * as C from "../src/crypto.js";
import { Google, mime, page } from "../src/google.js";
import { cleanSettings } from "../src/tools.js";
import { consolePage } from "../src/release-page.js";
import { canonicalManifest, fleet, verifyOtaManifestSignature } from "../src/fleet.js";

test("unhex rejects odd-length and non-hex strings", () => {
  assert.throws(() => C.unhex("abc"));
  assert.throws(() => C.unhex("zz"));
  assert.deepEqual([...C.unhex("0aFf")], [0x0a, 0xff]);
});

test("randomSixDigitCode returns 6 digits", () => {
  for (let i = 0; i < 20; i++) {
    assert.match(C.randomSixDigitCode(), /^\d{6}$/);
  }
});

test("AES-256-GCM envelope encryption at rest round-trips secrets", async () => {
  const keyHex = C.randomHex(32);
  const env = { STORAGE_ENCRYPTION_KEY: keyHex };
  const raw = new Map();
  const store = {
    get: async (k) => raw.get(k),
    put: async (k, v) => raw.set(k, v),
    delete: async (k) => raw.delete(k),
  };
  const enc = C.createEncryptedStore(store, env);
  await enc.put("google:u1:gmail", { refresh: "secret-rt", access: "secret-at" });
  const onDisk = raw.get("google:u1:gmail");
  assert.equal(onDisk.__enc, "aes-256-gcm-v1");
  assert.equal(JSON.stringify(onDisk).includes("secret-rt"), false);
  const read = await enc.get("google:u1:gmail");
  assert.deepEqual(read, { refresh: "secret-rt", access: "secret-at" });
});

test("mime rejects CRLF, comma, semicolon, and angle-bracket header injection", () => {
  assert.throws(() => mime("a@b.com\r\nBcc: evil@x.com", "hi", "body"));
  assert.throws(() => mime("a@b.com, evil@x.com", "hi", "body"));
  assert.throws(() => mime("a@b.com; evil@x.com", "hi", "body"));
  assert.throws(() => mime("<a@b.com>", "hi", "body"));
  assert.throws(() => mime("a@b.com", "hi\r\nInjected: 1", "body"));
  assert.ok(typeof mime("a@b.com", "Hello", "World") === "string");
});

test("google page() escapes single quotes", () => {
  const res = page("Title 'x'", "Body 'y'", true);
  assert.ok(res instanceof Response);
  return res.text().then((html) => {
    assert.ok(html.includes("&#39;x&#39;"));
    assert.ok(html.includes("&#39;y&#39;"));
  });
});

test("cleanSettings ignores prototype properties", () => {
  const out = cleanSettings({ personality: "toString", voice: "constructor", length: "__proto__" });
  assert.deepEqual(out, {});
});

test("release-page removes Sunrise glow and localStorage token default", () => {
  assert.equal(consolePage.includes("Sunrise glow"), false);
  assert.equal(consolePage.includes("localStorage.setItem"), false);
  assert.ok(consolePage.includes("sessionStorage.setItem"));
  assert.ok(consolePage.includes("r.omit"));
  assert.ok(consolePage.includes("r.date"));
});

test("relay protects authenticated topics, rejects trailing paths, and never dumps old history", async () => {
  const relay = new Relay({ maxTopics: 2, maxPostsPerIp: 2 });
  relay.protect("board-in");
  relay.publish("board-in", "protected", { keep: true });
  relay.publish("junk-1", "1");
  relay.publish("junk-2", "2");
  assert.equal(relay.topics.has("board-in"), true);
  // A place that is gone gets the last minute, never the full history
  relay.topics.get("board-in")[0].ms -= 61000;
  assert.deepEqual(relay.since("board-in", "deadbeef0123"), []);
  // Trailing path segments rejected
  const extra = await relay.handle(new Request("https://x/topic/json/extra"), new URL("https://x/topic/json/extra"));
  assert.equal(extra, null);
  // Per-IP POST rate limit
  const r1 = await relay.handle(new Request("https://x/t1", { method: "POST", body: "a", headers: { "cf-connecting-ip": "1.2.3.4" } }), new URL("https://x/t1"));
  const r2 = await relay.handle(new Request("https://x/t1", { method: "POST", body: "b", headers: { "cf-connecting-ip": "1.2.3.4" } }), new URL("https://x/t1"));
  const r3 = await relay.handle(new Request("https://x/t1", { method: "POST", body: "c", headers: { "cf-connecting-ip": "1.2.3.4" } }), new URL("https://x/t1"));
  assert.equal(r1.status, 200);
  assert.equal(r2.status, 200);
  assert.equal(r3.status, 429);
});

test("secondary linked phone cannot access owner-only operations", async () => {
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    env: {},
    bedside: { board: "b", owner: await C.sha256hex("owner") },
    byName: new Map([["b", { name: "b", timezone: "UTC", user_id: "u1" }]]),
    st: { links: { owner: { board: "b" }, secondary: { board: "b" } }, owners: {} },
    cal: { connected: async () => true, disconnectAll: async () => 1 },
    log() {},
  });
  for (const op of ["connect", "disconnect", "events", "settings", "contacts", "agenda", "forget"]) {
    const r = await bridge.appRequest("secondary", { board: "b" }, { id: "r-" + op, op, args: { toolkit: "googlecalendar" } });
    assert.equal(r.ok, false, `expected secondary phone to be denied ${op}`);
  }
});

test("pairListen publishes rate-limited invalid_nonce and rate_limited errors (CLD-09)", async () => {
  const logs = [];
  const published = [];
  const mem = new Map();
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    codes: new Map([["noctis-pair-abc", { code: "123456", board: { name: "b", timezone: "UTC" }, made: Date.now(), armed: true }]]),
    store: { get: async (k) => mem.get(k), put: async (k, v) => mem.set(k, v), delete: async (k) => mem.delete(k) },
    log: (m) => logs.push(m),
    relay: { publish(topic, message) { published.push({ topic, payload: JSON.parse(message) }); } },
  });
  await bridge.pairListen("noctis-pair-abc", { message: JSON.stringify({ op: "pair", pub: "x", nonce: "short" }) });
  assert.equal(logs.some((l) => l.includes("invalid nonce")), true);
  assert.equal(mem.get("pairfail:b").length, 1);
  assert.equal(published.length, 1);
  assert.deepEqual(published[0].payload, { re: "pair", nonce: "short", ok: false, error: "invalid_nonce" });

  // Rate-limited error reply
  const now = Date.now();
  mem.set("pairfail:b", [now, now, now, now, now]);
  bridge.pairErrSent.clear();
  await bridge.pairListen("noctis-pair-abc", { message: JSON.stringify({ op: "pair", pub: "x", nonce: "valid-nonce-12345678" }) });
  assert.equal(published.length, 2);
  assert.deepEqual(published[1].payload, { re: "pair", nonce: "valid-nonce-12345678", ok: false, error: "rate_limited" });
});

test("sendEmail refuses ambiguous first-name matches", async () => {
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    st: { owners: { b: { contacts: [{ name: "Alex One", email: "a1@example.com" }, { name: "Alex Two", email: "a2@example.com" }] } } },
    log() {},
  });
  const res = await bridge.sendEmail({ name: "b", user_id: "u1", timezone: "UTC" }, { to: "Alex", body: "Hi" });
  assert.ok(res.error && res.error.includes("More than one person"));
});

test("ECDSA P-256 manifest signature verification matches unified NOCTIS-OTA-1 format (FW-02)", async () => {
  const kp = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const rawPubBytes = new Uint8Array(await crypto.subtle.exportKey("raw", kp.publicKey));
  const rawPubHex = C.hex(rawPubBytes);
  const rawPubB64 = C.b64(rawPubBytes);
  const spkiBytes = new Uint8Array(await crypto.subtle.exportKey("spki", kp.publicKey));
  const spkiPem = `-----BEGIN PUBLIC KEY-----\n${C.b64(spkiBytes)}\n-----END PUBLIC KEY-----`;
  const url = "https://noctis-bridge.noctis-bridge.workers.dev/ota/noctis-1.0.0.bin";
  const fields = {
    board: "noctis",
    channel: "stable",
    version: "1.0.0",
    min_version: "0.9.0",
    size: 100000,
    sha256: "a".repeat(64),
    notes: "Unified signing",
    url,
    rollout: 25,
    pause: false,
  };
  const msg = canonicalManifest(fields);
  assert.equal(msg, `NOCTIS-OTA-1\nnoctis\nstable\n1.0.0\n0.9.0\n100000\n${"a".repeat(64)}\nUnified signing\n${url}\n25\n0\n`);
  const sigBytes = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, kp.privateKey, new TextEncoder().encode(msg)));
  assert.equal(sigBytes.byteLength, 64);
  const sig = C.b64(sigBytes);
  for (const pub of [rawPubHex, rawPubB64, spkiPem]) {
    const ok = await verifyOtaManifestSignature({ NOCTIS_OTA_PUBLIC_KEY: pub }, msg, sig);
    assert.equal(ok.verified, true);
    await assert.rejects(() => verifyOtaManifestSignature({ NOCTIS_OTA_PUBLIC_KEY: pub }, msg + "x", sig));
  }
});

test("CLD-01/CLD-02: HMAC feed topic, AES-256-GCM payload, and X-Board-Auth header", async () => {
  const secretHex = C.randomHex(32);
  const mac = "aa:bb:cc:dd:ee:ff";
  const mem = new Map();
  const store = {
    get: async (k) => mem.get(k),
    put: async (k, v) => mem.set(k, v),
    delete: async (k) => mem.delete(k),
    getAlarm: async () => 1,
    setAlarm: async () => {},
  };
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    env: {
      BOARDS_JSON: JSON.stringify([{ name: "b", user_id: "u1", mac, timezone: "UTC" }]),
      SEED_BEDSIDE: JSON.stringify({ board: "b", topic: "demo", key: secretHex }),
      FEED_AUTH_TOKEN: "top-secret-feed-token",
    },
    store,
    relay: new Relay(),
    dirty: new Set(),
    codes: new Map(),
    feeds: new Map(),
    connectLinks: new Map(),
    log() {},
  });
  await bridge.load();
  const b = bridge.boards[0];
  const expectedTopic = "noctis-" + (await C.hmacHex(C.unhex(secretHex), "aabbccddeeff")).slice(0, 24);
  assert.equal(b.feed, expectedTopic);

  const sealed = await bridge.encodeFeedPayload(b, { linked: true, events: [{ title: "Standup" }] });
  assert.notEqual(sealed[0], "{");
  const plain = await C.unseal(C.unhex(secretHex), sealed, b.feed);
  assert.deepEqual(JSON.parse(plain), { linked: true, events: [{ title: "Standup" }] });

  // X-Board-Auth valid
  const ts = Math.floor(Date.now() / 1000);
  const sig = await C.hmacHex(C.unhex(secretHex), `feed:${b.feed}:${ts}`);
  const okBoard = await bridge.authorizeRelayRead(b.feed, new Request("https://x/" + b.feed + "/json", { headers: { "x-board-auth": `${ts}.${sig}` } }), new URL("https://x/" + b.feed + "/json"));
  assert.equal(okBoard, true);

  // X-Board-Auth invalid and no bearer token -> denied
  const badBoard = await bridge.authorizeRelayRead(b.feed, new Request("https://x/" + b.feed + "/json", { headers: { "x-board-auth": `${ts}.${"0".repeat(64)}` } }), new URL("https://x/" + b.feed + "/json"));
  assert.equal(badBoard, false);

  // Bearer token fallback still accepted
  const okBearer = await bridge.authorizeRelayRead(b.feed, new Request("https://x/" + b.feed + "/json", { headers: { authorization: "Bearer top-secret-feed-token" } }), new URL("https://x/" + b.feed + "/json"));
  assert.equal(okBearer, true);
});

test("CLD-04: signed calendar_disconnect verifies HMAC, rejects replay/stale, and republishes unlinked", async () => {
  const secretHex = C.randomHex(32);
  const mem = new Map();
  let disconnects = 0;
  const published = [];
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    env: {},
    bedside: { board: "b", topic: "demo", key: secretHex },
    boards: [{ name: "b", user_id: "u1", feed: "noctis-feed1", timezone: "UTC" }],
    store: { get: async (k) => mem.get(k), put: async (k, v) => mem.set(k, v), delete: async (k) => mem.delete(k) },
    cal: { connected: async () => false, disconnectAll: async () => { disconnects++; return 1; } },
    accounts: new Map(),
    conns: new Map(),
    connectLinks: new Map(),
    dirty: new Set(),
    feeds: new Map(),
    relay: { publish: (topic, message) => published.push({ topic, message }) },
    log() {},
  });
  const ts = Math.floor(Date.now() / 1000);
  const sig = await C.hmacHex(C.unhex(secretHex), `calendar_disconnect:${ts}`);
  const ok = await bridge.handleFeedCommand(bridge.boards[0], { message: JSON.stringify({ cmd: "calendar_disconnect", ts, sig }) });
  assert.equal(ok, true);
  assert.equal(disconnects, 1);
  assert.equal(published.length, 1);
  const unlinked = JSON.parse(await C.unseal(C.unhex(secretHex), published[0].message, "noctis-feed1"));
  assert.equal(unlinked.linked, false);

  // Replay rejected
  const replay = await bridge.handleFeedCommand(bridge.boards[0], { message: JSON.stringify({ cmd: "calendar_disconnect", ts, sig }) });
  assert.equal(replay, false);
  assert.equal(disconnects, 1);

  // Stale timestamp rejected
  const oldTs = ts - 600;
  const oldSig = await C.hmacHex(C.unhex(secretHex), `calendar_disconnect:${oldTs}`);
  const stale = await bridge.handleFeedCommand(bridge.boards[0], { message: JSON.stringify({ cmd: "calendar_disconnect", ts: oldTs, sig: oldSig }) });
  assert.equal(stale, false);
});

test("CLD-05: google.js disconnectAll prevents concurrent refresh from resurrecting revoked token", async () => {
  const realFetch = globalThis.fetch;
  const data = new Map([["google:u1:googlecalendar", { refresh: "rt-1", access: "old", exp: 0 }]]);
  const store = {
    get: async (k) => data.get(k),
    put: async (k, v) => data.set(k, v),
    delete: async (k) => data.delete(k),
  };
  let releaseToken;
  globalThis.fetch = (url) => {
    if (String(url).includes("/revoke")) return Promise.resolve(new Response("", { status: 200 }));
    return new Promise((resolve) => {
      releaseToken = () => resolve(new Response(JSON.stringify({ access_token: "new-at", expires_in: 3600 }), { status: 200 }));
    });
  };
  try {
    const g = new Google({ GOOGLE_CLIENT_ID: "id", GOOGLE_CLIENT_SECRET: "sec" }, store, "https://example.com");
    const accessPromise = g.access("u1", "googlecalendar", true);
    await new Promise((r) => setTimeout(r, 10));
    await g.disconnectAll("u1", "googlecalendar");
    releaseToken();
    await assert.rejects(accessPromise, /disconnected/);
    assert.equal(data.has("google:u1:googlecalendar"), false);
  } finally {
    globalThis.fetch = realFetch;
  }
});

test("CLD-06: unlinked paired phone (bedside=null) can manage non-bedside ops", async () => {
  const bridge = Object.assign(Object.create(Bridge3.prototype), {
    env: {},
    bedside: null,
    byName: new Map([["b", { name: "b", timezone: "UTC", user_id: "u1" }]]),
    st: { links: { p1: { board: "b" } }, owners: {} },
    cal: { connected: async () => false, authorize: async () => "https://example.com/connect/abc" },
    conns: new Map(),
    accounts: new Map(),
    snap: new Map(),
    refreshing: new Set(),
    dirty: new Set(),
    agents: new Map(),
    store: { put: async () => {} },
    log() {},
  });
  for (const op of ["settings", "contacts", "connect", "events", "agenda"]) {
    const r = await bridge.appRequest("p1", { board: "b" }, { id: "u-" + op, op, args: { toolkit: "googlecalendar", list: [], on: false } });
    assert.equal(r.ok, true, `expected unlinked phone to perform ${op}, got: ${r.error}`);
  }
});

test("CLD-10: POST /admin/releases/rollback promotes fleet:prev back to active release", async () => {
  const token = C.randomHex(16);
  const prevRelease = { version: "1.0.0", build: "1".repeat(64), hash: "a".repeat(64), size: 64000, notes: "prev" };
  const curRelease = { version: "1.1.0", build: "2".repeat(64), hash: "b".repeat(64), size: 64000, notes: "cur" };
  const db = new Map([
    ["fleet:prev", prevRelease],
    ["fleet:release", curRelease],
    ["os:" + prevRelease.hash + ":0", new Uint8Array(10)],
  ]);
  const bridge = {
    bedside: null,
    env: { RELEASE_TOKEN: token, NOCTIS_FLEET: "[]" },
    store: {
      get: async (k) => db.get(k),
      put: async (k, v) => db.set(k, v),
      delete: async (k) => db.delete(k),
    },
  };
  const url = new URL("https://localhost/admin/releases/rollback");
  const res = await fleet(bridge, new Request(url, { method: "POST", headers: { authorization: "Bearer " + token } }), url);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.rolledBack, true);
  assert.equal(body.latest.version, "1.0.0");
  assert.equal(db.get("fleet:release").version, "1.0.0");
  assert.equal(db.get("fleet:prev").version, "1.1.0");
});

test("CLD-12: release-page reset command avoids && for PowerShell 5.1 compatibility", () => {
  assert.equal(consolePage.includes("cd cloud &amp;&amp; npm run reset-token"), false);
  assert.ok(consolePage.includes("npm --prefix cloud run reset-token"));
});
