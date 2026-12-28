import test from "node:test";
import assert from "node:assert/strict";
import { Bridge3, computeAlarmSuggestion } from "../src/index.js";
import { controlCommand } from "../src/control.js";
import { fleet } from "../src/fleet.js";
import { Google } from "../src/google.js";
import * as C from "../src/crypto.js";
import * as toolsMod from "../src/tools.js";
import { SETTINGS_DEFAULT, cleanSettings, toolList } from "../src/tools.js";
import * as T from "../src/time.js";

function memStorage() {
  const m = new Map();
  let alarm = null;
  return {
    async get(k) { return m.get(k); },
    async put(k, v) { m.set(k, v); },
    async delete(k) {
      if (Array.isArray(k)) for (const x of k) m.delete(x);
      else m.delete(k);
    },
    async list({ prefix = "", limit = 100 } = {}) {
      const out = new Map();
      for (const [k, v] of m) {
        if (k.startsWith(prefix)) {
          out.set(k, v);
          if (out.size >= limit) break;
        }
      }
      return out;
    },
    async getAlarm() { return alarm; },
    async setAlarm(t) { alarm = t; },
  };
}

function makeBridge() {
  const storage = memStorage();
  const ctx = {
    storage,
    blockConcurrencyWhile: (fn) => fn(),
    waitUntil: () => {},
  };
  const env = {
    NO_AGENT: "1",
    BOARDS_JSON: JSON.stringify([{ name: "clock1", display_name: "NOCTIS", user_id: "u1", timezone: "Asia/Nicosia" }]),
    SEED_BEDSIDE: JSON.stringify({ board: "clock1", topic: "bedtopic1", key: "11".repeat(32), owner: null }),
  };
  return new Bridge3(ctx, env);
}

test("webhookUrl, isSafeWebhookUrl, and fireWebhook are removed", () => {
  assert.equal("isSafeWebhookUrl" in toolsMod, false);
  assert.equal("webhookUrl" in SETTINGS_DEFAULT, false);
  assert.equal("webhookUrl" in cleanSettings({ webhookUrl: "https://hooks.example.com/a", nickname: "Alex" }), false);
  assert.equal(cleanSettings({ webhookUrl: "https://hooks.example.com/a", nickname: "Alex" }).nickname, "Alex");
  assert.equal("fireWebhook" in Bridge3.prototype, false);
});

test("computeAlarmSuggestion detects early morning events and ignores already-early alarms", () => {
  const events = [
    { title: "All day holiday", start: "2026-12-29 00:00", allday: true },
    { title: "Physics Exam", start: "2026-12-29 08:00", allday: false },
    { title: "Lunch", start: "2026-12-29 12:30", allday: false },
  ];
  const alarms = [
    { id: "a1", time: "07:30", on: true, days: [1, 2, 3, 4, 5], window: 0 },
  ];
  // Tuesday (weekday=2): alarm is 07:30, event is 08:00, need 60m lead -> suggest 07:00
  const s = computeAlarmSuggestion({ events, alarms, tomorrowDate: "2026-12-29", tomorrowWeekday: 2, leadMinutes: 60 });
  assert.ok(s);
  assert.equal(s.eventTitle, "Physics Exam");
  assert.equal(s.eventStart, "08:00");
  assert.equal(s.currentAlarm, "07:30");
  assert.equal(s.suggestedTime, "07:00");

  // If alarm is already 06:45, no suggestion needed
  const early = [{ id: "a1", time: "06:45", on: true, days: [2], window: 0 }];
  assert.equal(computeAlarmSuggestion({ events, alarms: early, tomorrowDate: "2026-12-29", tomorrowWeekday: 2, leadMinutes: 60 }), null);

  // If the 06:45 alarm is omitted for tomorrow, suggestion returns with currentAlarm: null
  const omitted = [{ id: "a1", time: "06:45", on: true, days: [2], window: 0, omit: "20261229" }];
  const s2 = computeAlarmSuggestion({ events, alarms: omitted, tomorrowDate: "2026-12-29", tomorrowWeekday: 2, leadMinutes: 60 });
  assert.ok(s2);
  assert.equal(s2.currentAlarm, null);
  assert.equal(s2.suggestedTime, "07:00");
});

