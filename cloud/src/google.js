// Google Calendar and Gmail straight from Google, no Composio: the owner signs in on Google's own page, which says
// "offhours wants to access your Google Account" (the consent screen of the offhours-noctis Google Cloud project), and
// Google hands the access to this bridge (/oauth/callback). Tokens live in the Durable Object's storage.
// Same interface as composio.js (connected, run, authorize, disconnectAll), so the rest of the bridge didn't change.
import * as T from "./time.js";
import { randomHex } from "./crypto.js";

export const TOOLKITS = { googlecalendar: "Google Calendar", gmail: "Gmail" };
const SCOPES = {
  googlecalendar: "https://www.googleapis.com/auth/calendar.events",
  gmail: "https://www.googleapis.com/auth/gmail.send",
};
const CAL = "https://www.googleapis.com/calendar/v3/calendars/primary/events";
const START_MINUTES = 30;          // a connect link works for 30 minutes

export class Google {
  constructor(env, store, base) {
    this.id = env.GOOGLE_CLIENT_ID;
    this.secret = env.GOOGLE_CLIENT_SECRET;
    this.store = store;
    this.base = base.replace(/\/+$/, "");
    this.redirect = this.base + "/oauth/callback";
  }

  key(user, tk) { return `google:${user}:${tk}`; }
  async rec(user, tk) { return (await this.store.get(this.key(user, tk))) || null; }

  async connected(user, toolkit = "googlecalendar") {
    const r = await this.rec(user, toolkit);
    return !!(r && r.refresh);
  }

  // a short link (fits a QR code) that sends the browser on to Google's sign-in
  async authorize(user, toolkit) {
    const state = randomHex(16);
    await this.store.put("gstate:" + state, { user, toolkit, made: Date.now() });
    return `${this.base}/connect/${state}`;
  }

  async startUrl(state) {
    const s = await this.store.get("gstate:" + state);
    if (!s || Date.now() - s.made > START_MINUTES * 60000) return null;
    const q = new URLSearchParams({
      client_id: this.id, redirect_uri: this.redirect, response_type: "code", access_type: "offline", prompt: "consent",
      include_granted_scopes: "true", scope: "openid email " + SCOPES[s.toolkit], state,
    });
    return "https://accounts.google.com/o/oauth2/v2/auth?" + q;
  }

  // Google sends the browser back here; returns {user, toolkit, email} or throws with a message for the page
  async callback(url) {
    const state = url.searchParams.get("state") || "";
    const s = await this.store.get("gstate:" + state);
    await this.store.delete("gstate:" + state);
    if (url.searchParams.get("error")) throw new Error(url.searchParams.get("error") === "access_denied" ? "You didn't allow access." : "Google said: " + url.searchParams.get("error"));
    if (!s || Date.now() - s.made > START_MINUTES * 60000) throw new Error("This link has run out. Start again from the offhours app or NOCTIS.");
    const tok = await this.token({ grant_type: "authorization_code", code: url.searchParams.get("code") || "", redirect_uri: this.redirect });
    if (!tok.refresh_token) throw new Error("Google didn't give lasting access. Try again.");
    const email = emailOf(tok.id_token);
    await this.store.put(this.key(s.user, s.toolkit), { refresh: tok.refresh_token, access: tok.access_token,
      exp: Date.now() + (tok.expires_in || 3600) * 1000, email, scope: tok.scope || "", at: Date.now() });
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
    let tok;
    try {
      tok = await this.token({ grant_type: "refresh_token", refresh_token: r.refresh });
    } catch (e) {
      if (e.code === "invalid_grant") {                 // access withdrawn at Google: forget it, show "connect" again
        await this.store.delete(this.key(user, tk));
        throw new Error(`${TOOLKITS[tk]} access was withdrawn. Connect it again in the offhours app.`);
      }
      throw e;
    }
    Object.assign(r, { access: tok.access_token, exp: Date.now() + (tok.expires_in || 3600) * 1000 });
    if (tok.refresh_token) r.refresh = tok.refresh_token;
    await this.store.put(this.key(user, tk), r);
    return r.access;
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
        const q = new URLSearchParams();
        for (const [k, v] of [["singleEvents", a.singleEvents], ["orderBy", a.orderBy], ["maxResults", a.maxResults],
          ["timeMin", a.timeMin], ["timeMax", a.timeMax], ["q", a.query]]) if (v !== undefined && v !== null && v !== "") q.set(k, String(v));
        return this.api(user, "googlecalendar", "GET", `${CAL}?${q}`);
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
    const r = await this.rec(user, toolkit);
    if (!r) return 0;
    try {
      await fetch("https://oauth2.googleapis.com/revoke", { method: "POST", signal: AbortSignal.timeout(10000),
        headers: { "content-type": "application/x-www-form-urlencoded" }, body: new URLSearchParams({ token: r.refresh }) });
    } catch { /* forget it here anyway */ }
    await this.store.delete(this.key(user, toolkit));
    return 1;
  }
}

function b64utf8(text) {
  const bytes = new TextEncoder().encode(text);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

function mime(to, subject, body) {
  const b = b64utf8(body).replace(/.{76}/g, "$&\r\n");
  const msg = [`To: ${to}`, `Subject: =?UTF-8?B?${b64utf8(subject)}?=`, "MIME-Version: 1.0",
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
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  return new Response(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)} · offhours</title><style>
body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0B0A0C;color:#F5F2EC;font:16px/1.5 Manrope,system-ui,-apple-system,Segoe UI,sans-serif}
main{max-width:420px;padding:32px;text-align:center}.mark{font-weight:700;letter-spacing:-.04em;font-size:20px;color:#F5F2EC;margin-bottom:28px}
.mark span{color:#FFB36B}h1{font-size:28px;letter-spacing:-.04em;margin:0 0 12px;color:${ok ? "#FFD2A2" : "#FF7A6E"}}p{color:#9D958D;margin:0}
</style></head><body><main><div class="mark">off<span>hours</span></div><h1>${esc(title)}</h1><p>${esc(text)}</p></main></body></html>`,
  { status: ok ? 200 : 400, headers: { "content-type": "text/html; charset=utf-8" } });
}
