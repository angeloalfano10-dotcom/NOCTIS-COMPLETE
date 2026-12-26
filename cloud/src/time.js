// Wall-clock time in the board's time zone, the way server/noctis_bridge.py does it with zoneinfo.
const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
  "November", "December"];
const fmts = new Map();
const pad = (n, w = 2) => String(n).padStart(w, "0");

// the wall-clock parts of an instant in a zone
export function parts(ms, tz) {
  let f = fmts.get(tz);
  if (!f) {
    f = new Intl.DateTimeFormat("en-GB", { timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23" });
    fmts.set(tz, f);
  }
  const p = {};
  for (const x of f.formatToParts(new Date(ms))) p[x.type] = x.value;
  const y = +p.year, m = +p.month, d = +p.day, H = +p.hour % 24, M = +p.minute, S = +p.second;
  return { y, m, d, H, M, S, wd: new Date(Date.UTC(y, m - 1, d)).getUTCDay() };
}

// the wall-clock time as seconds since 1970 "as if it were UTC" (Python: calendar.timegm(local timetuple))
export function wallSeconds(tz, ms = Date.now()) {
  const p = parts(ms, tz);
  return Date.UTC(p.y, p.m - 1, p.d, p.H, p.M, p.S) / 1000;
}

function offsetMs(tz, ms) {
  const p = parts(ms, tz);
  return Date.UTC(p.y, p.m - 1, p.d, p.H, p.M, p.S) - Math.floor(ms / 1000) * 1000;
}

// Tolerated clock drift (seconds) between board RTC and Cloudflare edge wall clock.
// Widened from 20s to 60s to tolerate brief NTP drift / slow Wi-Fi handshakes while still blocking stale replays.
export const BOARD_WALL_DRIFT_S = 60;

// a wall-clock time in a zone -> the instant (ms), handling DST gaps and fall-back deterministically
export function zonedToUtc(y, m, d, H = 0, M = 0, S = 0, tz) {
  const guess = Date.UTC(y, m - 1, d, H, M, S);
  const off1 = offsetMs(tz, guess);
  let t = guess - off1;
  const off2 = offsetMs(tz, t);
  if (off2 !== off1) {
    t = guess - off2;
    // Check if the requested wall time falls inside a DST spring-forward gap.
    const check = parts(t, tz);
    if (check.y !== y || check.m !== m || check.d !== d || check.H !== H || check.M !== M) {
      // Advance to the valid instant immediately after the gap using the pre-transition offset.
      t = guess - off1;
    }
  }
  return t;
}

// seconds of wall time "as if UTC" -> the real instant in seconds (Python bedside.utc_start)
export function utcFromWall(wall, tz) {
  const d = new Date(wall * 1000);
  return Math.round(zonedToUtc(d.getUTCFullYear(), d.getUTCMonth() + 1, d.getUTCDate(), d.getUTCHours(),
    d.getUTCMinutes(), d.getUTCSeconds(), tz) / 1000);
}

export function nowText(tz, ms = Date.now()) {          // "%A %d %B %Y, %H:%M"
  const p = parts(ms, tz);
  return `${DAYS[p.wd]} ${pad(p.d)} ${MONTHS[p.m - 1]} ${p.y}, ${pad(p.H)}:${pad(p.M)}`;
}

export function todayParts(tz, ms = Date.now()) {
  const p = parts(ms, tz);
  return { y: p.y, m: p.m, d: p.d };
}

export const dateStr = (p) => `${p.y}-${pad(p.m)}-${pad(p.d)}`;

export function addDays(p, n) {
  const t = new Date(Date.UTC(p.y, p.m - 1, p.d + n));
  return { y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate() };
}

export function parseDate(text) {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(text || "").trim());
  if (!m) throw new Error(`not a date: ${text}`);
  return { y: +m[1], m: +m[2], d: +m[3] };
}

// "2026-10-25 18:30" or "2026-10-25T18:30:00+03:00" -> wall-clock parts (any offset dropped: it means local time)
export function wallTime(text) {
  const m = /^(\d{4})-(\d{2})-(\d{2})[T ](\d{1,2}):(\d{2})(?::(\d{2}))?/.exec(String(text).trim());
  if (!m) throw new Error(`not a date and time: ${text}`);
  return { y: +m[1], m: +m[2], d: +m[3], H: +m[4], M: +m[5], S: +(m[6] || 0) };
}

export function addMinutes(w, mins) {
  const t = new Date(Date.UTC(w.y, w.m - 1, w.d, w.H, w.M + mins, w.S));
  return { y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate(), H: t.getUTCHours(), M: t.getUTCMinutes(), S: t.getUTCSeconds() };
}

export const isoWall = (w) => `${dateStr(w)}T${pad(w.H)}:${pad(w.M)}:${pad(w.S || 0)}`;

// "2026-10-25T00:00:00+02:00": midnight of a date in the zone, with its offset (Python datetime.combine(...).isoformat())
export function midnightIso(p, tz) {
  const t = zonedToUtc(p.y, p.m, p.d, 0, 0, 0, tz);
  const off = Math.round(offsetMs(tz, t) / 60000);
  const sign = off < 0 ? "-" : "+";
  const a = Math.abs(off);
  return `${dateStr(p)}T00:00:00${sign}${pad(Math.floor(a / 60))}:${pad(a % 60)}`;
}

function instantOf(iso) {
  return Date.parse(String(iso.dateTime).replace(/Z$/, "+00:00"));
}

// Google's start -> "2026-10-25 18:30" local, or the date of an all-day event
export function localIso(iso, tz) {
  if (iso && iso.dateTime) {
    const p = parts(instantOf(iso), tz);
    return `${dateStr(p)} ${pad(p.H)}:${pad(p.M)}`;
  }
  return (iso && iso.date) || "";
}

// Google's start/end -> "Sun 25 Oct 18:30" ("Sun 25 Oct (all day)")
export function sayTime(iso, tz) {
  if (iso && iso.dateTime) {
    const p = parts(instantOf(iso), tz);
    return `${DAYS[p.wd].slice(0, 3)} ${pad(p.d)} ${MONTHS[p.m - 1].slice(0, 3)} ${pad(p.H)}:${pad(p.M)}`;
  }
  const p = parseDate((iso && iso.date) || "1970-01-01");
  const wd = new Date(Date.UTC(p.y, p.m - 1, p.d)).getUTCDay();
  return `${DAYS[wd].slice(0, 3)} ${pad(p.d)} ${MONTHS[p.m - 1].slice(0, 3)} (all day)`;
}

export function sayWall(w) {                              // "%a %d %b %Y %H:%M" of a wall time
  const wd = new Date(Date.UTC(w.y, w.m - 1, w.d)).getUTCDay();
  return `${DAYS[wd].slice(0, 3)} ${pad(w.d)} ${MONTHS[w.m - 1].slice(0, 3)} ${w.y} ${pad(w.H)}:${pad(w.M)}`;
}

export function shortStamp(tz, ms = Date.now()) {         // "%d %b %H:%M"
  const p = parts(ms, tz);
  return `${pad(p.d)} ${MONTHS[p.m - 1].slice(0, 3)} ${pad(p.H)}:${pad(p.M)}`;
}

export function localMinute(tz, ms = Date.now()) {        // "%Y-%m-%d %H:%M"
  const p = parts(ms, tz);
  return `${dateStr(p)} ${pad(p.H)}:${pad(p.M)}`;
}

// A zone name the apps and Google's libraries all know, for a clock that is `off` seconds ahead of UTC. null if none.
const PART_HOUR = { 12600: "Asia/Tehran", 16200: "Asia/Kabul", 19800: "Asia/Kolkata", 20700: "Asia/Kathmandu",
  23400: "Asia/Yangon", 34200: "Australia/Darwin" };
export function zoneAt(off) {
  if (off % 3600) return PART_HOUR[off] || null;
  const h = off / 3600;
  return h ? `Etc/GMT${h > 0 ? "-" : "+"}${Math.abs(h)}` : "UTC";        // the Etc names have their sign backwards
}

export const offsetSeconds = (tz, ms = Date.now()) => wallSeconds(tz, ms) - Math.floor(ms / 1000);