test("noctis.save_note, list_notes, dismiss_note, and clear_notes close the voice note loop", async () => {
  const names = toolList(false).map((t) => t.name);
  assert.ok(names.includes("noctis.save_note"));
  assert.ok(names.includes("noctis.list_notes"));
  assert.ok(names.includes("noctis.dismiss_note"));
  assert.ok(names.includes("noctis.clear_notes"));

  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];

  const saved1 = await b.callTool(board, "noctis.save_note", { text: "Bring charger tomorrow" });
  assert.equal(saved1.saved, true);
  assert.equal(saved1.message, "Saved for morning.");

  const saved2 = await b.callTool(board, "noctis.save_note", { text: "Email physics teacher" });
  assert.equal(saved2.saved, true);

  const saved3 = await b.callTool(board, "noctis.save_note", { text: "Pack gym shoes" });
  assert.equal(saved3.saved, true);

  const listed = await b.callTool(board, "noctis.list_notes", {});
  assert.equal(listed.count, 3);

  // Dismiss by id
  const d1 = await b.callTool(board, "noctis.dismiss_note", { id: saved1.id });
  assert.equal(d1.dismissed, true);
  assert.equal(d1.note.id, saved1.id);
  assert.equal(d1.remaining, 2);

  // Dismiss by query substring match
  const d2 = await b.callTool(board, "noctis.dismiss_note", { query: "physics" });
  assert.equal(d2.dismissed, true);
  assert.equal(d2.note.text, "Email physics teacher");
  assert.equal(d2.remaining, 1);

  // Non-matching query returns error
  const miss = await b.callTool(board, "noctis.dismiss_note", { query: "nonexistent" });
  assert.equal(miss.dismissed, false);
  assert.ok(miss.error);

  const st = await b.appState(board);
  assert.equal(st.bedsideNotes.length, 1);
  assert.equal(st.bedsideNotes[0].text, "Pack gym shoes");

  // Clear all remaining notes
  const cleared = await b.callTool(board, "noctis.clear_notes", {});
  assert.equal(cleared.cleared, true);
  assert.equal(cleared.removed, 1);
  assert.equal(cleared.remaining, 0);

  const afterClear = await b.callTool(board, "noctis.list_notes", {});
  assert.equal(afterClear.count, 0);
});

test("noctis.morning_briefing bundles owner settings, now, merged Google + Apple today events, and bedsideNotes", async () => {
  const names = toolList(false).map((t) => t.name);
  assert.ok(names.includes("noctis.morning_briefing"));

  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];
  const tz = board.timezone;
  const todayStr = T.dateStr(T.todayParts(tz));

  await b.updateOwner(board.name, (o) => {
    o.settings = { nickname: "Angelo", personality: "Calm", length: "short" };
    o.agenda = {
      at: Date.now(),
      on: true,
      events: [
        { title: "Apple All-Day", start: `${todayStr} 00:00`, allday: true },
        { title: "Late Apple Study", start: `${todayStr} 23:59`, allday: false },
      ],
    };
  });
  await b.callTool(board, "noctis.save_note", { text: "Take vitamins" });

  // Stub Google Calendar with one upcoming event today
  b.cal = {
    async connected() { return true; },
    async run() {
      return {
        summary: "owner@example.com",
        items: [
          {
            id: "g1",
            summary: "Google Dentist",
            start: { date: todayStr },
            end: { date: todayStr },
          },
        ],
      };
    },
  };

  const brief = await b.callTool(board, "noctis.morning_briefing", {});
  assert.equal(brief.settings.nickname, "Angelo");
  assert.equal(brief.settings.personality, "Calm");
  assert.ok(brief.settings.how_to_speak.includes("Calm"));
  assert.ok(brief.settings.answer_length.includes("two or three"));
  assert.ok(typeof brief.now === "string" && brief.now.length > 10);
  assert.equal(brief.calendar_connected, true);
  const titles = brief.events.map((e) => e.title);
  assert.ok(titles.includes("Google Dentist"));
  assert.ok(titles.includes("Apple All-Day"));
  assert.ok(titles.includes("Late Apple Study"));
  assert.equal(brief.bedsideNotes.length, 1);
  assert.equal(brief.bedsideNotes[0].text, "Take vitamins");
});

