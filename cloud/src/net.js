// Who is asking, and how often they got it wrong. Shared by the relay, the admin pages and the release console.
const FAIL_WINDOW_MS = 60000;
const FAIL_MAX = 10;
const FAIL_IPS_KEPT = 5000;

// One home gets a whole block of IPv6 addresses (a /64), so a limit counts the block, not each address in it.
export function ipKey(ip) {
  const text = String(ip || "").trim().toLowerCase();
  if (!text.includes(":")) return text || "local";
  const v4 = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/.exec(text);
  if (v4) return v4[1];
  const [head, tail] = text.split("::");
  const left = head ? head.split(":") : [];
  const right = tail ? tail.split(":") : [];
  const groups = tail === undefined ? left : [...left, ...Array(Math.max(0, 8 - left.length - right.length)).fill("0"), ...right];
  return groups.slice(0, 4).map((g) => g.replace(/^0+(?=.)/, "")).join(":") + "::/64";
}

export function clientIp(request) {
  return ipKey(request.headers.get("cf-connecting-ip") || request.headers.get("x-forwarded-for")?.split(",")[0]);
}

// Wrong tokens, kept in memory only: a stranger's wrong guess must not cost a storage write (the free plan has a daily
// number of those, and past it the bridge can't start).
function failsOf(bridge, scope, ip, now) {
  const all = (bridge.authFails = bridge.authFails || new Map());
  const key = scope + "|" + ip;
  return { all, key, recent: (all.get(key) || []).filter((t) => t > now - FAIL_WINDOW_MS) };
}

export function authLocked(bridge, scope, ip, now = Date.now()) {
  return failsOf(bridge, scope, ip, now).recent.length >= FAIL_MAX;
}

export function authFailed(bridge, scope, ip, now = Date.now()) {
  const { all, key, recent } = failsOf(bridge, scope, ip, now);
  all.delete(key);                                    // re-inserted last, so the first key is always the oldest
  all.set(key, [...recent, now]);
  while (all.size > FAIL_IPS_KEPT) all.delete(all.keys().next().value);
}

export function authPassed(bridge, scope, ip) {
  bridge.authFails?.delete(scope + "|" + ip);
}
