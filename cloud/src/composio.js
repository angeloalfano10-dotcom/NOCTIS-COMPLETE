// Google Calendar and Gmail through Composio's REST API (what the Python SDK's tool-router session calls).
export const TOOLKITS = { googlecalendar: "Google Calendar", gmail: "Gmail" };
const BASE = "https://backend.composio.dev";

export class Composio {
  constructor(env) {
    this.key = env.COMPOSIO_API_KEY;
    this.authConfigs = {};
    for (const tk of Object.keys(TOOLKITS)) {
      const v = (env[`COMPOSIO_AUTH_CONFIG_${tk.toUpperCase()}`] || "").trim();
      if (v) this.authConfigs[tk] = v;
    }
    this.sessions = new Map();
  }

  async api(method, path, body) {
    const r = await fetch(BASE + path, {
      method,
      signal: AbortSignal.timeout(20000),
      headers: { "x-api-key": this.key, "content-type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await r.text();
    let j;
    try { j = text ? JSON.parse(text) : {}; } catch { j = { raw: text }; }
    if (!r.ok) {
      const e = new Error((j && (j.error?.message || j.message || j.error)) || `Composio ${r.status}`);
      e.status = r.status;
      throw e;
    }
    return j;
  }

  async session(user) {
    let id = this.sessions.get(user);
    if (!id) {
      const body = { user_id: user, toolkits: { enable: Object.keys(TOOLKITS) }, manage_connections: { enable: true } };
      if (Object.keys(this.authConfigs).length) body.auth_configs = this.authConfigs;
      id = (await this.api("POST", "/api/v3.1/tool_router/session", body)).session_id;
      this.sessions.set(user, id);
    }
    return id;
  }

  // one retry with a fresh session if Composio forgot the old one
  async onSession(user, fn) {
    try {
      return await fn(await this.session(user));
    } catch (e) {
      if (e.status !== 404 && e.status !== 410) throw e;
      this.sessions.delete(user);
      return fn(await this.session(user));
    }
  }

  async connected(user, toolkit = "googlecalendar") {
    const j = await this.onSession(user, (s) => this.api("GET", `/api/v3.1/tool_router/session/${s}/toolkits?toolkits=${toolkit}`));
    return (j.items || []).some((i) => i.connected_account && i.connected_account.status === "ACTIVE");
  }

  async run(user, slug, args) {
    const j = await this.onSession(user, (s) => this.api("POST", `/api/v3.1/tool_router/session/${s}/execute`, { tool_slug: slug, arguments: args }));
    if (j.error || j.successful === false || j.result_type === "failed") {
      let msg = j.error;
      if (!msg && j.data) msg = j.data.message || j.data.http_error;
      throw new Error(String(msg || "the tool failed").slice(0, 400));
    }
    return j.data || {};
  }

  async authorize(user, toolkit) {
    const j = await this.onSession(user, (s) => this.api("POST", `/api/v3.1/tool_router/session/${s}/link`, { toolkit }));
    return j.redirect_url || j.redirectUrl || "";
  }

  async disconnectAll(user, toolkit) {
    const j = await this.api("GET", `/api/v3.1/connected_accounts?toolkit_slugs=${toolkit}&user_ids=${encodeURIComponent(user)}`);
    let gone = 0, failed = null;
    for (const a of j.items || []) {
      try {
        await this.api("POST", `/api/v3.1/connected_accounts/${a.id}/revoke`, {});
      } catch { /* Google refused the revoke: unlink anyway */ }
      try {
        await this.api("DELETE", `/api/v3.1/connected_accounts/${a.id}`);
        gone++;
      } catch (e) {
        if (e.status !== 404 && e.status !== 410) failed = e;      // still connected there: never report it as gone
      }
    }
    if (failed) throw new Error("The account couldn't be disconnected right now. Try again in a minute.");
    this.sessions.delete(user);
    return gone;
  }
}