test("noctis.night_checkin bundles owner settings, now, tomorrow first event, next alarm, alarmSuggestion, and notes count", async () => {
  const names = toolList(false).map((t) => t.name);
  assert.ok(names.includes("noctis.night_checkin"));

  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];
  const tz = board.timezone;
  const tomorrow = T.addDays(T.todayParts(tz), 1);
  const tomorrowDate = T.dateStr(tomorrow);
  const wd = new Date(Date.UTC(tomorrow.y, tomorrow.m - 1, tomorrow.d)).getUTCDay();
  const tomorrowWeekday = wd === 0 ? 7 : wd;

  await b.updateOwner(board.name, (o) => {
    o.settings = { nickname: "Angelo", personality: "Warm", length: "brief" };
    o.agenda = {
      at: Date.now(),
      on: true,
      events: [
        { title: "Early Flight", start: `${tomorrowDate} 08:00`, allday: false },
        { title: "Afternoon Call", start: `${tomorrowDate} 14:00`, allday: false },
      ],
    };
  });
  await b.callTool(board, "noctis.save_note", { text: "Charge headphones" });
  await b.callTool(board, "noctis.save_note", { text: "Pack passport" });

  // Populate board snap with an armed 07:30 alarm for tomorrow -> triggers 07:00 suggestion for 08:00 event
  b.snap.set(board.name, [
    Date.now(),
    {
      alarms: [
        { id: "a1", time: "07:30", on: true, days: [tomorrowWeekday], window: 10 },
      ],
    },
  ]);

  const check = await b.callTool(board, "noctis.night_checkin", {});
  assert.equal(check.settings.nickname, "Angelo");
  assert.equal(check.settings.personality, "Warm");
  assert.ok(typeof check.now === "string" && check.now.length > 10);
  assert.equal(check.calendar_connected, true);
  assert.equal(check.tomorrow_date, tomorrowDate);
  assert.ok(check.tomorrow_first_event);
  assert.equal(check.tomorrow_first_event.title, "Early Flight");
  assert.equal(check.alarms_known, true);
  assert.deepEqual(check.next_alarm, { id: "a1", time: "07:30", window: 10 });
  assert.ok(check.alarmSuggestion);
  assert.equal(check.alarmSuggestion.eventTitle, "Early Flight");
  assert.equal(check.alarmSuggestion.suggestedTime, "07:00");
  assert.equal(check.bedsideNotesCount, 2);
});

test("start sleep preserves active night in snap so offline boardSnapshot does not drop tracking", async () => {
  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];
  const ch = "a".repeat(32);
  b.st.links[ch] = { id: "l1", board: board.name, key: "AA".repeat(16), linked: "2026-12-28T22:00:00" };
  b.bedside.owner = await (await import("../src/crypto.js")).sha256hex(ch);

  // Stub bedRequest for start
  b.bedRequest = async (_allow, _ch, _rid, op) => {
    if (op === "start") return { start: 1798490000 };
    throw new Error("offline");
  };

  const startRes = await b.appRequest(ch, b.st.links[ch], { id: "r1", op: "start", args: {} });
  assert.equal(startRes.ok, true);
  assert.equal(startRes.start, 1798490000);

  // Simulate board going offline after 3 minutes
  const entry = b.snap.get(board.name);
  assert.ok(entry);
  entry[0] = Date.now() - 180000;

  const snap = await b.boardSnapshot(ch, board);
  assert.equal(snap.boardOffline, true);
  assert.equal(snap.tracking, true);
  assert.equal(snap.night, 1798490000);
});

test("control.js accepts display=3 (Red dim) and rejects out-of-range display values", () => {
  const zone = "Asia/Nicosia";
  for (const value of [0, 1, 2, 3]) {
    assert.deepEqual(controlCommand({ key: "display", value }, zone), { key: "display", value });
  }
  assert.throws(() => controlCommand({ key: "display", value: 4 }, zone));
  assert.throws(() => controlCommand({ key: "display", value: -1 }, zone));
});

