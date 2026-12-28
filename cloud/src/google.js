// Google Calendar and Gmail straight from Google, no Composio: the owner signs in on Google's own page, which says
// "offhours wants to access your Google Account" (the consent screen of the offhours-noctis Google Cloud project), and
// Google hands the access to this bridge (/oauth/callback). Tokens live in the Durable Object's storage.
// Same interface as composio.js (connected, run, authorize, disconnectAll), so the rest of the bridge didn't change.
import * as T from "./time.js";
import { b64, randomHex, safeEqual } from "./crypto.js";

export const TOOLKITS = { googlecalendar: "Google Calendar", gmail: "Gmail" };
const SCOPES = {
  googlecalendar: "https://www.googleapis.com/auth/calendar.events",
  gmail: "https://www.googleapis.com/auth/gmail.send",
};
const calEventsUrl = (calId) =>
  `https://www.googleapis.com/calendar/v3/calendars/${encodeURIComponent(calId || "primary")}/events`;
const CAL = calEventsUrl("primary");
const START_MINUTES = 30;          // a connect link works for 30 minutes
const OAUTH_COOKIE = "noctis_oauth_state";
const STRICT_EMAIL_RE = /^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]{1,64}@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$/;

function base64url(bytes) {
  return b64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function pkceChallenge(verifier) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier));
  return base64url(new Uint8Array(digest));
}

function readCookie(header, name) {
  if (!header) return "";
  for (const part of String(header).split(";")) {
    const idx = part.indexOf("=");
    if (idx <= 0) continue;
    if (part.slice(0, idx).trim() === name) return part.slice(idx + 1).trim();
  }
  return "";
}

export class Google {
  constructor(env, store, base) {
    this.id = env.GOOGLE_CLIENT_ID;
    this.secret = env.GOOGLE_CLIENT_SECRET;
    this.store = store;
    this.base = base.replace(/\/+$/, "");
    this.redirect = this.base + "/oauth/callback";
    this._refreshing = new Map();
    this._revGen = new Map();
  }

  key(user, tk) { return `google:${user}:${tk}`; }
  async rec(user, tk) { return (await this.store.get(this.key(user, tk))) || null; }

  async connected(user, toolkit = "googlecalendar") {
    const r = await this.rec(user, toolkit);
    return !!(r && r.refresh);
  }

  // a short link (fits a QR code) that sends the browser on to Google's sign-in
  async authorize(user, toolkit) {
    const state = randomHex(24);
    const verifier = base64url(crypto.getRandomValues(new Uint8Array(32)));
    const nonce = randomHex(16);
    await this.store.put("gstate:" + state, { user, toolkit, verifier, nonce, made: Date.now() });
    return `${this.base}/connect/${state}`;
  }

  async startRedirect(state) {
    if (!/^[a-f0-9]{32,64}$/.test(String(state || ""))) return null;
    const s = await this.store.get("gstate:" + state);
    if (!s || Date.now() - s.made > START_MINUTES * 60000) return null;
    const q = new URLSearchParams({
      client_id: this.id, redirect_uri: this.redirect, response_type: "code", access_type: "offline", prompt: "consent",
      include_granted_scopes: "true", scope: "openid email " + SCOPES[s.toolkit], state,
    });
    if (s.verifier) {
      q.set("code_challenge", await pkceChallenge(s.verifier));
      q.set("code_challenge_method", "S256");
    }
    const headers = new Headers({ Location: "https://accounts.google.com/o/oauth2/v2/auth?" + q });
    if (s.nonce) {
      headers.append("Set-Cookie", `${OAUTH_COOKIE}=${s.nonce}; Path=/oauth/callback; HttpOnly; SameSite=Lax; Secure; Max-Age=${START_MINUTES * 60}`);
    }
    return new Response(null, { status: 302, headers });
  }

  async startUrl(state) {
    const res = await this.startRedirect(state);
    return res ? res.headers.get("Location") : null;
  }

