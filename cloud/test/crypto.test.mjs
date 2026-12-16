// Checks the Worker's crypto against the test vectors the Python bridge made (companion/ios/test-vectors.json),
// and its time-zone maths against known answers. Run: node test/crypto.test.mjs
import { readFileSync } from "node:fs";
import { b64, unb64, unhex, hex, hkdf, unseal, seal, sha256hex } from "../src/crypto.js";
import * as T from "../src/time.js";

const v = JSON.parse(readFileSync(new URL("../../companion/ios/test-vectors.json", import.meta.url)));
let fails = 0;
const check = (name, ok) => { console.log((ok ? "PASS " : "FAIL ") + name); if (!ok) fails++; };
const enc = new TextEncoder();
const b64url = (u) => b64(u).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");

// pair topic
check("pair topic", "noctis-pair-" + (await sha256hex("noctis-pair-v1:" + v.pair_topic.code)).slice(0, 24) === v.pair_topic.topic);

// ECDH: the bridge's private key (raw scalar) with the app's public key
const spki = unb64(v.bridge_public_key_spki_der_base64);
const pt = spki.subarray(spki.length - 64);
const priv = await crypto.subtle.importKey("jwk", { kty: "EC", crv: "P-256", d: b64url(unhex(v.bridge_private_key_raw_hex)),
  x: b64url(pt.subarray(0, 32)), y: b64url(pt.subarray(32)) }, { name: "ECDH", namedCurve: "P-256" }, false, ["deriveBits"]);
const appPub = await crypto.subtle.importKey("spki", unb64(v.app_public_key_spki_der_base64), { name: "ECDH", namedCurve: "P-256" }, false, []);
const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: "ECDH", public: appPub }, priv, 256));
check("ecdh shared secret", hex(shared) === v.ecdh_shared_secret_hex);
const key = await hkdf(shared, enc.encode("noctis-app-v1:" + v.nonce), enc.encode("noctis channel key"));
check("channel key", hex(key) === v.channel_key_hex);

// the Python-made boxes open here
const boxes = ["pair_reply_box", "request_box", "reply_box"].map((k) => v[k]);
for (const [i, b] of boxes.entries()) {
  const box = typeof b === "object" ? b : { box: b };
  const opened = await unseal(key, box.box_base64 ?? box.box, box.aad ?? box.topic ?? "");
  check(`python box ${i} opens (${box.aad ?? box.topic})`, opened !== null && (box.plaintext === undefined || opened === box.plaintext));
}
// and ours open with the same key, wrong topic refused
const mine = await seal(key, "hello", "topic-a");
check("own box opens", (await unseal(key, mine, "topic-a")) === "hello");
check("wrong topic refused", (await unseal(key, mine, "topic-b")) === null);

// time zones
const tz = "Europe/Chisinau";
const t0 = Date.UTC(2026, 11, 13, 11, 5, 0);          // 13:05 in Chisinau (UTC+2)
check("nowText", T.nowText(tz, t0) === "Sunday 13 December 2026, 13:05");
check("wallSeconds", T.wallSeconds(tz, t0) === Date.UTC(2026, 11, 13, 13, 5, 0) / 1000);
check("utcFromWall", T.utcFromWall(Date.UTC(2026, 11, 13, 13, 5, 0) / 1000, tz) === t0 / 1000);
check("midnight winter", T.midnightIso({ y: 2026, m: 12, d: 13 }, tz) === "2026-12-13T00:00:00+02:00");
check("midnight summer", T.midnightIso({ y: 2026, m: 7, d: 1 }, tz) === "2026-07-01T00:00:00+03:00");
check("sayTime", T.sayTime({ dateTime: "2026-12-13T16:30:00Z" }, tz) === "Sun 13 Dec 18:30");
check("sayTime all day", T.sayTime({ date: "2026-12-14" }, tz) === "Mon 14 Dec (all day)");
check("localIso", T.localIso({ dateTime: "2026-12-13T18:30:00+02:00" }, tz) === "2026-12-13 18:30");
check("wallTime offset dropped", T.isoWall(T.wallTime("2026-10-25T18:30:00+03:00")) === "2026-10-25T18:30:00");
check("dst gap day", T.utcFromWall(Date.UTC(2026, 2, 29, 12, 0, 0) / 1000, tz) === Date.UTC(2026, 2, 29, 9, 0, 0) / 1000);
console.log(fails ? `${fails} FAILED` : "ALL PASS");
process.exit(fails ? 1 : 0);