test("stale Apple Calendar (>=48h) surfaces appleCalendarStale and appleCalendarSyncedAt in appState and morning_briefing", async () => {
  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];
  const staleAt = Date.now() - (2 * 86400000 + 60000);

  await b.updateOwner(board.name, (o) => {
    o.agenda = {
      at: staleAt,
      on: true,
      events: [{ title: "Old Event", start: "2026-12-26 09:00", allday: false }],
    };
  });

  const st = await b.appState(board);
  assert.equal(st.appleCalendarStale, true);
  assert.equal(st.appleCalendarSyncedAt, staleAt);

  const brief = await b.callTool(board, "noctis.morning_briefing", {});
  assert.equal(brief.appleCalendarStale, true);
  assert.equal(brief.appleCalendarSyncedAt, staleAt);
  assert.deepEqual(brief.events, []);

  // Fresh agenda clears the stale flag
  await b.updateOwner(board.name, (o) => {
    o.agenda = { at: Date.now(), on: true, events: [] };
  });
  const freshSt = await b.appState(board);
  assert.equal(freshSt.appleCalendarStale, undefined);
  assert.equal(freshSt.appleCalendarSyncedAt, undefined);
  const freshBrief = await b.callTool(board, "noctis.morning_briefing", {});
  assert.equal(freshBrief.appleCalendarStale, undefined);
});

test("fleet.js issues OTA download tickets with a 10-minute (600000ms) TTL", async () => {
  const db = new Map();
  const key = C.randomHex(32);
  const token = C.randomHex(32);
  const bridge = {
    bedside: { board: "A", topic: "demo", key },
    byName: new Map([["A", { name: "A", timezone: "UTC" }]]),
    env: { RELEASE_TOKEN: token, ALLOW_UNSIGNED_OTA: "test-only" },
    store: {
      get: (k) => structuredClone(db.get(k)),
      put: (k, v) => Object.entries(typeof k === "string" ? { [k]: v } : k).forEach(([n, r]) => db.set(n, structuredClone(r))),
      delete: (k) => [k].flat().forEach((n) => db.delete(n)),
    },
  };
  const call = (path, body, auth = true) => {
    const url = new URL(path, "https://localhost");
    return fleet(bridge, new Request(url, {
      method: body ? "POST" : "GET",
      body,
      headers: { authorization: auth ? "Bearer " + token : "", "x-release-notes": "TTL%20test" },
    }), url);
  };

  const raw = new Uint8Array(130000);
  raw[0] = 233; raw[12] = 9; raw[23] = 1; raw[176] = 12;
  new DataView(raw.buffer).setUint32(32, 0xabcd5432, true);
  for (const [offset, text] of [[48, "ttl-test"], [80, "xiaozhi"], [240, "NOCTIS-FLEET-S3-4B-NVS-V1"]]) {
    raw.set(new TextEncoder().encode(text), offset);
  }
  raw.set(new Uint8Array(await crypto.subtle.digest("SHA-256", raw.subarray(0, -32))), raw.length - 32);

  const { latest } = await (await call("/admin/releases/upload", raw)).json();
  const ping = async () => {
    const nonce = C.randomHex(12);
    const box = await C.seal(C.unhex(key), JSON.stringify({ nonce, wall: T.wallSeconds("UTC"), build: "1".repeat(64), ready: true }), "fleet/check");
    const res = await call("/fleet/check/demo", box, false);
    assert.equal(res.status, 200);
    return JSON.parse(await C.unseal(C.unhex(key), await res.text(), "fleet/reply/" + nonce));
  };

  await ping();
  await call("/admin/releases/queue", JSON.stringify({ action: "queue", hash: latest.hash, names: ["A"] }));
  const before = Date.now();
  const offer = await ping();
  const after = Date.now();
  assert.ok(offer.url);
  const grant = offer.url.split("/fleet/image/")[1];
  const ticket = db.get("ticket:" + grant);
  assert.ok(ticket);
  assert.ok(ticket.until >= before + 595000 && ticket.until <= after + 605000, `expected ~600s TTL, got ${ticket.until - before}ms`);
});

