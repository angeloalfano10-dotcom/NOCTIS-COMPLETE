// A small stand-in for ntfy.sh, inside the bridge: the same URLs and message format the iPhone app, the Android app
// and NOCTIS already use (POST /<topic>, GET /<topic>/json?since=...&poll=1, streaming GET /<topic>/json).
// Messages live in memory for 12 hours (ntfy.sh keeps them 12 hours too); the bridge's own state is kept in storage.
import { randomHex } from "./crypto.js";

export const TOPIC_RE = /^[A-Za-z0-9_-]{1,64}$/;
const KEEP_MS = 12 * 3600 * 1000;
const PER_TOPIC = 40;
const MAX_TOPICS = 500;
const MAX_SUBS_PER_TOPIC = 16;
const MAX_BODY = 4096;
const MESSAGE_ID = /^[a-f0-9]{12}$/;  // randomHex(6), sometimes all digits
const BOARD_POLL_BYTES = 5000;        // night_transport.inc discards larger responses
const BOARD_POLL_COUNT = 4;
const STREAM_MS = 5 * 60 * 1000;     // a stream closes after 5 minutes; clients open it again
const KEEPALIVE_MS = 30 * 1000;
const enc = new TextEncoder();

export class Relay {
  constructor() {
    this.topics = new Map();         // topic -> [{id, time, ms, event, topic, message}]
    this.subs = new Map();           // topic -> Set(fn(msg))
    this.onPublish = null;           // (topic, msg) => void, for the bridge's own topics
  }

  publish(topic, message, { quiet = false, keep = false, boardWall } = {}) {
    const ms = Date.now();
    const msg = { id: randomHex(6), time: boardWall ?? Math.floor(ms / 1000), event: "message", topic, message: String(message) };
    let list = this.topics.get(topic);
    if (!list) {
      if (this.topics.size >= MAX_TOPICS) this.evictIdle();
      this.topics.set(topic, (list = []));
    }
    if (keep) for (const m of list) m.keep = false;      // only the newest kept message outlives the 12 hours
    list.push({ ...msg, ms, keep });
    if (list.length > PER_TOPIC) list.splice(0, list.length - PER_TOPIC);
    for (const fn of this.subs.get(topic) || []) {
      try { fn(msg); } catch { /* a closed stream */ }
    }
    if (!quiet && this.onPublish) this.onPublish(topic, msg);
    return msg;
  }

  // the newest message of a topic (what NOCTIS's "since=latest" asks for)
  latest(topic) {
    const list = this.topics.get(topic);
    return list && list.length ? strip(list[list.length - 1]) : null;
  }

  since(topic, since) {
    const list = this.topics.get(topic) || [];
    if (since === "latest") return list.length ? [strip(list[list.length - 1])] : [];
    if (since === "all" || since === undefined || since === null || since === "") return since === "all" ? list.map(strip) : [];
    // Recognise a cursor even after eviction, when a lookup alone cannot distinguish it from a timestamp.
    if (!MESSAGE_ID.test(since) && /^\d+$/.test(since)) return list.filter((m) => m.time >= +since).map(strip);
    const i = list.findIndex((m) => m.id === since);                   // a message id: the ones after it
    return i < 0 ? list.map(strip) : list.slice(i + 1).map(strip);
  }

  tidy() {
    const cut = Date.now() - KEEP_MS;
    for (const [t, list] of this.topics) {
      const keep = list.filter((m) => m.ms >= cut || m.keep);
      if (!keep.length && !(this.subs.get(t) || new Set()).size) this.topics.delete(t);
      else if (keep.length !== list.length) this.topics.set(t, keep);
    }
  }

  evictIdle() {
    for (const [t, list] of this.topics) {
      if ((this.subs.get(t) || new Set()).size) continue;
      if (list.some((m) => m.keep)) continue;
      this.topics.delete(t);
      if (this.topics.size < MAX_TOPICS) return;
    }
    const oldest = this.topics.keys().next().value;
    if (oldest !== undefined) this.topics.delete(oldest);
  }

  subscribe(topic, fn) {
    let s = this.subs.get(topic);
    if (!s) this.subs.set(topic, (s = new Set()));
    if (s.size >= MAX_SUBS_PER_TOPIC) return null;
    s.add(fn);
    return () => { s.delete(fn); if (!s.size) this.subs.delete(topic); };
  }

