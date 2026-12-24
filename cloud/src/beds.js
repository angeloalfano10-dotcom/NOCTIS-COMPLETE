// One clock's private line: { board, topic, key, owner }. The first clock lives in storage as "bedside" (seeded once from
// SEED_BEDSIDE). Every other clock comes from the NOCTIS_FLEET secret, matched to BOARDS_JSON by name, with its owner
// phone kept in storage under "bed_owners". A phone only ever reaches the clock it was linked to.
export function bedOf(bridge, name) {
  if (!name) return null;
  if (bridge.bedside && bridge.bedside.board === name) return bridge.bedside;
  return bridge.beds?.get(name) || null;
}

export function allBeds(bridge) {
  const extra = [...(bridge.beds?.values() || [])].filter((b) => b.board !== bridge.bedside?.board);
  return bridge.bedside ? [bridge.bedside, ...extra] : extra;
}

// What is going on with one clock right now (its queue, the reply it owes, what it last reported). The first clock keeps
// this on the bridge itself; the others have their own, so a slow clock never makes another person wait.
export function lineOf(bridge, bed) {
  if (!bed || bed === bridge.bedside) return bridge;
  const lines = (bridge.bedLines = bridge.bedLines || new Map());
  if (!lines.has(bed.board)) lines.set(bed.board, {});
  return lines.get(bed.board);
}

export function fleetRows(env) {
  const rows = JSON.parse(env?.NOCTIS_FLEET || "[]");
  if (!Array.isArray(rows)) throw new Error("NOCTIS_FLEET must be a list.");
  return rows;
}

export function extraBeds(env, bedside, boards, owners) {
  const beds = new Map(), known = new Set(boards.map((b) => b.name));
  const topics = new Set(bedside ? [bedside.topic] : []), keys = new Set(bedside ? [String(bedside.key).toLowerCase()] : []);
  for (const d of fleetRows(env)) {
    if (!d || !known.has(d.name) || d.name === bedside?.board) continue;
    if (!/^[a-zA-Z0-9_-]{1,60}$/.test(d.topic || "") || !/^[a-f0-9]{64}$/i.test(d.key || "")) throw new Error(`Invalid clock line for ${d.name}.`);
    if (beds.has(d.name) || topics.has(d.topic) || keys.has(d.key.toLowerCase())) throw new Error(`Two clocks share a line: ${d.name}.`);
    topics.add(d.topic); keys.add(d.key.toLowerCase());
    beds.set(d.name, { board: d.name, topic: d.topic, key: d.key, owner: owners?.[d.name] || null });
  }
  return beds;
}