test("multi-calendar Google support: cleanSettings, Google.run URL, listEvents, and boardEvents merge", async () => {
  assert.deepEqual(SETTINGS_DEFAULT.calendarIds, ["primary"]);
  assert.equal("calendarIds" in cleanSettings({ nickname: "Alex" }), false);
  assert.deepEqual(cleanSettings({ calendarIds: [] }).calendarIds, ["primary"]);
  assert.deepEqual(
    cleanSettings({ calendarIds: [" primary ", "work@group.calendar.google.com", "primary", "", "c3", "c4", "c5", "c6"] }).calendarIds,
    ["primary", "work@group.calendar.google.com", "c3", "c4", "c5"]
  );

  // Verify Google.run encodes the requested calendarId in the Calendar API URL
  const requestedUrls = [];
  const g = new Google({ GOOGLE_CLIENT_ID: "id", GOOGLE_CLIENT_SECRET: "sec" }, memStorage(), "https://example.com");
  g.api = async (_user, _tk, _method, url) => { requestedUrls.push(url); return { items: [] }; };
  await g.run("u1", "GOOGLECALENDAR_EVENTS_LIST", { calendarId: "work+team@group.calendar.google.com", maxResults: 5 });
  assert.ok(requestedUrls[0].includes("/calendars/work%2Bteam%40group.calendar.google.com/events?"));

  // Verify Bridge3.listEvents and boardEvents merge across configured calendarIds
  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];
  const tz = board.timezone;
  const tomorrow = T.dateStr(T.addDays(T.todayParts(tz), 1));

  await b.updateOwner(board.name, (o) => {
    o.settings = { calendarIds: ["primary", "work@group.calendar.google.com"] };
  });

  const seenCalIds = [];
  b.cal = {
    async connected() { return true; },
    async run(_user, _slug, args) {
      seenCalIds.push(args.calendarId);
      if (args.calendarId === "primary") {
        return {
          summary: "owner@example.com",
          items: [
            { id: "p1", summary: "Gym", start: { dateTime: `${tomorrow}T09:00:00+02:00` }, end: { dateTime: `${tomorrow}T10:00:00+02:00` } },
          ],
        };
      }
      return {
        summary: "Work",
        items: [
          { id: "w1", summary: "Standup", start: { dateTime: `${tomorrow}T08:00:00+02:00` }, end: { dateTime: `${tomorrow}T08:30:00+02:00` } },
          { id: "p1", summary: "Gym", start: { dateTime: `${tomorrow}T09:00:00+02:00` }, end: { dateTime: `${tomorrow}T10:00:00+02:00` } },
        ],
      };
    },
  };

  const listed = await b.listEvents(board.user_id, tz, { date_from: tomorrow, date_to: tomorrow });
  assert.deepEqual(seenCalIds, ["primary", "work@group.calendar.google.com"]);
  assert.equal(listed.account, "owner@example.com");
  assert.deepEqual(listed.events.map((e) => e.title), ["Standup", "Gym"]);

  const feed = await b.boardEvents(board);
  assert.equal(feed.linked, true);
  assert.deepEqual(feed.events.map((e) => e.title), ["Standup", "Gym"]);
});

test("safe household pairing: non-owner unlink preserves bed.owner and other links; non-owner forget is rejected", async () => {
  const b = makeBridge();
  await b.ready;
  const board = b.boards[0];
  const ownerCh = "1".repeat(32);
  const memberCh = "2".repeat(32);
  b.st.links[ownerCh] = { id: "l-owner", board: board.name, key: "AA".repeat(16), linked: "2026-12-28T20:00:00" };
  b.st.links[memberCh] = { id: "l-member", board: board.name, key: "BB".repeat(16), linked: "2026-12-28T20:05:00" };
  const ownerHash = await C.sha256hex(ownerCh);
  b.bedside.owner = ownerHash;

  // Non-owner forget must be rejected
  const forgetRes = await b.appRequest(memberCh, b.st.links[memberCh], { id: "f1", op: "forget", args: {} });
  assert.equal(forgetRes.ok, false);
  assert.equal(b.bedside.owner, ownerHash);
  assert.ok(b.st.links[ownerCh]);
  assert.ok(b.st.links[memberCh]);

  // Non-owner unlink removes only its own link and never clears bed.owner
  const unlinkRes = await b.appRequest(memberCh, b.st.links[memberCh], { id: "u1", op: "unlink", args: {} });
  assert.equal(unlinkRes.ok, true);
  assert.equal(b.st.links[memberCh], undefined);
  assert.ok(b.st.links[ownerCh]);
  assert.equal(b.bedside.owner, ownerHash);
});
