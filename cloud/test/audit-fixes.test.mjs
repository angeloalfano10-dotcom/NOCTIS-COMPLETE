import test from "node:test";
import assert from "node:assert/strict";
import { Composio } from "../src/composio.js";
import { Google } from "../src/google.js";
import { Relay } from "../src/relay.js";
import * as T from "../src/time.js";
import worker, { cleanSnippet, fitToolResult } from "../src/index.js";

test("relay LRU eviction protects recently used and kept topics, and tidies first", () => {
  const relay = new Relay({ maxTopics: 3 });
  relay.publish("oldest", "1");
  relay.lastUsed.set("oldest", 100);
  relay.publish("kept", "feed", { keep: true });
  relay.lastUsed.set("kept", 50); // older than oldest, but kept: true protects it
  relay.publish("active", "2");
  relay.lastUsed.set("active", 200);
  // Touch active so it stays newest; adding "brand-new" must evict "oldest", not "kept" or "active".
  relay.publish("brand-new", "3");
  assert.equal(relay.topics.has("oldest"), false, "expected oldest idle non-kept topic to be evicted");
  assert.equal(relay.topics.has("kept"), true, "kept topic must be protected");
  assert.equal(relay.topics.has("active"), true, "recently used topic must be protected");
  assert.equal(relay.topics.has("brand-new"), true);
});

test("fitToolResult preserves valid JSON when event list exceeds MAX_RESULT", () => {
  const big = {
    now: "Monday 15 Jan 2026, 09:00",
    events: Array.from({ length: 20 }, (_, i) => ({
      id: `evt-${i}`,
      title: `Meeting ${i} ${"x".repeat(120)}`,
      start: "Mon 15 Jan 10:00",
    })),
  };
  const out = fitToolResult(big, 600);
  assert.ok(out.length <= 600, `expected <= 600 chars, got ${out.length}`);
  const parsed = JSON.parse(out); // must never throw SyntaxError
  assert.equal(parsed.truncated, true);
  assert.ok(parsed.events.length > 0 && parsed.events.length < 20);
});

test("cleanSnippet strips HTML tags, entities, and extra whitespace", () => {
  assert.equal(cleanSnippet("<p>Join&nbsp;Zoom<br/>call &amp; review</p>", 80), "Join Zoom call & review");
});

test("google.pruneStates paginates past 100 fresh keys to reclaim expired entries", async () => {
  const data = new Map();
  for (let i = 0; i < 100; i++) {
    data.set(`gstate:0${String(i).padStart(3, "0")}`, { user: "u1", made: Date.now() - 60000 });
  }
  data.set("gstate:9999", { user: "u1", made: Date.now() - 31 * 60000 });
  const store = {
    async list({ prefix, limit = 100, startAfter }) {
      const sorted = [...data.entries()]
        .filter(([k]) => k.startsWith(prefix) && (!startAfter || k > startAfter))
        .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
      return sorted.slice(0, limit);
    },
    async delete(keys) {
      for (const k of Array.isArray(keys) ? keys : [keys]) data.delete(k);
    },
  };
  const g = new Google({ GOOGLE_CLIENT_ID: "id", GOOGLE_CLIENT_SECRET: "sec" }, store, "https://example.com");
  const removedFirst = await g.pruneStates();
  assert.equal(removedFirst, 0, "first page has 100 fresh entries");
  const removedSecond = await g.pruneStates();
  assert.equal(removedSecond, 1, "second page must reclaim expired entry beyond first 100");
  assert.equal(data.has("gstate:9999"), false);
});

test("googlecalendar events list requests compact fields projection", async () => {
  const realFetch = globalThis.fetch;
  let seenUrl = "";
  globalThis.fetch = async (url) => {
    seenUrl = String(url);
    return new Response(JSON.stringify({ summary: "Primary", items: [] }), { status: 200 });
  };
  try {
    const store = {
      async get() { return { refresh: "r", access: "a", exp: Date.now() + 600000 }; },
      async put() {},
    };
    const g = new Google({ GOOGLE_CLIENT_ID: "id", GOOGLE_CLIENT_SECRET: "sec" }, store, "https://example.com");
    await g.run("u1", "GOOGLECALENDAR_EVENTS_LIST", { maxResults: 5 });
    const fields = new URL(seenUrl).searchParams.get("fields") || "";
    assert.ok(fields.includes("items(") && fields.includes("summary"), `expected fields mask, got: ${fields}`);
  } finally {
    globalThis.fetch = realFetch;
  }
});

