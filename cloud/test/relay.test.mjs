import assert from "node:assert/strict";
import { test } from "node:test";
import { Relay } from "../src/relay.js";
import { b64, unb64, seal, unseal } from "../src/crypto.js";

const topic = "bedside-in";
function http(relay, path, init) {
  const url = new URL(path, "https://relay.invalid/");
  return relay.handle(new Request(url, init), url);
}
async function post(relay, message, name = topic) {
  const res = await http(relay, name, { method: "POST", body: message });
  assert.equal(res.status, 200);
  return res.json();
}
async function poll(relay, since, name = topic) {
  const res = await http(relay, name + "/json?poll=1&since=" + since);
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("cache-control"), "no-store");
  const body = await res.text();
  return { bytes: Buffer.byteLength(body), rows: body.split("\n").filter(Boolean).map(JSON.parse) };
}

test("an all-digit cursor is a relay ID, even after the original entry is gone", async () => {
  const relay = new Relay();
  await post(relay, "seen");
  // Six random bytes occasionally produce a hex ID made up entirely of digits.
  const cursor = "123456789012";
  relay.topics.get(topic)[0].id = cursor;
  const next = await post(relay, "next");
  assert.deepEqual((await poll(relay, cursor)).rows, [next]);
  relay.topics.get(topic).shift();
  // The place is gone: a command from the last minute still arrives (the clock would stay deaf otherwise), old ones don't.
  assert.deepEqual((await poll(relay, cursor)).rows, [next]);
  relay.topics.get(topic)[0].ms -= 61000;
  assert.deepEqual((await poll(relay, cursor)).rows, []);
  assert.equal((await poll(relay, String(next.time))).rows.length, 1);
  assert.equal((await poll(relay, String(next.time + 1))).rows.length, 0);
});

test("the board can catch up after a burst without dropping a command or splitting a line", async () => {
  const relay = new Relay();
  const key = crypto.getRandomValues(new Uint8Array(32));
  let cursor = (await post(relay, "already handled")).id;
  const expected = [];
  for (const size of [1800, 1800, 300, 120, 100, 200, 150, 100, 120, 70]) {
    const text = JSON.stringify({ seq: expected.length + 1, data: "a".repeat(size) });
    expected.push(text);
    await post(relay, await seal(key, text, topic));
  }
  const received = [];
  for (let i = 0; i <= expected.length; i++) {
    const { bytes, rows } = await poll(relay, cursor);
    assert.ok(bytes <= 5000, "firmware rejects the entire response above 5000 bytes");
    assert.ok(rows.length <= 4, "firmware processes at most four commands per visit");
    if (!rows.length) break;
    for (const row of rows) {
      received.push(await unseal(key, row.message, topic));
      cursor = row.id;
    }
  }
  assert.deepEqual(received, expected);
  assert.equal((await poll(relay, "all")).rows.length, expected.length + 1);
  assert.equal((await poll(relay, "latest")).rows[0].id, cursor);
});

test("board paging counts UTF-8 bytes and leaves phone polls alone", async () => {
  const relay = new Relay();
  for (const name of [topic, "phone-down"]) {
    const first = await post(relay, "start", name);
    for (let i = 0; i < 6; i++) await post(relay, "é".repeat(1300), name);
    assert.equal((await poll(relay, first.id, name)).rows.length, name === topic ? 1 : 6);
  }
});

test("a full 16-hour night preserves missing, quiet and loud intervals byte for byte", async () => {
  const relay = new Relay();
  const route = "bedside-out";
  const key = crypto.getRandomValues(new Uint8Array(32));
  // One byte per 30 seconds. 0xff is missing, 0x00 is measured quiet, 0xfe is a loud interval.
  const slices = Uint8Array.from({ length: 1920 }, (_, i) => [0xff, 0x00, 0xfe, 0x21][i % 4]);
  const reply = { seq: 7, start: 1700000000, wake: 1700057600, data: b64(slices) };
  const first = await post(relay, "previous", route);
  const encrypted = await seal(key, JSON.stringify(reply), route);
  await post(relay, encrypted, route);
  const { rows } = await poll(relay, first.id, route);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].message, encrypted);
  const result = JSON.parse(await unseal(key, rows[0].message, route));
  assert.deepEqual(result, reply);
  assert.deepEqual(unb64(result.data), slices);
});

test("a cancelled long poll releases only that waiter; the next command still arrives", async () => {
  const relay = new Relay();
  const first = await post(relay, "one");
  const url = topic + "/json?poll=1&wait=1&since=" + first.id;
  const cancel = new AbortController();
  const gone = http(relay, url, { signal: cancel.signal });
  const active = http(relay, url);
  cancel.abort();
  assert.equal(relay.subs.get(topic)?.size, 1);
  const next = await post(relay, "two");
  assert.equal(await (await gone).text(), "");
  assert.deepEqual(JSON.parse(await (await active).text()), next);
  assert.equal(relay.subs.size, 0);
  const preCancelled = await http(relay, topic + "/json?poll=1&wait=1&since=" + next.id, { signal: cancel.signal });
  assert.equal(await preCancelled.text(), "");
  assert.equal(relay.subs.size, 0);
});

test("closing a phone stream releases it without waiting for another message", async () => {
  const relay = new Relay();
  const reader = (await http(relay, "phone-down/json")).body.getReader();
  const event = await reader.read();
  assert.equal(JSON.parse(new TextDecoder().decode(event.value)).event, "open");
  await reader.cancel();
  await new Promise((resolve) => setImmediate(resolve));
  // Keep a broken implementation from leaving its five-minute stream timer alive in this test.
  const subscribed = relay.subs.size;
  if (subscribed) relay.publish("phone-down", "cleanup");
  assert.equal(subscribed, 0);
});
