// A whole bridge in memory: the real Bridge3, a storage that behaves like the Durable Object's, and pretend clocks and
// phones that speak the real sealed messages. Nothing here touches the network.
import { Bridge3 } from "../src/index.js";
import * as C from "../src/crypto.js";
import * as T from "../src/time.js";

export function memoryStorage(data = new Map()) {
  return {
    data, writes: 0,
    async get(k) { return structuredClone(data.get(k)); },
    async put(k, v) { this.writes++; for (const [n, r] of Object.entries(typeof k === "string" ? { [k]: v } : k)) data.set(n, structuredClone(r)); },
    async delete(k) { for (const n of [k].flat()) data.delete(n); },
    async list({ prefix = "", limit = 1000, startAfter = "" } = {}) {
      return new Map([...data].filter(([k]) => k.startsWith(prefix) && k > startAfter).sort(([a], [b]) => (a < b ? -1 : 1)).slice(0, limit));
    },
    async getAlarm() { return 1; },
    async setAlarm() {},
  };
}

// names -> a bridge with one clock line each: the first as SEED_BEDSIDE, the others through NOCTIS_FLEET
export async function makeBridge(names, { storage = memoryStorage(), env = {}, cal = null } = {}) {
  const clocks = names.map((name, i) => ({ name, topic: "line-" + name, key: String(i + 1).padStart(2, "0").repeat(32), timezone: "UTC" }));
  const boards = names.map((name, i) => ({ name, user_id: "user-" + name, agent_id: i, timezone: "UTC", mac: "02:00:00:00:00:" + String(i).padStart(2, "0") }));
  const ctx = { storage, blockConcurrencyWhile: (f) => f(), abort() {} };
  const bridge = new Bridge3(ctx, { NO_AGENT: "1", BOARDS_JSON: JSON.stringify(boards), NOCTIS_FLEET: JSON.stringify(clocks.slice(1)),
    SEED_BEDSIDE: JSON.stringify({ board: names[0], topic: clocks[0].topic, key: clocks[0].key }), ...env });
  await bridge.ready;
  const log = [];
  bridge.log = (t) => log.push(t);
  if (cal) bridge.cal = cal;
  return { bridge, clocks, boards, storage, log, env: bridge.env };
}

export function http(bridge, path, { method = "GET", body, ip = "192.0.2.1", headers = {} } = {}) {
  return bridge.fetch(new Request("https://bridge.test/" + path, { method, body, headers: { "cf-connecting-ip": ip, ...headers } }));
}

// A clock that reads its line the way the firmware does: since=latest once, then since=<the last message it handled>.
export function pretendClock(bridge, clock, rows) {
  const self = { rows, rev: 1, seen: "", handled: [], silent: false, async poll() {
    const res = await http(bridge, `${clock.topic}-in/json?poll=1&since=${self.seen || "latest"}`);
    for (const line of (await res.text()).trim().split("\n").filter(Boolean)) {
      const msg = JSON.parse(line);
      if (msg.id === self.seen) continue;
      self.seen = msg.id;
      const cmd = JSON.parse(await C.unseal(C.unhex(clock.key), msg.message, clock.topic + "-in"));
      self.handled.push(cmd);
      if (self.silent) continue;
      if (cmd.op === "alarms") { self.rows = cmd.rows; self.rev++; }
      const reply = { seq: cmd.seq, rows: self.rows, rev: self.rev };     // what night_sync.inc snapshot() sends
      await http(bridge, clock.topic + "-out", { method: "POST", body: await C.seal(C.unhex(clock.key), JSON.stringify(reply), clock.topic + "-out") });
    }
  } };
  return self;
}

const settle = () => new Promise((r) => setTimeout(r, 10));

// Links a phone with a six-digit code, exactly like the apps do.
export async function linkPhone(bridge, boardName, { ip = "192.0.2.9" } = {}) {
  const code = await bridge.newCode(bridge.byName.get(boardName));
  const topic = "noctis-pair-" + (await C.sha256hex("noctis-pair-v1:" + code)).slice(0, 24);
  const mine = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]);
  const nonce = C.randomHex(12);
  const pub = C.b64(await crypto.subtle.exportKey("spki", mine.publicKey));
  await http(bridge, topic, { method: "POST", ip, body: JSON.stringify({ op: "pair", nonce, pub }) });
  for (let i = 0; i < 50 && bridge.codes.has(topic); i++) await settle();
  await settle();
  const reply = JSON.parse(bridge.relay.latest(topic).message);
  const peer = await crypto.subtle.importKey("spki", C.unb64(reply.pub), { name: "ECDH", namedCurve: "P-256" }, false, []);
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: peer }, mine.privateKey, 256));
  const enc = new TextEncoder();
  const key = await C.hkdf(shared, enc.encode("noctis-app-v1:" + nonce), enc.encode("noctis channel key"));
  const { channel } = JSON.parse(await C.unseal(key, reply.box, "pair:" + nonce));
  const link = bridge.st.links[channel];
  return { channel, ask: (op, args = {}) => bridge.appRequest(channel, link, { id: C.randomHex(6), op, args }) };
}

export const alarmRow = (id, h) => ({ id, h, m: 0, d: 62, w: 20, on: 1 });
export const alarmItem = (id, time) => ({ id, time, days: [1, 2, 3, 4, 5], window: 20, on: true });
export { C, T, settle };