  // the HTTP side; returns null when the path isn't a relay path
  async handle(request, url) {
    const path = url.pathname.replace(/^\/+/, "");
    const [topic, kind] = path.split("/");
    if (!topic || !TOPIC_RE.test(topic)) return null;
    if ((request.method === "POST" || request.method === "PUT") && !kind) {
      const lenHeader = Number(request.headers.get("content-length") || 0);
      if (lenHeader > MAX_BODY) return json({ error: "message too large" }, 413);
      const body = await request.text();
      if (enc.encode(body).byteLength > MAX_BODY) return json({ error: "message too large" }, 413);
      return json(this.publish(topic, body));
    }
    if (request.method !== "GET" || (kind !== "json" && kind !== undefined)) return null;
    const since = url.searchParams.get("since");
    const poll = url.searchParams.get("poll") === "1" || url.searchParams.get("poll") === "true";
    const first = this.since(topic, since === null && !poll ? "" : since ?? "all");
    if (poll) {
      // ?wait=N (up to 25 s): nothing new yet, so hold the request open and answer the moment a message arrives. A device
      // that asks this way gets its commands in well under a second instead of at its next visit. Without wait= it
      // answers at once, as before.
      const wait = Math.min(25, Math.max(0, parseInt(url.searchParams.get("wait") || "0", 10) || 0));
      const boardPage = topic.endsWith("-in") && MESSAGE_ID.test(since);
      if (first.length || !wait || since === "latest" || since === "all") return lines(first, boardPage);
      const signal = request.signal;
      return new Promise((resolve) => {
        const finish = (messages) => {
          clearTimeout(timer);
          off();
          signal?.removeEventListener("abort", cancel);
          resolve(lines(messages));
        };
        const cancel = () => finish([]);
        const off = this.subscribe(topic, (m) => finish([strip(m)]));
        if (!off) return resolve(json({ error: "too many listeners" }, 429));
        const timer = setTimeout(cancel, wait * 1000);
        if (signal?.aborted) cancel();
        else signal?.addEventListener("abort", cancel, { once: true });
      });
    }

    // a stream: what is there, then new messages as they arrive, a keepalive every 30 s, closed after 5 minutes
    const { readable, writable } = new TransformStream();
    const w = writable.getWriter();
    let closed = false;
    const write = (obj) => { if (!closed) w.write(enc.encode(JSON.stringify(obj) + "\n")).catch(close); };
    const unsub = this.subscribe(topic, (m) => write(m));
    if (!unsub) {
      w.close().catch(() => {});
      return json({ error: "too many listeners" }, 429);
    }
    const ka = setInterval(() => write({ id: randomHex(6), time: Math.floor(Date.now() / 1000), event: "keepalive", topic }), KEEPALIVE_MS);
    const end = setTimeout(close, STREAM_MS);
    function close() {
      if (closed) return;
      closed = true;
      unsub();
      clearInterval(ka);
      clearTimeout(end);
      w.close().catch(() => {});
    }
    // Cancellation can happen while the stream is idle, long before the next attempted write.
    w.closed.catch(close);
    write({ id: randomHex(6), time: Math.floor(Date.now() / 1000), event: "open", topic });
    for (const m of first) write(m);
    return new Response(readable, { headers: { "content-type": "application/x-ndjson; charset=utf-8", "cache-control": "no-store" } });
  }
}

function strip(m) {
  return { id: m.id, time: m.time, event: m.event, topic: m.topic, message: m.message };
}

function lines(list, boardPage = false) {
  // Only the clock's cursor polls need paging. Return whole lines in order; the clock asks again
  // using the last ID it handled. A single sealed command fits (MAX_BODY bytes of base64 plus its envelope).
  let body = "";
  let bytes = 0;
  for (const [index, msg] of list.entries()) {
    if (boardPage && index >= BOARD_POLL_COUNT) break;
    const line = JSON.stringify(msg) + "\n";
    if (boardPage) {
      bytes += enc.encode(line).byteLength;
      if (body && bytes > BOARD_POLL_BYTES) break;
    }
    body += line;
  }
  return new Response(body,
    { headers: { "content-type": "application/x-ndjson; charset=utf-8", "cache-control": "no-store" } });
}

export function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json" } });
}
