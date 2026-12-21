// Upload a verified and ECDSA P-256 (SHA-256, IEEE P1363) signed NOCTIS 4B fleet firmware binary to the Cloudflare OTA server.
// Usage:
//   RELEASE_TOKEN=... NOCTIS_OTA_SIGNING_KEY=... node firmware/tools/ota/push_cloud.mjs <xiaozhi.bin> "Release notes"
// Optional:
//   NOCTIS_OTA_KEY_PASSPHRASE=... (if the PEM private key is encrypted)
//   OTA_BOARD=noctis-esp32s3 OTA_CHANNEL=stable OTA_MIN_VERSION=0.0.0 OTA_ROLLOUT=100 OTA_PAUSE=0
// Dev bypass (NOT for production): add --allow-unsigned-dev
import crypto from "node:crypto";
import fs from "node:fs";
import { inspectImage } from "../../../cloud/src/fleet.js";

const FORMAT = 1;
const rawArgs = process.argv.slice(2);
const allowUnsignedDev = rawArgs.includes("--allow-unsigned-dev");
const args = rawArgs.filter((a) => a !== "--allow-unsigned-dev");

const [binPath, ...noteParts] = args;
const rawNotes = noteParts.join(" ").replace(/[\r\n]+/g, " ").trim() || "NOCTIS OS update";
const notes = rawNotes.slice(0, 240);
const token = String(process.env.RELEASE_TOKEN || "").trim();
const base = (process.env.FLEET_BASE || "https://noctis-bridge.noctis-bridge.workers.dev").replace(/\/+$/, "");
const board = String(process.env.OTA_BOARD || "noctis-esp32s3").trim();
const channel = String(process.env.OTA_CHANNEL || "stable").trim();
const min_version = String(process.env.OTA_MIN_VERSION || "0.0.0").trim();
const rollout = Number.isFinite(Number(process.env.OTA_ROLLOUT)) ? Math.max(0, Math.min(100, Math.floor(Number(process.env.OTA_ROLLOUT)))) : 100;
const pause = String(process.env.OTA_PAUSE || "").toLowerCase() === "true" || process.env.OTA_PAUSE === "1";

if (!binPath || !token) {
  console.error("Usage: RELEASE_TOKEN=... NOCTIS_OTA_SIGNING_KEY=... node firmware/tools/ota/push_cloud.mjs <xiaozhi.bin> \"Release notes\" [--allow-unsigned-dev]");
  process.exit(1);
}

const bytes = new Uint8Array(fs.readFileSync(binPath));
const info = await inspectImage(bytes);
const sha256 = crypto.createHash("sha256").update(bytes).digest("hex");
const size = bytes.byteLength;
const version = String(info.version || "");
const url = `${base}/ota/noctis-${version}.bin`;
console.log("Verified fleet image:", { ...info, sha256, size });

// Canonical signed message (matches noctis_ota_verify.c:156 and noctis_ota.py:33-34 byte-for-byte):
// NOCTIS-OTA-1\n<board>\n<channel>\n<version>\n<min_version>\n<size>\n<sha256>\n<notes>\n<url>\n<rollout>\n<pause>\n
const canonical = `NOCTIS-OTA-${FORMAT}\n${board}\n${channel}\n${version}\n${min_version}\n${size}\n${sha256}\n${notes}\n${url}\n${rollout}\n${pause ? 1 : 0}\n`;

let keyInput = String(process.env.NOCTIS_OTA_SIGNING_KEY || "").trim();
if (keyInput && !keyInput.includes("BEGIN ") && fs.existsSync(keyInput)) {
  keyInput = fs.readFileSync(keyInput, "utf8");
}
const passphrase = process.env.NOCTIS_OTA_KEY_PASSPHRASE || undefined;

let signature = "";
if (!keyInput) {
  if (!allowUnsignedDev) {
    console.error("ERROR: NOCTIS_OTA_SIGNING_KEY (ECDSA P-256 PEM) is required to sign OTA releases. Refusing to upload unsigned binary (pass --allow-unsigned-dev only for isolated dev testing).");
    process.exit(1);
  }
  console.warn("WARNING: --allow-unsigned-dev set; uploading UNSIGNED development binary.");
} else {
  const privKey = crypto.createPrivateKey({
    key: keyInput,
    format: "pem",
    ...(passphrase ? { passphrase } : {}),
  });
  const curve = privKey.asymmetricKeyDetails?.namedCurve;
  if (privKey.asymmetricKeyType !== "ec" || (curve !== "prime256v1" && curve !== "secp256r1")) {
    console.error(`ERROR: NOCTIS_OTA_SIGNING_KEY must be an ECDSA P-256 (prime256v1/secp256r1) private key (got ${privKey.asymmetricKeyType}${curve ? ` / ${curve}` : ""}).`);
    process.exit(1);
  }
  signature = crypto.sign("sha256", Buffer.from(canonical, "utf8"), {
    key: privKey,
    dsaEncoding: "ieee-p1363",
  }).toString("base64");
}

const manifest = {
  format: FORMAT,
  board,
  channel,
  version,
  min_version,
  size,
  sha256,
  notes,
  url,
  rollout,
  pause,
  ...(signature ? { signature } : {}),
};

const headers = {
  Authorization: `Bearer ${token}`,
  "X-Release-Notes": encodeURIComponent(notes),
  "X-Manifest-Url": url,
  "X-Ota-Manifest": Buffer.from(JSON.stringify(manifest), "utf8").toString("base64"),
  "X-Ota-Sha256": sha256,
  "X-Ota-Size": String(size),
  "X-Ota-Rollout": String(rollout),
  "X-Ota-Pause": pause ? "1" : "0",
  "Content-Type": "application/octet-stream",
  "User-Agent": "noctis-ota-uploader/3.0",
};
if (signature) {
  headers["X-Ota-Signature"] = signature;
  headers["X-Release-Signature"] = signature;
  headers["X-Ota-Sig-Alg"] = "ecdsa-p256-sha256";
} else if (allowUnsignedDev) {
  headers["X-Ota-Unsigned-Dev"] = "1";
}

const res = await fetch(`${base}/admin/releases/upload`, {
  method: "POST",
  headers,
  body: bytes,
});
const text = await res.text();
if (!res.ok) {
  console.error(`Upload failed (${res.status}):`, text);
  process.exit(1);
}
console.log("Uploaded OK:", text);
