// Upload a verified NOCTIS 4B fleet firmware binary directly to the Cloudflare OTA server.
// Usage: RELEASE_TOKEN=... node firmware/tools/ota/push_cloud.mjs <path-to-xiaozhi.bin> "Release notes"
import fs from "node:fs";
import { inspectImage } from "../../../cloud/src/fleet.js";

const [binPath, ...noteParts] = process.argv.slice(2);
const notes = noteParts.join(" ").trim() || "NOCTIS OS update";
const token = String(process.env.RELEASE_TOKEN || "").trim();
const base = (process.env.FLEET_BASE || "https://noctis-bridge.noctis-bridge.workers.dev").replace(/\/+$/, "");

if (!binPath || !token) {
  console.error("Usage: RELEASE_TOKEN=... node firmware/tools/ota/push_cloud.mjs <xiaozhi.bin> \"Release notes\"");
  process.exit(1);
}

const bytes = new Uint8Array(fs.readFileSync(binPath));
const info = await inspectImage(bytes);
console.log("Verified fleet image:", info);

const res = await fetch(`${base}/admin/releases/upload`, {
  method: "POST",
  headers: {
    Authorization: `Bearer ${token}`,
    "X-Release-Notes": encodeURIComponent(notes.slice(0, 240)),
    "Content-Type": "application/octet-stream",
    "User-Agent": "noctis-ota-uploader/1.0",
  },
  body: bytes,
});
const text = await res.text();
if (!res.ok) {
  console.error(`Upload failed (${res.status}):`, text);
  process.exit(1);
}
console.log("Uploaded OK:", text);