test("relay.stats reports live topics, MAX_TOPICS limit, and subscribers", () => {
  const relay = new Relay();
  const s0 = relay.stats();
  assert.equal(s0.topics, 0);
  assert.equal(s0.limit, 500);
  assert.equal(s0.subscribers, 0);
  relay.publish("topic-a", "hello");
  const off = relay.subscribe("topic-a", () => {});
  const s1 = relay.stats();
  assert.equal(s1.topics, 1);
  assert.equal(s1.subscribers, 1);
  off();
  assert.equal(relay.stats().subscribers, 0);
});

test("time.js handles Asia/Nicosia winter (UTC+2) and summer (UTC+3) accurately", () => {
  const winter = Date.UTC(2026, 0, 15, 10, 0, 0);
  const summer = Date.UTC(2026, 6, 15, 10, 0, 0);
  assert.equal(T.localMinute("Asia/Nicosia", winter), "2026-01-15 12:00");
  assert.equal(T.localMinute("Asia/Nicosia", summer), "2026-07-15 13:00");
  assert.notEqual(T.localMinute("Asia/Nicosia", winter), T.localMinute("America/New_York", winter));
});

test("GET /health returns lightweight JSON without hitting the Durable Object", async () => {
  let doCalled = false;
  const env = {
    BRIDGE: {
      idFromName() { doCalled = true; return "id"; },
      get() { doCalled = true; return { fetch() { throw new Error("should not call DO"); } }; },
    },
  };
  const res = await worker.fetch(new Request("https://noctis-bridge.workers.dev/health"), env);
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.ok, true);
  assert.equal(body.service, "noctis-bridge");
  assert.equal(typeof body.ts, "number");
  assert.equal(doCalled, false);
});

test("relay long-poll clamps negative wait to 0 and returns immediately", async () => {
  const relay = new Relay();
  const req = new Request("https://noctis-bridge.workers.dev/test-topic/json?since=0123456789ab&poll=1&wait=-5");
  const start = Date.now();
  const res = await relay.handle(req, new URL(req.url));
  assert.equal(res.status, 200);
  assert.ok(Date.now() - start < 500, "expected immediate return when wait is clamped to 0");
});

test("composio.api passes an AbortSignal timeout to fetch", async () => {
  const realFetch = globalThis.fetch;
  let seenSignal = null;
  globalThis.fetch = async (_url, init) => {
    seenSignal = init?.signal || null;
    return new Response(JSON.stringify({ ok: true }), { status: 200 });
  };
  try {
    const c = new Composio({ COMPOSIO_API_KEY: "test-key" });
    await c.api("GET", "/api/v3.1/test");
    assert.ok(seenSignal instanceof AbortSignal, "expected AbortSignal on fetch");
  } finally {
    globalThis.fetch = realFetch;
  }
});

test("google.pruneStates removes expired gstate entries and keeps fresh ones", async () => {
  const data = new Map([
    ["gstate:old", { user: "u1", toolkit: "googlecalendar", made: Date.now() - 31 * 60000 }],
    ["gstate:fresh", { user: "u1", toolkit: "googlecalendar", made: Date.now() - 5 * 60000 }],
    ["gstate:corrupt", null],
  ]);
  const store = {
    async list({ prefix }) {
      return [...data.entries()].filter(([k]) => k.startsWith(prefix));
    },
    async delete(keys) {
      for (const k of Array.isArray(keys) ? keys : [keys]) data.delete(k);
    },
  };
  const g = new Google({ GOOGLE_CLIENT_ID: "id", GOOGLE_CLIENT_SECRET: "sec" }, store, "https://example.com");
  const removed = await g.pruneStates();
  assert.equal(removed, 2);
  assert.equal(data.has("gstate:old"), false);
  assert.equal(data.has("gstate:corrupt"), false);
  assert.equal(data.has("gstate:fresh"), true);
});
