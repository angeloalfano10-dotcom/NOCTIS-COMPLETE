import { randomHex, safeEqual, sha256hex, streamReadLimited } from "./crypto.js";
import { nowText } from "./time.js";

// The control center API: one signed-in page for the bridge, the phones, the bedside NOCTIS and its updates.
// It reuses the bridge's own owner operations (the same ones the iPhone app drives), so a change made here is
// checked, confirmed by the board and visible in the app. It never touches the voice assistant (Xiaozhi).
const CHANNEL = "web-console";
const PHASES = ["Awake", "Listening", "Thinking", "Speaking", "Alarm ringing", "Asleep", "Morning briefing", "Tracking sleep"];
const KEYS = new Set(["volume", "brightness", "display", "style", "briefing", "hop"]);
const reply = (data, status = 200) => Response.json(data, { status, headers: { "cache-control": "no-store" } });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function signedIn(bridge, request, url) {
  const token = String(bridge.env.CONSOLE_TOKEN || bridge.env.RELEASE_TOKEN || "").trim();
  const secure = url.protocol === "https:" || ["localhost", "127.0.0.1"].includes(url.hostname);
  if (!token || !secure) return false;
  const given = (request.headers.get("authorization") || "").replace(/^Bearer /, "");
  return safeEqual(given, token);
}

function clientIp(request) {
  return request.headers.get("cf-connecting-ip") || request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() || "local";
}

// Too many wrong tokens in a row lock the IP for a minute (persisted in DO storage when available).
async function throttled(bridge, ip) {
  const now = Date.now();
  const key = `authfail:console:${ip}`;
  const stored = await bridge.store?.get?.(key);
  if (Array.isArray(stored)) return stored.filter((t) => t > now - 60000).length >= 10;
  bridge.consoleFails = (bridge.consoleFails || []).filter((t) => t > now - 60000);
  return bridge.consoleFails.length >= 10;
}

async function recordFail(bridge, ip) {
  const now = Date.now();
  const key = `authfail:console:${ip}`;
  const existing = (await bridge.store?.get?.(key)) || [];
  const next = existing.filter((t) => typeof t === "number" && t > now - 60000);
  next.push(now);
  await bridge.store?.put?.(key, next);
  bridge.consoleFails = [...(bridge.consoleFails || []).filter((t) => t > now - 60000), now];
}

async function clearFail(bridge, ip) {
  await bridge.store?.delete?.(`authfail:console:${ip}`);
}

async function snapshot(bridge, board) {
  try { await Promise.race([bridge.boardSnapshot(CHANNEL, board), sleep(8000)]); } catch { /* the board's age says which */ }
  const seen = bridge.snap.get(board.name);
  return seen ? { at: seen[0], state: seen[1] } : null;
}

function deviceView(bridge, board, seen) {
  if (!seen) return { name: board.display_name || board.name, online: false, heard: null };
  const s = seen.state, pulse = bridge.pulse;
  const live = pulse && pulse.board === board.name && Date.now() - pulse.ts < 110000;
  const phase = live ? pulse.mode : Number.isInteger(s.mode) ? s.mode : null;
  const out = { name: board.display_name || board.name, online: Date.now() - seen.at < 120000, heard: seen.at,
    phase, phaseLabel: PHASES[phase] || "Awake", zone: board.timezone };
  for (const k of ["build", "firmware", "uptime", "rssi", "volume", "brightness", "display", "style", "briefing",
    "birthday", "occasion", "revision", "alarms", "note", "noteAt", "night", "tracking"]) if (k in s) out[k] = s[k];
  if (live && Number.isInteger(pulse.progress)) out.progress = pulse.progress;
  return out;
}

async function services(bridge, board) {
  try {
    const st = await Promise.race([bridge.appState(board), sleep(5000).then(() => null)]);
    if (!st) return { checked: false };
    return { checked: true, assistant: !!st.assistant, calendar: !!st.calendar?.linked, gmail: !!st.gmail?.linked,
      personality: st.settings?.personality || "", voice: st.settings?.voice || "" };
  } catch { return { checked: false }; }
}

