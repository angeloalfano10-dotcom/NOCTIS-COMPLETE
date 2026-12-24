import { bedOf } from "./beds.js";

// The device owns update eligibility, signature checks, scheduling, trial and rollback.
// The phone can ask about software, not supply a download location, grant or image.
const actions = new Set(["fwcheck", "fwinstall", "fwcancel", "fwauto"]);
export const isFirmwareOp = op => actions.has(op);

const version = v => typeof v === "string" && /^[A-Za-z0-9][A-Za-z0-9._+-]{0,15}$/.test(v);

export function firmwareArgs(op, args = {}) {
  if (!isFirmwareOp(op) || !args || typeof args !== "object" || Array.isArray(args))
    throw new Error("Invalid software request.");
  const keys = Object.keys(args);
  if (!keys.length && (op === "fwcheck" || op === "fwcancel")) return {};
  if (keys.length === 1 && keys[0] === "v" && (op === "fwinstall" || op === "fwcancel") && version(args.v))
    return { v: args.v };
  if (keys.length === 1 && keys[0] === "on" && op === "fwauto" && [true, false, 0, 1].includes(args.on))
    return { on: args.on };
  throw new Error("Refresh Software and try again.");
}

export function readFirmware(reply) {
  const fw = reply?.fw;
  // Pass through fields, including future ones; never promote a release or build ID
  // into proof of installation. Old boards simply omit the capability.
  if (reply?.boardOffline || reply?.error || !fw || Array.isArray(fw) || !version(fw.v)
      || typeof fw.state !== "string" || !fw.state) return undefined;
  return fw;
}

export function requireFirmwareReply(reply) {
  if (typeof reply?.error === "string" && reply.error) throw new Error(reply.error.slice(0, 200));
  if (!readFirmware(reply) || !Number.isInteger(reply.rev) || !Array.isArray(reply.rows))
    throw new Error("NOCTIS did not confirm the software request. Refresh Software before retrying.");
}

// This must run inside the authenticated phone channel. Use the existing board
// command path (owner check, request claim, sealed exchange and matching sequence).
export async function firmwareRequest(bridge, board, owner, channel, rid, op, args) {
  if (!owner || !bedOf(bridge, board.name))
    throw new Error("Only this NOCTIS's linked owner can update it.");
  if (!isFirmwareOp(op)) throw new Error("Invalid software request.");
  const result = await bridge.bedRequest(owner, channel, rid, op, args, board.timezone, board.name);
  if (!readFirmware(result)) throw new Error("Refresh Software to check NOCTIS.");
  bridge.snap.set(board.name, [Date.now(), result]);
  // A prior app snapshot must not replace the board's fresh answer.
  const state = { ...(await bridge.appState(board)), ...result };
  delete state.boardOffline; // This response came directly from the requested clock.
  return state;
}
