// The same sealing as server/noctis_bridge.py, the iPhone/Android apps and the board (night_transport.inc):
// ECDH P-256 -> HKDF-SHA256 -> AES-256-GCM, a box is base64(iv12 | ciphertext | tag16), the topic is the associated data.
const enc = new TextEncoder();
const dec = new TextDecoder();

export function b64(bytes) {
  const u = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let s = "";
  for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode(...u.subarray(i, i + 0x8000));
  return btoa(s);
}

export function unb64(text) {
  const s = atob(String(text));
  const u = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) u[i] = s.charCodeAt(i);
  return u;
}

export const hex = (bytes) => [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, "0")).join("");
export function unhex(h) {
  if (typeof h !== "string" || h.length % 2 !== 0 || !/^[0-9a-fA-F]*$/.test(h)) {
    throw new Error("Invalid hex string.");
  }
  const u = new Uint8Array(h.length / 2);
  for (let i = 0; i < u.length; i++) u[i] = parseInt(h.slice(i * 2, i * 2 + 2), 16);
  return u;
}

export async function sha256hex(text) {
  return hex(await crypto.subtle.digest("SHA-256", enc.encode(text)));
}

export async function hmac(key, data) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, data));
}

export async function hmacHex(rawKey, text) {
  const data = typeof text === "string" ? enc.encode(text) : text;
  return hex(await hmac(rawKey, data));
}

// HKDF with one 32-byte block, exactly like the Python bridge's hkdf()
export async function hkdf(ikm, salt, info) {
  const prk = await hmac(salt, ikm);
  const t = new Uint8Array(info.length + 1);
  t.set(info);
  t[info.length] = 1;
  return hmac(prk, t);
}

const aesKeys = new Map();
async function aes(raw) {
  const id = b64(raw);
  let k = aesKeys.get(id);
  if (!k) {
    k = await crypto.subtle.importKey("raw", raw, "AES-GCM", false, ["encrypt", "decrypt"]);
    if (aesKeys.size > 64) aesKeys.clear();
    aesKeys.set(id, k);
  }
  return k;
}

export async function seal(rawKey, text, aad) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: enc.encode(aad) },
    await aes(rawKey), enc.encode(text)));
  const out = new Uint8Array(12 + ct.length);
  out.set(iv);
  out.set(ct, 12);
  return b64(out);
}

export async function unseal(rawKey, box, aad) {
  try {
    const raw = unb64(box);
    if (raw.length < 28) return null;
    const pt = await crypto.subtle.decrypt({ name: "AES-GCM", iv: raw.subarray(0, 12), additionalData: enc.encode(aad) },
      await aes(rawKey), raw.subarray(12));
    return dec.decode(pt);
  } catch {
    return null;
  }
}

// The bridge's side of pairing: its own fresh key, the shared channel key, and its public key (SPKI DER, base64)
export async function pairKey(peerSpkiB64, nonce, privatePkcs8 = null) {
  const peer = await crypto.subtle.importKey("spki", unb64(peerSpkiB64), { name: "ECDH", namedCurve: "P-256" }, false, []);
  let mine;
  if (privatePkcs8) {
    mine = { privateKey: await crypto.subtle.importKey("pkcs8", privatePkcs8, { name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]) };
    const jwk = await crypto.subtle.exportKey("jwk", mine.privateKey);
    delete jwk.d;
    jwk.key_ops = [];
    mine.publicKey = await crypto.subtle.importKey("jwk", jwk, { name: "ECDH", namedCurve: "P-256" }, true, []);
  } else {
    mine = await crypto.subtle.generateKey({ name: "ECDH", namedCurve: "P-256" }, true, ["deriveBits"]);
  }
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: peer }, mine.privateKey, 256));
  const key = await hkdf(shared, enc.encode("noctis-app-v1:" + nonce), enc.encode("noctis channel key"));
  const pub = b64(await crypto.subtle.exportKey("spki", mine.publicKey));
  return { key, pub, shared };
}

export function randomHex(n) {
  return hex(crypto.getRandomValues(new Uint8Array(n)));
}

// Rejection-sampled 6-digit pairing code (eliminates modulo bias on 2^32).
export function randomSixDigitCode() {
  const limit = Math.floor(0x100000000 / 1000000) * 1000000;
  const buf = new Uint32Array(1);
  let n;
  do {
    crypto.getRandomValues(buf);
    n = buf[0];
  } while (n >= limit);
  return String(n % 1000000).padStart(6, "0");
}

