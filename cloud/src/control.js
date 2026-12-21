import { wallSeconds } from "./time.js";

export function releaseFor(env, board) {
  let r;
  try { r = JSON.parse(env?.NOCTIS_RELEASE || "null"); } catch { return null; }
  if (!r || r.board !== board || !/^[a-f0-9]{64}$/.test(r.hash) ||
      !Number.isInteger(r.size) || r.size < 65536 || r.size > 0x3f0000 ||
      !/^https:\/\/[a-zA-Z0-9.-]+\/[a-zA-Z0-9_./-]+\.nox$/.test(r.url) || r.url.length > 384 ||
      typeof r.version !== "string" || !r.version.length || r.version.length > 48) return null;
  return {hash:r.hash, url:r.url, size:r.size, version:r.version, notes:String(r.notes || "").slice(0,240)};
}

export function controlCommand({ key, value, revision, id, at, text, hash }, zone, release) {
  if (key === "update") {
    if (!release || hash !== release.hash) throw new Error("Refresh the available release.");
    return {key, value:1, hash, size:release.size, url:release.url};
  }
  if (["note","chat","recap"].includes(key)) {
    if (typeof text !== "string" || new TextEncoder().encode(text).length > (key === "chat" ? 1200 : 72) ||
        text.includes("\0") || (key !== "chat" && /[\r\n]/.test(text))) throw new Error("Shorten this message.");
    if (key !== "note") return {key, value:1, text};
    if (text && (!Number.isInteger(at) || at < Date.now()/1000-20 || at > Date.now()/1000 + 31*86400))
      throw new Error("Choose a time in the next 31 days.");
    return {key, value:1, text, at:text ? wallSeconds(zone,at*1000) : 0};
  }
  const limits = new Map([["volume", [0, 100]], ["brightness", [5, 100]], ["display", [0, 2]],
    ["style",[0,5]], ["briefing",[0,5]], ["mute",[1,1]], ["birthday",[0,1231]], ["occasion",[0,20991231]], ["hop", [1, 1]], ["exception", [-1, 1439]]]);
  const range = limits.get(key);
  if (!range || !Number.isInteger(value) || value < range[0] || value > range[1])
    throw new Error("Check the selected control.");
  if (key !== "exception") return { key, value };
  if (value === 0) return { key, value: 0 };
  if (!Number.isInteger(revision) || revision < 0 || !Number.isInteger(at) || at <= Date.now() / 1000 ||
      at > Date.now() / 1000 + 15 * 86400 || typeof id !== "string" || !/^[a-zA-Z0-9_-]{1,32}$/.test(id))
    throw new Error("Refresh the next alarm.");
  return { key, value, rev: revision, id, at: wallSeconds(zone, at * 1000) };
}
