import assert from "node:assert/strict";
import { Bridge3 } from "../src/index.js";
import { consoleRoute } from "../src/console.js";
import { consolePage } from "../src/release-page.js";
import { sha256hex } from "../src/crypto.js";

new Function(consolePage.split("<script>")[1].split("</script>")[0]);   // the page's script must at least parse
const zone = "Europe/Chisinau", token = "t".repeat(40);
const board = { name: "test", display_name: "NOCTIS", timezone: zone };
const seen = new Map(), commands = [];
const device = { rows: [{ id: "school", h: 7, m: 0, w: 20, d: 62, on: 1, tone: 1, light: 10 }], rev: 5,
  volume: 40, brightness: 60, display: 0, style: 0, briefing: 0, mode: 0, uptime: 7200, rssi: -58, build: "b".repeat(64), firmware: "1.2.3" };
const bridge = Object.assign(Object.create(Bridge3.prototype), {
  env: { RELEASE_TOKEN: token }, bedside: { board: board.name, owner: await sha256hex("paired-phone") },
  byName: new Map([[board.name, board]]), log() {}, snap: new Map(), refreshing: new Set(), lines: ["2026-12-15T00:00:00 [test] app: alarms", "2026-12-15T00:00:01 email note sent to Mom"],
  st: { links: { "paired-phone": { linked: 1760000000, board: "test" }, "other-phone": { linked: 1760000100, board: "test" } } },
  relay: { topics: new Map([["a", 1]]) }, store: { get: k => seen.get(k), put: (k, v) => seen.set(k, v) },
  agentUp: () => true, phoneSeen: Date.now() - 5000,
  appState: async () => ({ assistant: true, calendar: { linked: true }, gmail: { linked: false }, settings: { personality: "Calm", voice: "Soft", about: "PRIVATE" }, contacts: [{ name: "Mom" }] }),
  exchange: async cmd => {
    commands.push(structuredClone(cmd));
    if (cmd.op === "alarms") {
      if (cmd.rev !== device.rev) throw new Error("Alarms changed on NOCTIS. Refresh first.");
      device.rows = cmd.rows; device.rev++;
    } else if (cmd.op === "control") {
      if (cmd.key === "note") { device.note = cmd.text; device.noteAt = cmd.at; }
      else if (cmd.key !== "hop") device[cmd.key] = cmd.value;
    }
    return structuredClone(device);
  },
});
const call = (path, body, auth = token) => consoleRoute(bridge, new Request("https://noctis.example" + path, {
  method: body === undefined ? "GET" : "POST", body: body === undefined ? undefined : JSON.stringify(body),
  headers: auth ? { authorization: "Bearer " + auth } : {} }), new URL("https://noctis.example" + path));

// sign-in
assert.equal((await call("/admin/console/overview", undefined, "wrong")).status, 401);
assert.equal((await call("/admin/console/overview", undefined, null)).status, 401);
assert.equal((await consoleRoute(bridge, new Request("http://noctis.example/admin/console/overview", { headers: { authorization: "Bearer " + token } }),
  new URL("http://noctis.example/admin/console/overview"))).status, 401, "plain HTTP is refused");
bridge.authFails = new Map();
console.log("PASS control center sign-in");

// overview: bridge, device, phones, services â€” and nothing private
const view = await (await call("/admin/console/overview")).json();
assert.equal(view.device.online, true);
assert.equal(view.device.volume, 40);
assert.equal(view.device.rssi, -58);
assert.equal(view.device.alarms[0].time, "07:00");
assert.deepEqual(view.device.alarms[0].days, [1, 2, 3, 4, 5]);
assert.equal(view.services.calendar, true);
assert.equal(view.services.gmail, false);
assert.equal(view.bridge.assistant, true);
assert.deepEqual(view.phones.map(p => p.owner), [true, false]);
assert.ok(!JSON.stringify(view).includes("PRIVATE") && !JSON.stringify(view).includes("Mom"), "no private data in the overview");
assert.ok(!JSON.stringify(view).includes("paired-phone"), "no phone secrets in the overview");
console.log("PASS overview");

// device controls
let res = await call("/admin/console/device", { key: "volume", value: 80 });
assert.equal(res.status, 200);
assert.equal((await res.json()).device.volume, 80);
assert.equal(commands.at(-1).key, "volume");
assert.equal((await call("/admin/console/device", { key: "volume", value: 101 })).status, 502);
assert.equal((await call("/admin/console/device", { key: "update", value: 1 })).status, 400);
assert.equal((await call("/admin/console/device", { key: "style", value: 3 })).status, 200);
assert.equal((await call("/admin/console/device", { key: "hop" })).status, 200);
console.log("PASS device controls");

// alarms: saved with the device's revision, a stale revision is refused, bad rows are refused
const mine = [{ id: "school", time: "06:45", days: [1, 2, 3, 4, 5], window: 30, on: true, tone: 2, light: 5 },
  { id: "weekend", time: "09:30", days: [6, 7], window: 0, on: true }];
res = await call("/admin/console/alarms", { list: mine, revision: 5 });
assert.equal(res.status, 200);
const saved = (await res.json()).device;
assert.equal(saved.alarms.length, 2);
assert.equal(saved.alarms[0].time, "06:45");
assert.equal(saved.revision, 6);
assert.equal((await call("/admin/console/alarms", { list: mine, revision: 5 })).status, 502, "stale revision");
assert.equal((await call("/admin/console/alarms", { list: [{ ...mine[0], time: "25:00" }], revision: 6 })).status, 502);
assert.equal((await call("/admin/console/alarms", { list: mine })).status, 400);
console.log("PASS alarms");

// bedside message
const at = Math.floor(Date.now() / 1000) + 3600;
res = await call("/admin/console/note", { text: "Bring the chemistry notebook", at });
assert.equal(res.status, 200);
assert.equal((await res.json()).device.note, "Bring the chemistry notebook");
assert.equal((await call("/admin/console/note", { text: "late", at: 5 })).status, 502);
assert.equal((await call("/admin/console/note", { text: "x".repeat(100), at })).status, 502);
res = await call("/admin/console/note", { text: "" });
assert.equal(res.status, 200);
console.log("PASS bedside message");

// the board not answering is reported, never faked
bridge.exchange = async () => { throw new Error("NOCTIS hasnâ€™t confirmed. Check its screen and refresh before trying again."); };
assert.equal((await call("/admin/console/device", { key: "volume", value: 10 })).status, 502);

// too many wrong tokens lock the page
bridge.authFails = new Map();
for (let i = 0; i < 10; i++) await call("/admin/console/overview", undefined, "nope");
assert.equal((await call("/admin/console/overview")).status, 429);
console.log("PASS lockout after repeated wrong tokens");

