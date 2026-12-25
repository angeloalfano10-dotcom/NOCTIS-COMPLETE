// A small stand-in for ntfy.sh, inside the bridge: the same URLs and message format the iPhone app, the Android app
// and NOCTIS already use (POST /<topic>, GET /<topic>/json?since=...&poll=1, streaming GET /<topic>/json).
// Messages live in memory for 12 hours (ntfy.sh keeps them 12 hours too); the bridge's own state is kept in storage.
import { randomHex, streamReadLimited } from "./crypto.js";
import { clientIp } from "./net.js";

export const TOPIC_RE = /^[A-Za-z0-9_-]{1,64}$/;
const KEEP_MS = 12 * 3600 * 1000;
const PER_TOPIC = 40;
const MAX_TOPICS = 500;
const MAX_SUBS_PER_TOPIC = 16;
const MAX_SUBS_PER_IP = 40;          // a school or a fair is one address for everybody in it
const MAX_POSTS_PER_IP_MIN = 120;
const MAX_POSTS_PER_TOPIC_MIN = 60;
const RATE_WINDOW_MS = 60 * 1000;
const MAX_BODY = 4096;
const MAX_HELD = 20 * 1024 * 1024;    // characters kept for everyone together (up to 2 bytes each; the object has 128 MB)
const CATCH_UP_MS = 60 * 1000;        // how far back a reader whose place is gone gets (the clock ignores older commands)
const MESSAGE_ID = /^[a-f0-9]{12}$/;  // randomHex(6), sometimes all digits
const BOARD_POLL_BYTES = 5000;        // night_transport.inc discards larger responses
const BOARD_POLL_COUNT = 4;
const STREAM_MS = 5 * 60 * 1000;     // a stream closes after 5 minutes; clients open it again
const KEEPALIVE_MS = 30 * 1000;
const enc = new TextEncoder();

export class Relay {
  constructor({ maxTopics = MAX_TOPICS, maxPostsPerIp = MAX_POSTS_PER_IP_MIN, maxPostsPerTopic = MAX_POSTS_PER_TOPIC_MIN, maxSubsPerIp = MAX_SUBS_PER_IP, maxHeld = MAX_HELD } = {}) {
    this.maxTopics = maxTopics;
    this.maxPostsPerIp = maxPostsPerIp;
    this.maxPostsPerTopic = maxPostsPerTopic;
    this.maxSubsPerIp = maxSubsPerIp;
    this.maxHeld = maxHeld;
    this.held = 0;                   // characters in all stored messages
    this.topics = new Map();         // topic -> [{id, time, ms, event, topic, message}]
    this.lastUsed = new Map();       // topic -> last activity timestamp (ms)
    this.subs = new Map();           // topic -> Set(fn(msg))
    this.ipSubs = new Map();         // ip -> count of active SSE streams
    this.ipPosts = new Map();        // ip -> [timestamps]
    this.topicPosts = new Map();     // topic -> [timestamps]
    this.protectedTopics = new Set();// authenticated board / calendar / phone topics immune to eviction
    this.onPublish = null;           // (topic, msg) => void, for the bridge's own topics
    this.allowPost = null;           // optional (topic, ip) => boolean
    this.authorizeRead = null;       // optional (topic, request, url) => Promise<boolean>|boolean
  }

  protect(topic) {
    if (topic) this.protectedTopics.add(topic);
  }

  unprotect(topic) {
    this.protectedTopics.delete(topic);
  }

  _checkWindow(map, key, limit, now = Date.now()) {
    const cut = now - RATE_WINDOW_MS;
    const list = (map.get(key) || []).filter((t) => t > cut);
    if (list.length >= limit) {
      map.set(key, list);
      return false;
    }
    list.push(now);
    map.set(key, list);
    if (map.size > 2000) {
      for (const [k, v] of map) {
        if (!v.some((t) => t > cut)) map.delete(k);
      }
    }
    return true;
  }

  touch(topic, ms = Date.now()) {
    this.lastUsed.set(topic, ms);
  }

  publish(topic, message, { quiet = false, keep = false, boardWall } = {}) {
    const ms = Date.now();
    const msg = { id: randomHex(6), time: boardWall ?? Math.floor(ms / 1000), event: "message", topic, message: String(message) };
    let list = this.topics.get(topic);
    if (!list) {
      if (this.topics.size >= this.maxTopics) this.evictIdle();
      this.topics.set(topic, (list = []));
    }
    this.touch(topic, ms);
    if (keep) for (const m of list) m.keep = false;      // only the newest kept message outlives the 12 hours
    list.push({ ...msg, ms, keep });
    this.held += msg.message.length;
    if (list.length > PER_TOPIC) for (const m of list.splice(0, list.length - PER_TOPIC)) this.held -= m.message.length;
    while (this.held > this.maxHeld && this.dropIdlest(topic)) { /* the least used go first */ }
    for (const fn of this.subs.get(topic) || []) {
      try { fn(msg); } catch { /* a closed stream */ }
    }
    if (!quiet && this.onPublish) this.onPublish(topic, msg);
    return msg;
  }

  // the newest message of a topic (what NOCTIS's "since=latest" asks for)
  latest(topic) {
    const list = this.topics.get(topic);
    if (list) this.touch(topic);
    return list && list.length ? strip(list[list.length - 1]) : null;
  }

