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
  const u = new Uint8Array(h.length / 2);
  for (let i = 0; i < u.length; i++) u[i] = parseInt(h.substr(i * 2, 2), 16);
  return u;
}

export async function sha256hex(text) {
  return hex(await crypto.subtle.digest("SHA-256", enc.encode(text)));
}

async function hmac(key, data) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, data));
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

// Constant-time string comparison via SHA-256 digests (safe for bearer tokens).
export async function safeEqual(a, b) {
  const ha = await crypto.subtle.digest("SHA-256", enc.encode(String(a)));
  const hb = await crypto.subtle.digest("SHA-256", enc.encode(String(b)));
  const ua = new Uint8Array(ha), ub = new Uint8Array(hb);
  let diff = 0;
  for (let i = 0; i < ua.length; i++) diff |= ua[i] ^ ub[i];
  return diff === 0;
}