  // Google sends the browser back here; returns {user, toolkit, email} or throws with a message for the page
  async callback(url, request = null) {
    const state = url.searchParams.get("state") || "";
    if (!/^[a-f0-9]{32,64}$/.test(state)) throw new Error("This link has run out. Start again from the offhours app or NOCTIS.");
    const s = await this.store.get("gstate:" + state);
    await this.store.delete("gstate:" + state);
    if (!s || Date.now() - s.made > START_MINUTES * 60000) throw new Error("This link has run out. Start again from the offhours app or NOCTIS.");
    if (url.searchParams.get("error")) {
      const e = new Error(url.searchParams.get("error") === "access_denied" ? "You didn't allow access." : "Google couldn't finish the sign-in. Start again from the offhours app or NOCTIS.");
      throw Object.assign(e, { user: s.user });
    }
    if (request && s.nonce) {
      const cookieNonce = readCookie(request.headers.get("cookie"), OAUTH_COOKIE);
      if (!cookieNonce || !(await safeEqual(cookieNonce, s.nonce))) {
        throw new Error("Sign-in session did not match. Start again from the offhours app or NOCTIS.");
      }
    }
    try { return await this.finishSignIn(url, s); }
    catch (e) { e.user = s.user; throw e; }              // the link is used up: whoever shows it needs a new one
  }

  async finishSignIn(url, s) {
    const fields = { grant_type: "authorization_code", code: url.searchParams.get("code") || "", redirect_uri: this.redirect };
    if (s.verifier) fields.code_verifier = s.verifier;
    const tok = await this.token(fields);
    if (!tok.refresh_token) throw new Error("Google didn't give lasting access. Try again.");
    // Google's page lets people untick a permission and still press Continue. That is not connected.
    if (tok.scope && !String(tok.scope).split(/\s+/).includes(SCOPES[s.toolkit]))
      throw new Error(`NOCTIS wasn't allowed to use ${TOOLKITS[s.toolkit]}. Start again and leave its box ticked on Google's page.`);
    const email = emailOf(tok.id_token);
    await this.store.put(this.key(s.user, s.toolkit), { refresh: tok.refresh_token, access: tok.access_token,
      exp: Date.now() + (tok.expires_in || 3600) * 1000, email, scope: tok.scope || "", at: Date.now() });
    await this.dropStates(s.user, s.toolkit);
    return { user: s.user, toolkit: s.toolkit, email };
  }