  since(topic, since) {
    const list = this.topics.get(topic) || [];
    if (list.length) this.touch(topic);
    if (since === "latest") return list.length ? [strip(list[list.length - 1])] : [];
    if (since === "all" || since === undefined || since === null || since === "") return since === "all" ? list.map(strip) : [];
    // Recognise a cursor even after eviction, when a lookup alone cannot distinguish it from a timestamp.
    if (!MESSAGE_ID.test(since) && /^\d+$/.test(since)) return list.filter((m) => m.time >= +since).map(strip);
    const i = list.findIndex((m) => m.id === since);                   // a message id: the ones after it
    // Its place is gone (the bridge restarted, or half a day passed). Answering "nothing" for ever would leave the clock
    // deaf until its next restart, because it only moves on when it gets a message; the whole history would repeat old
    // commands. So: what came in during the last minute.
    const after = i < 0 ? list : list.slice(i + 1);
    // A clock ("-in") drops anything older than a minute and takes four messages a poll, so after a Wi-Fi drop a backlog
    // would keep the newest command from it for minutes.
    if (i < 0 || topic.endsWith("-in")) return after.filter((m) => m.ms > Date.now() - CATCH_UP_MS).map(strip);
    return after.map(strip);
  }

  tidy() {
    const cut = Date.now() - KEEP_MS;
    for (const [t, list] of this.topics) {
      const keep = list.filter((m) => m.ms >= cut || m.keep);
      for (const m of list) if (m.ms < cut && !m.keep) this.held -= m.message.length;
      if (!keep.length && !(this.subs.get(t) || new Set()).size) {
        this.topics.delete(t);
        this.lastUsed.delete(t);
      } else if (keep.length !== list.length) {
        this.topics.set(t, keep);
      }
    }
  }

  evictIdle() {
    this.tidy();
    if (this.topics.size < this.maxTopics) return;
    this.dropIdlest();
  }

  // Drops one topic nobody protects; false when there is none left.
  dropIdlest(except) {
    // Evict least-recently-used idle non-kept, non-protected topics first; never evict protected active topics unless forced.
    const pick = (allowKept, allowSubscribed, allowProtected = false) => {
      let best = null, bestAt = Infinity;
      for (const [t, list] of this.topics) {
        if (t === except || (!allowProtected && this.protectedTopics.has(t))) continue;
        if (!allowSubscribed && (this.subs.get(t) || new Set()).size) continue;
        if (!allowKept && list.some((m) => m.keep)) continue;
        const at = this.lastUsed.get(t) ?? 0;
        if (at < bestAt) { best = t; bestAt = at; }
      }
      return best;
    };
    const victim = pick(false, false, false) ?? pick(true, false, false) ?? pick(true, true, false);
    if (victim === null) return false;
    for (const m of this.topics.get(victim)) this.held -= m.message.length;
    this.topics.delete(victim);
    this.lastUsed.delete(victim);
    return true;
  }

  stats() {
    let subscribers = 0;
    for (const s of this.subs.values()) subscribers += s.size;
    return { topics: this.topics.size, limit: this.maxTopics, subscribers };
  }

  subscribe(topic, fn) {
    let s = this.subs.get(topic);
    if (!s) this.subs.set(topic, (s = new Set()));
    if (s.size >= MAX_SUBS_PER_TOPIC) return null;
    s.add(fn);
    this.touch(topic);
    return () => { s.delete(fn); if (!s.size) this.subs.delete(topic); };
  }

  // the HTTP side; returns null when the path isn't a relay path
  async handle(request, url) {
    const path = url.pathname.replace(/^\/+/, "");
    const parts = path.split("/");
    if (parts.length > 2) return null;
    const [topic, kind] = parts;
    if (!topic || !TOPIC_RE.test(topic)) return null;
    if (kind !== undefined && kind !== "json") return null;
    const ip = clientIp(request);
    // Linked phones and clocks are known by their secret topic: they are not held back by who else shares their Wi-Fi.
    const known = this.protectedTopics.has(topic);
    if ((request.method === "POST" || request.method === "PUT") && kind === undefined) {
      if ((!known && !this._checkWindow(this.ipPosts, ip, this.maxPostsPerIp)) || !this._checkWindow(this.topicPosts, topic, this.maxPostsPerTopic)) {
        return json({ error: "rate limit exceeded" }, 429);
      }
      if (this.allowPost && !this.allowPost(topic, ip)) return json({ error: "rate limit exceeded" }, 429);
      let raw;
      try { raw = await streamReadLimited(request, MAX_BODY); }
      catch (e) { return json({ error: e.status === 413 ? "message too large" : "invalid body" }, e.status || 400); }
      const body = new TextDecoder().decode(raw);
      return json(this.publish(topic, body));
    }
    if (request.method !== "GET" || (kind !== "json" && kind !== undefined)) return null;
    if (this.authorizeRead && !(await this.authorizeRead(topic, request, url))) {
      return json({ error: "unauthorized" }, 401);
    }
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
    const curIpSubs = this.ipSubs.get(ip) || 0;
    if (!known && curIpSubs >= this.maxSubsPerIp) return json({ error: "too many listeners" }, 429);
    const { readable, writable } = new TransformStream();
    const w = writable.getWriter();
    let closed = false;
    const write = (obj) => { if (!closed) w.write(enc.encode(JSON.stringify(obj) + "\n")).catch(close); };
    const unsub = this.subscribe(topic, (m) => write(m));
    if (!unsub) {
      w.close().catch(() => {});
      return json({ error: "too many listeners" }, 429);
    }
    this.ipSubs.set(ip, curIpSubs + 1);
    const ka = setInterval(() => write({ id: randomHex(6), time: Math.floor(Date.now() / 1000), event: "keepalive", topic }), KEEPALIVE_MS);
    const end = setTimeout(close, STREAM_MS);
    const ipSubs = this.ipSubs;
    function close() {
      if (closed) return;
      closed = true;
      unsub();
      const left = (ipSubs.get(ip) || 1) - 1;
      if (left <= 0) ipSubs.delete(ip); else ipSubs.set(ip, left);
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