async function overview(bridge, board) {
  const owner = bridge.bedside && bridge.bedside.owner;
  const [seen, svc] = await Promise.all([snapshot(bridge, board), services(bridge, board)]);
  const phones = [];
  for (const [channel, link] of Object.entries(bridge.st.links || {}))
    phones.push({ linked: link.linked, owner: !!owner && (await sha256hex(channel)) === owner });
  const log = (bridge.lines || []).slice(-40).filter((l) => !/email|google|voice change|owner record|calendar|subject|recipient|args|note|phone|token|secret/i.test(l));
  return { now: nowText(board.timezone), device: deviceView(bridge, board, seen), services: svc, phones,
    bridge: { assistant: !!bridge.agentUp(board.name), phoneSeen: bridge.phoneSeen || null, topics: bridge.relay?.topics?.size ?? 0 },
    log };
}

async function run(bridge, board, op, args) {
  try {
    const result = await bridge.bedRequest(true, CHANNEL, randomHex(12), op, args, board.timezone);
    bridge.snap.set(board.name, [Date.now(), result]);
    bridge.log(`[${board.name}] web console: ${op}${args.key ? " " + args.key : ""}`);
    return reply({ ok: true, device: deviceView(bridge, board, { at: Date.now(), state: result }) });
  } catch (e) {
    return reply({ error: String(e.message || "That didn't work.").slice(0, 200) }, 502);
  }
}

export async function consoleRoute(bridge, request, url) {
  const ip = clientIp(request);
  if (await throttled(bridge, ip)) return reply({ error: "Too many wrong tokens. Wait a minute." }, 429);
  if (!(await signedIn(bridge, request, url))) {
    await recordFail(bridge, ip);
    return reply({ error: "Sign in with the release token." }, 401);
  }
  await clearFail(bridge, ip);
  const op = url.pathname.replace(/^\/admin\/console\//, "");
  const bed = bridge.bedside, board = bed && bridge.byName.get(bed.board);
  if (!board) return reply({ error: "No bedside NOCTIS is linked to this bridge yet." }, 409);
  if (op === "overview" && request.method === "GET") return reply(await overview(bridge, board));
  if (request.method !== "POST") return reply({}, 405);
  let raw;
  try { raw = await streamReadLimited(request, 8000); } catch (e) { return reply({ error: e.status === 413 ? "Request too large." : "Invalid request." }, e.status || 400); }
  let body;
  try { body = JSON.parse(new TextDecoder().decode(raw)); } catch { return reply({ error: "Invalid request." }, 400); }
  if (!body || typeof body !== "object") return reply({ error: "Invalid request." }, 400);

  if (op === "refresh") return run(bridge, board, "read", {});
  if (op === "device") {
    if (!KEYS.has(body.key)) return reply({ error: "Unknown control." }, 400);
    return run(bridge, board, "control", { key: body.key, value: body.key === "hop" ? 1 : body.value });
  }
  if (op === "alarms") {
    if (!Array.isArray(body.list) || !Number.isInteger(body.revision)) return reply({ error: "Refresh the alarms before saving." }, 400);
    return run(bridge, board, "alarms", { list: body.list, revision: body.revision });
  }
  // Sleep tracking, the same two requests the phone makes. The night's data itself is never shown here: only how long it is.
  if (op === "sleep/start") {
    try {
      const r = await bridge.bedRequest(true, CHANNEL, randomHex(12), "start", {}, board.timezone);
      bridge.log(`[${board.name}] web console: start sleep`);
      return reply({ ok: true, start: r.start });
    } catch (e) { return reply({ error: String(e.message || "That didn't work.").slice(0, 200) }, 502); }
  }
  if (op === "sleep/end") {
    if (!Number.isInteger(body.start)) return reply({ error: "Start a night first." }, 400);
    try {
      const r = await bridge.bedRequest(true, CHANNEL, randomHex(12), "finish", { start: body.start }, board.timezone);
      bridge.log(`[${board.name}] web console: end sleep`);
      const bytes = typeof r.data === "string" ? Math.floor(r.data.replace(/=+$/, "").length * 3 / 4) : 0;
      return reply({ ok: true, start: r.start, wake: r.wake, slices: bytes, minutes: Math.round(bytes / 2) });
    } catch (e) { return reply({ error: String(e.message || "That didn't work.").slice(0, 200) }, 502); }
  }
  if (op === "note") {
    const text = typeof body.text === "string" ? body.text.trim() : "";
    return run(bridge, board, "control", { key: "note", text, at: text ? body.at : 0 });
  }
  return reply({}, 404);
}