  async token(fields) {
    const r = await fetch("https://oauth2.googleapis.com/token", { method: "POST", signal: AbortSignal.timeout(15000),
      headers: { "content-type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: this.id, client_secret: this.secret, ...fields }) });
    const j = await r.json().catch(() => ({}));
    if (!r.ok) {
      const e = new Error(j.error_description || j.error || `Google sign-in ${r.status}`);
      e.code = j.error;
      throw e;
    }
    return j;
  }

  async access(user, tk, force = false) {
    const r = await this.rec(user, tk);
    if (!r || !r.refresh) throw new Error(`${TOOLKITS[tk]} isn't connected. Connect it in the offhours app, under Connections.`);
    if (!force && r.access && Date.now() < r.exp - 60000) return r.access;
    const lockKey = this.key(user, tk);
    const pending = this._refreshing.get(lockKey);
    if (pending) return pending;
    const startGen = this._revGen?.get(lockKey) || 0;
    const task = (async () => {
      let tok;
      try {
        tok = await this.token({ grant_type: "refresh_token", refresh_token: r.refresh });
      } catch (e) {
        if (e.code === "invalid_grant") {                 // access withdrawn at Google: forget it, show "connect" again
          await this.store.delete(lockKey);
          throw new Error(`${TOOLKITS[tk]} access was withdrawn. Connect it again in the offhours app.`);
        }
        throw e;
      }
      const next = { ...r, access: tok.access_token, exp: Date.now() + (tok.expires_in || 3600) * 1000 };
      if (tok.refresh_token) next.refresh = tok.refresh_token;
      const curGen = this._revGen?.get(lockKey) || 0;
      const current = await this.store.get(lockKey);
      if (curGen !== startGen || !current || !current.refresh) {
        throw new Error(`${TOOLKITS[tk]} was disconnected. Connect it again in the offhours app.`);
      }
      await this.store.put(lockKey, next);
      return next.access;
    })();
    this._refreshing.set(lockKey, task);
    try { return await task; }
    finally { if (this._refreshing.get(lockKey) === task) this._refreshing.delete(lockKey); }
  }

  async api(user, tk, method, url, body) {
    for (let attempt = 0; attempt < 2; attempt++) {
      const r = await fetch(url, { method, signal: AbortSignal.timeout(20000),
        headers: { authorization: "Bearer " + (await this.access(user, tk, attempt > 0)), "content-type": "application/json" },
        body: body === undefined ? undefined : JSON.stringify(body) });
      if (r.status === 401 && attempt === 0) continue;
      if (r.status === 204) return {};
      const j = await r.json().catch(() => ({}));
      if (!r.ok) throw new Error((j.error && (j.error.message || j.error)) || `Google ${r.status}`);
      return j;
    }
    throw new Error("Google refused the access. Connect it again in the offhours app.");
  }

  // the Composio tool names the bridge uses, done with Google's own APIs
  async run(user, slug, a) {
    const enc = encodeURIComponent;
    switch (slug) {
      case "GOOGLECALENDAR_EVENTS_LIST": {
        const q = new URLSearchParams({
          fields: "summary,items(id,summary,start,end,location,description,visibility,extendedProperties)",
        });
        for (const [k, v] of [["singleEvents", a.singleEvents], ["orderBy", a.orderBy], ["maxResults", a.maxResults],
          ["timeMin", a.timeMin], ["timeMax", a.timeMax], ["q", a.query]]) if (v !== undefined && v !== null && v !== "") q.set(k, String(v));
        const calUrl = calEventsUrl(a.calendarId || a.calendar_id || "primary");
        return this.api(user, "googlecalendar", "GET", `${calUrl}?${q}`);
      }
      case "GOOGLECALENDAR_EVENTS_GET":
        return this.api(user, "googlecalendar", "GET", `${CAL}/${enc(a.event_id)}` + (a.time_zone ? `?timeZone=${enc(a.time_zone)}` : ""));
      case "GOOGLECALENDAR_CREATE_EVENT": {
        const start = T.wallTime(a.start_datetime);
        const mins = (a.event_duration_hour || 0) * 60 + (a.event_duration_minutes || 0) || 60;
        const body = { summary: a.summary, start: { dateTime: T.isoWall(start), timeZone: a.timezone },
          end: { dateTime: T.isoWall(T.addMinutes(start, mins)), timeZone: a.timezone } };
        if (a.location) body.location = a.location;
        if (a.description) body.description = a.description;
        return this.api(user, "googlecalendar", "POST", CAL, body);
      }
      case "GOOGLECALENDAR_PATCH_EVENT": {
        const body = {};
        for (const k of ["summary", "location", "description"]) if (a[k]) body[k] = a[k];
        if (a.start_time) body.start = { dateTime: a.start_time, timeZone: a.timezone };
        if (a.end_time) body.end = { dateTime: a.end_time, timeZone: a.timezone };
        return this.api(user, "googlecalendar", "PATCH", `${CAL}/${enc(a.event_id)}`, body);
      }
      case "GOOGLECALENDAR_DELETE_EVENT":
        return this.api(user, "googlecalendar", "DELETE", `${CAL}/${enc(a.event_id)}`);
      case "GMAIL_SEND_EMAIL": {
        const raw = mime(a.recipient_email, a.subject || "", a.body || "");
        return this.api(user, "gmail", "POST", "https://gmail.googleapis.com/gmail/v1/users/me/messages/send", { raw });
      }
      case "GMAIL_GET_PROFILE": {
        const r = await this.rec(user, "gmail");
        return { emailAddress: (r && r.email) || "" };
      }
      default:
        throw new Error(`unknown Google action ${slug}`);
    }
  }

  async disconnectAll(user, toolkit) {
    const lockKey = this.key(user, toolkit);
    this._revGen = this._revGen || new Map();
    this._revGen.set(lockKey, (this._revGen.get(lockKey) || 0) + 1);
    await this.dropStates(user, toolkit);
    const r = await this.rec(user, toolkit);
    if (!r) return 0;
    try {
      await fetch("https://oauth2.googleapis.com/revoke", { method: "POST", signal: AbortSignal.timeout(10000),
        headers: { "content-type": "application/x-www-form-urlencoded" }, body: new URLSearchParams({ token: r.refresh }) });
    } catch { /* forget it here anyway */ }
    await this.store.delete(lockKey);
    return 1;
  }

  // Sign-in links still open for this account: once it is connected or disconnected, an old one must not change it again.
  async dropStates(user, toolkit) {
    if (!this.store?.list) return;
    const open = [...(await this.store.list({ prefix: "gstate:", limit: 1000 }))]
      .filter(([, s]) => s && s.user === user && s.toolkit === toolkit).map(([k]) => k);
    for (let i = 0; i < open.length; i += 100) await this.store.delete(open.slice(i, i + 100));
  }

  async pruneStates() {
    if (!this.store?.list) return 0;
    const cut = Date.now() - START_MINUTES * 60000;
    const opts = { prefix: "gstate:", limit: 100 };
    if (this._stateCursor) opts.startAfter = this._stateCursor;
    const entries = await this.store.list(opts);
    const old = [];
    let count = 0, lastKey = null;
    for (const [k, s] of entries) {
      count++; lastKey = k;
      if (!s || typeof s.made !== "number" || s.made < cut) old.push(k);
    }
    this._stateCursor = count === 100 ? lastKey : undefined;
    if (old.length) await this.store.delete(old);
    return old.length;
  }
}

function b64utf8(text) {
  const bytes = new TextEncoder().encode(text);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

export function mime(to, subject, body) {
  const cleanTo = String(to || "").trim();
  const cleanSubject = String(subject || "");
  if (/[\r\n,;<>\0]/.test(cleanTo) || !STRICT_EMAIL_RE.test(cleanTo)) {
    throw new Error("Invalid email recipient.");
  }
  if (/[\r\n\0]/.test(cleanSubject)) {
    throw new Error("Invalid email subject.");
  }
  const b = b64utf8(body).replace(/.{76}/g, "$&\r\n");
  const msg = [`To: ${cleanTo}`, `Subject: =?UTF-8?B?${b64utf8(cleanSubject)}?=`, "MIME-Version: 1.0",
    'Content-Type: text/plain; charset="UTF-8"', "Content-Transfer-Encoding: base64", "", b].join("\r\n");
  return b64utf8(msg).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function emailOf(idToken) {
  try {
    const p = idToken.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(p + "===".slice((p.length + 3) % 4)), (c) => c.charCodeAt(0)))).email || "";
  } catch {
    return "";
  }
}

export function page(title, text, ok = true) {
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  return new Response(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)} · offhours</title><style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0B0A0C;color:#F5F2EC;font:16px/1.5 Manrope,system-ui,-apple-system,Segoe UI,sans-serif}
main{max-width:420px;padding:32px;text-align:center}.mark{font-weight:700;letter-spacing:-.04em;font-size:20px;color:#F5F2EC;margin-bottom:28px}
.mark span{color:#FFB36B}h1{font-size:28px;letter-spacing:-.04em;margin:0 0 12px;color:${ok ? "#FFD2A2" : "#FF7A6E"}}p{color:#9D958D;margin:0}
</style></head><body><main><div class="mark">off<span>hours</span></div><h1>${esc(title)}</h1><p>${esc(text)}</p></main></body></html>`,
  { status: ok ? 200 : 400, headers: { "content-type": "text/html; charset=utf-8" } });
}