// Read a Request body up to maxBytes actual streamed bytes (never trusts Content-Length alone).
export async function streamReadLimited(request, maxBytes) {
  const lenHeader = Number(request.headers.get("content-length") || 0);
  if (Number.isFinite(lenHeader) && lenHeader > maxBytes) {
    const e = new Error("Payload too large");
    e.status = 413;
    throw e;
  }
  if (!request.body || typeof request.body.getReader !== "function") {
    const buf = new Uint8Array(await request.arrayBuffer());
    if (buf.byteLength > maxBytes) {
      const e = new Error("Payload too large");
      e.status = 413;
      throw e;
    }
    return buf;
  }
  const reader = request.body.getReader();
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      const chunk = value instanceof Uint8Array ? value : new Uint8Array(value);
      total += chunk.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        const e = new Error("Payload too large");
        e.status = 413;
        throw e;
      }
      chunks.push(chunk);
    }
  } finally {
    try { reader.releaseLock(); } catch { /* ignored */ }
  }
  const out = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) { out.set(c, off); off += c.byteLength; }
  return out;
}

export function isEncryptedEnvelope(val) {
  return !!(val && typeof val === "object" && !Array.isArray(val) && val.__enc === "aes-256-gcm-v1" && typeof val.box === "string");
}

let warnedMissingStorageKey = false;
function resolveStorageKey(env) {
  const raw = String(env?.STORAGE_ENCRYPTION_KEY || "").trim();
  if (!raw) return null;
  if (/^[0-9a-fA-F]{64}$/.test(raw)) return unhex(raw);
  try {
    const decoded = unb64(raw);
    if (decoded.byteLength === 32) return decoded;
  } catch { /* fall through */ }
  throw new Error("STORAGE_ENCRYPTION_KEY must be a 32-byte hex or base64 key.");
}

export async function encryptAtRest(env, value, aad = "storage") {
  const key = resolveStorageKey(env);
  if (!key) {
    if (!warnedMissingStorageKey) {
      warnedMissingStorageKey = true;
      console.warn("STORAGE_ENCRYPTION_KEY is not set; storing secrets unencrypted (configure in production).");
    }
    return value;
  }
  return { __enc: "aes-256-gcm-v1", box: await seal(key, JSON.stringify(value), aad) };
}

export async function decryptAtRest(env, value, aad = "storage") {
  if (!isEncryptedEnvelope(value)) return value;
  const key = resolveStorageKey(env);
  if (!key) throw new Error("STORAGE_ENCRYPTION_KEY is required to decrypt stored secrets.");
  const plain = await unseal(key, value.box, aad);
  if (plain === null) throw new Error("Failed to decrypt stored secret.");
  return JSON.parse(plain);
}

// Wrap a DO storage object so sensitive keys (google:*, bedside, app_state) are envelope-encrypted at rest.
export function createEncryptedStore(store, env) {
  if (!store) return store;
  const isSensitive = (k) => k === "bedside" || k === "app_state" || String(k).startsWith("google:");
  return {
    async get(k, opts) {
      if (Array.isArray(k)) {
        const out = new Map();
        const got = await store.get(k, opts);
        for (const [key, val] of got) out.set(key, isSensitive(key) ? await decryptAtRest(env, val, key) : val);
        return out;
      }
      const val = await store.get(k, opts);
      return isSensitive(k) && val !== undefined ? decryptAtRest(env, val, k) : val;
    },
    async put(k, v, opts) {
      if (k && typeof k === "object" && !Array.isArray(k)) {
        const next = {};
        for (const [key, val] of Object.entries(k)) next[key] = isSensitive(key) ? await encryptAtRest(env, val, key) : val;
        return store.put(next, opts);
      }
      return store.put(k, isSensitive(k) ? await encryptAtRest(env, v, k) : v, opts);
    },
    delete: (...args) => store.delete(...args),
    list: store.list ? (...args) => store.list(...args) : undefined,
    getAlarm: store.getAlarm ? (...args) => store.getAlarm(...args) : undefined,
    setAlarm: store.setAlarm ? (...args) => store.setAlarm(...args) : undefined,
  };
}

// Constant-time string comparison via SHA-256 digests (safe for bearer tokens).
export async function safeEqual(a, b) {
  const ha = await crypto.subtle.digest("SHA-256", enc.encode(String(a)));
  const hb = await crypto.subtle.digest("SHA-256", enc.encode(String(b)));
  const ua = new Uint8Array(ha), ub = new Uint8Array(hb);
  let diff = 0;
  for (let i = 0; i < ua.length; i++) diff |= ua[i] ^ ub[i];
  return diff === 0;
}
