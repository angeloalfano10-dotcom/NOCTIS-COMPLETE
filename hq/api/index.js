import crypto from 'node:crypto';
import { get as blobGet, put as blobPut } from '@vercel/blob';
import { createSeedData } from '../seed.mjs';

const COOKIE_NAME = 'offhours_hq_sid';
const DB_PATHNAME = 'hq/db.json';
const SESSION_TTL_SEC = 7 * 24 * 60 * 60;
const MAX_BODY_BYTES = 128 * 1024;
const MAX_ACTIVITY = 120;

const VALID_TASK_STATUS = new Set(['backlog', 'todo', 'doing', 'review', 'done']);
const VALID_PRIORITY = new Set(['low', 'medium', 'high']);
const VALID_STAGE = new Set(['printing', 'wiring', 'flashing', 'qa', 'ready', 'delivered']);
const VALID_SUB_STATUS = new Set(['ok', 'warn', 'error']);
const FORBIDDEN_KEYS = new Set(['__proto__', 'constructor', 'prototype']);
const MIN_PASSWORD_LEN = 10;
const RATE_WINDOW_MS = 5 * 60 * 1000;
const RATE_MAX_FAILS = 10;

let blobClient = { get: blobGet, put: blobPut };
export function __setBlobClientForTest(client) {
  blobClient = client || { get: blobGet, put: blobPut };
}

const authFailures = new Map();
const dbMeta = new WeakMap();
let writeChain = Promise.resolve();

function getClientIp(req) {
  const fwd = String(req.headers['x-forwarded-for'] || '').split(',')[0].trim();
  return fwd || String(req.socket?.remoteAddress || 'unknown');
}

function getFailureList(db, ip, now = Date.now()) {
  const persisted = (db?.authFailures && Object.hasOwn(db.authFailures, ip) && Array.isArray(db.authFailures[ip]))
    ? db.authFailures[ip].filter((t) => typeof t === 'number' && now - t < RATE_WINDOW_MS)
    : [];
  const local = (authFailures.get(ip) || []).filter((t) => typeof t === 'number' && now - t < RATE_WINDOW_MS);
  const merged = persisted.length >= local.length ? [...persisted] : [...local];
  merged.sort((a, b) => a - b);
  return merged;
}

function isRateLimited(db, ip) {
  const now = Date.now();
  const list = getFailureList(db, ip, now);
  authFailures.set(ip, list);
  return list.length >= RATE_MAX_FAILS;
}

async function recordAuthFailure(db, ip) {
  const now = Date.now();
  const list = getFailureList(db, ip, now);
  list.push(now);
  const trimmed = list.slice(-50);
  authFailures.set(ip, trimmed);
  if (db) {
    if (!db.authFailures || typeof db.authFailures !== 'object' || Array.isArray(db.authFailures)) {
      db.authFailures = Object.create(null);
    }
    if (!FORBIDDEN_KEYS.has(ip)) {
      db.authFailures[ip] = trimmed;
      for (const k of Object.keys(db.authFailures)) {
        const cleaned = (Array.isArray(db.authFailures[k]) ? db.authFailures[k] : []).filter((t) => typeof t === 'number' && now - t < RATE_WINDOW_MS);
        if (cleaned.length) db.authFailures[k] = cleaned;
        else delete db.authFailures[k];
      }
      try { await saveDb(db, { retryOnConflict: true }); } catch { /* best-effort persistence */ }
    }
  }
}

async function clearAuthFailure(db, ip) {
  authFailures.delete(ip);
  if (db?.authFailures && Object.hasOwn(db.authFailures, ip)) {
    delete db.authFailures[ip];
    try { await saveDb(db, { retryOnConflict: true }); } catch { /* best-effort persistence */ }
  }
}

function safeDecode(raw) {
  try { return decodeURIComponent(raw); } catch { return null; }
}

function safeStatusGet(map, name) {
  if (!map || typeof map !== 'object' || FORBIDDEN_KEYS.has(name) || !Object.hasOwn(map, name)) return '';
  return map[name] || '';
}

function safeStatusSet(db, name, value) {
  if (!db.memberStatuses || typeof db.memberStatuses !== 'object' || Array.isArray(db.memberStatuses)) {
    db.memberStatuses = Object.create(null);
  }
  if (FORBIDDEN_KEYS.has(name)) return;
  db.memberStatuses[name] = value;
}

function checkCsrfOrigin(req) {
  const method = req.method || 'GET';
  if (method === 'GET' || method === 'HEAD' || method === 'OPTIONS') return true;
  const host = String(req.headers.host || '').toLowerCase();
  if (!host) return true;
  const origin = req.headers.origin;
  const referer = req.headers.referer;
  const candidate = origin || referer;
  if (!candidate) return true; // non-browser API clients without Origin/Referer
  try {
    const parsed = new URL(candidate);
    return parsed.host.toLowerCase() === host;
  } catch {
    return false;
  }
}

function makeId(prefix) {
  return `${prefix}-${crypto.randomBytes(5).toString('hex')}`;
}

function normalizeName(raw) {
  return String(raw || '').trim().replace(/\s+/g, ' ');
}

function nameKey(raw) {
  return normalizeName(raw).toLowerCase();
}

function str(val, max = 500) {
  return String(val ?? '').trim().slice(0, max);
}

function num(val, fallback = 0, min = 0, max = 1_000_000) {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}

function scryptAsync(password, salt) {
  return new Promise((resolve, reject) => {
    crypto.scrypt(String(password), salt, 64, (err, key) => (err ? reject(err) : resolve(key)));
  });
}

async function hashPassword(password, saltHex = crypto.randomBytes(16).toString('hex')) {
  const hash = (await scryptAsync(password, Buffer.from(saltHex, 'hex'))).toString('hex');
  return `${saltHex}:${hash}`;
}

async function verifyPassword(password, stored) {
  if (!stored || !stored.includes(':')) return false;
  const [saltHex, expectedHex] = stored.split(':');
  try {
    const actual = await scryptAsync(password, Buffer.from(saltHex, 'hex'));
    const expected = Buffer.from(expectedHex, 'hex');
    if (actual.length !== expected.length) return false;
    return crypto.timingSafeEqual(actual, expected);
  } catch {
    return false;
  }
}

// 128-bit invite code (4 groups of 8 hex chars)
function generateInviteCode() {
  const raw = crypto.randomBytes(16).toString('hex').toUpperCase();
  return `OFF-${raw.slice(0, 8)}-${raw.slice(8, 16)}-${raw.slice(16, 24)}-${raw.slice(24, 32)}`;
}

function safeInviteCompare(a, b) {
  const ba = Buffer.from(String(a || '').trim().toUpperCase(), 'utf8');
  const bb = Buffer.from(String(b || '').trim().toUpperCase(), 'utf8');
  if (!ba.length || ba.length !== bb.length) return false;
  return crypto.timingSafeEqual(ba, bb);
}

function getSessionSecret() {
  const secret = process.env.HQ_SESSION_SECRET;
  if (!secret) {
    throw new Error('HQ_SESSION_SECRET environment variable is missing.');
  }
  return secret;
}

function signSession(userId) {
  const exp = Math.floor(Date.now() / 1000) + SESSION_TTL_SEC;
  const payload = Buffer.from(JSON.stringify({ uid: userId, exp })).toString('base64url');
  const sig = crypto.createHmac('sha256', getSessionSecret()).update(payload).digest('base64url');
  return `${payload}.${sig}`;
}

function verifySession(token) {
  if (!token || !token.includes('.')) return null;
  const [payload, sig] = token.split('.');
  try {
    const expected = crypto.createHmac('sha256', getSessionSecret()).update(payload).digest();
    const actual = Buffer.from(sig, 'base64url');
    if (expected.length !== actual.length || !crypto.timingSafeEqual(expected, actual)) return null;
    const data = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'));
    if (!data?.uid || !data?.exp || data.exp < Math.floor(Date.now() / 1000)) return null;
    return data.uid;
  } catch {
    return null;
  }
}

function parseCookies(header) {
  const out = {};
  if (!header) return out;
  for (const part of String(header).split(';')) {
    const idx = part.indexOf('=');
    if (idx <= 0) continue;
    const key = part.slice(0, idx).trim();
    const val = part.slice(idx + 1).trim();
    try {
      out[key] = decodeURIComponent(val);
    } catch {
      out[key] = val;
    }
  }
  return out;
}

function setCookieHeader(value, maxAgeSec) {
  const secure = process.env.HQ_COOKIE_SECURE !== '0';
  const parts = [
    `${COOKIE_NAME}=${encodeURIComponent(value)}`,
    'Path=/',
    'HttpOnly',
    'SameSite=Lax',
    `Max-Age=${maxAgeSec}`,
  ];
  if (secure) parts.push('Secure');
  return parts.join('; ');
}

function sendJson(res, status, data, extraHeaders = {}) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Referrer-Policy', 'same-origin');
  res.setHeader('Strict-Transport-Security', 'max-age=31536000; includeSubDomains');
  res.setHeader('Content-Security-Policy', "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'");
  for (const [k, v] of Object.entries(extraHeaders)) res.setHeader(k, v);
  res.end(JSON.stringify(data));
}

async function readBody(req) {
  if (req.body && typeof req.body === 'object' && !Buffer.isBuffer(req.body)) {
    return req.body;
  }
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) {
      const err = new Error('Payload too large');
      err.status = 413;
      throw err;
    }
    chunks.push(chunk);
  }
  const text = Buffer.concat(chunks).toString('utf8').trim();
  if (!text) return {};
  try {
    const parsed = JSON.parse(text);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
      const err = new Error('JSON object required');
      err.status = 400;
      throw err;
    }
    return parsed;
  } catch (e) {
    if (e.status) throw e;
    const err = new Error('Invalid JSON');
    err.status = 400;
    throw err;
  }
}

async function streamToText(stream) {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let out = '';
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    out += decoder.decode(value, { stream: true });
  }
  out += decoder.decode();
  return out;
}

async function loadDb({ allowBootstrap = false } = {}) {
  let notFound = false;
  try {
    const result = await blobClient.get(DB_PATHNAME, { access: 'private', useCache: false });
    if (result && result.statusCode === 200 && result.stream) {
      const raw = await streamToText(result.stream);
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed === 'object') {
        if (!Array.isArray(parsed.users)) parsed.users = [];
        dbMeta.set(parsed, { etag: result.blob?.etag || result.etag || null, rev: Number(parsed.meta?.rev) || 0 });
        return parsed;
      }
    }
    if (result && result.statusCode === 404) notFound = true;
  } catch (err) {
    const msg = String(err?.message || '');
    if (/not found|404|BlobNotFound/i.test(msg)) {
      notFound = true;
    } else {
      const wrapped = new Error('Database temporarily unavailable.');
      wrapped.status = 503;
      throw wrapped;
    }
  }

  // Never overwrite/wipe production db.json on a transient Blob 404 or network error.
  if (!allowBootstrap || process.env.HQ_ALLOW_BOOTSTRAP !== '1') {
    const err = new Error(notFound ? 'Database not initialized.' : 'Database temporarily unavailable.');
    err.status = 503;
    throw err;
  }

  const nowIso = new Date().toISOString();
  const seeded = {
    ...createSeedData(nowIso),
    users: [],
  };
  seeded.meta.rev = 1;
  seeded.meta.inviteCode = String(process.env.HQ_INVITE_CODE || generateInviteCode()).trim().toUpperCase();
  dbMeta.set(seeded, { etag: null, rev: 0, bootstrap: true });
  await saveDb(seeded, { skipConcurrencyCheck: true });
  return seeded;
}

async function fetchRemoteVersion() {
  const result = await blobClient.get(DB_PATHNAME, { access: 'private', useCache: false });
  if (!result || result.statusCode === 404) return { exists: false, etag: null, rev: 0 };
  if (result.statusCode !== 200 || !result.stream) return { exists: true, etag: result.blob?.etag || result.etag || null, rev: null };
  const raw = await streamToText(result.stream);
  const parsed = JSON.parse(raw);
  return { exists: true, etag: result.blob?.etag || result.etag || null, rev: Number(parsed?.meta?.rev) || 0 };
}

async function saveDb(db, { skipConcurrencyCheck = false, maxRetries = 2 } = {}) {
  const work = async () => {
    const meta = dbMeta.get(db) || { etag: null, rev: Number(db.meta?.rev) || 0 };
    for (let attempt = 0; attempt <= maxRetries; attempt++) {
      if (!skipConcurrencyCheck) {
        let remote;
        try {
          remote = await fetchRemoteVersion();
        } catch {
          const err = new Error('Database temporarily unavailable.');
          err.status = 503;
          throw err;
        }
        if (remote.exists) {
          const etagMismatch = meta.etag && remote.etag && remote.etag !== meta.etag;
          const revMismatch = meta.rev > 0 && remote.rev !== null && remote.rev !== meta.rev;
          if (etagMismatch || revMismatch) {
            if (attempt < maxRetries) continue;
            const conflict = new Error('Concurrent update conflict. Refresh and try again.');
            conflict.status = 409;
            throw conflict;
          }
        }
      }
      db.meta.updatedAt = new Date().toISOString();
      const nextRev = (Number(meta.rev || db.meta.rev) || 0) + 1;
      db.meta.rev = nextRev;
      const putOpts = {
        access: 'private',
        allowOverwrite: true,
        addRandomSuffix: false,
        contentType: 'application/json; charset=utf-8',
      };
      if (meta.etag) putOpts.ifMatch = meta.etag;
      try {
        const putRes = await blobClient.put(DB_PATHNAME, JSON.stringify(db, null, 2), putOpts);
        dbMeta.set(db, { etag: putRes?.etag || meta.etag || null, rev: nextRev });
        return;
      } catch (err) {
        const msg = String(err?.message || '');
        if (/precondition|etag|if.?match|412|conflict|409/i.test(msg)) {
          if (attempt < maxRetries) continue;
          const conflict = new Error('Concurrent update conflict. Refresh and try again.');
          conflict.status = 409;
          throw conflict;
        }
        throw err;
      }
    }
  };
  const next = writeChain.then(work, work);
  writeChain = next.catch(() => {});
  return next;
}

function activeInviteCode(db) {
  return String(db.meta?.inviteCode || process.env.HQ_INVITE_CODE || '').trim().toUpperCase();
}

function logActivity(db, actor, kind, text) {
  if (!Array.isArray(db.activity)) db.activity = [];
  db.activity.unshift({
    id: makeId('a'),
    ts: new Date().toISOString(),
    actor: str(actor, 40) || 'Team',
    kind: str(kind, 24) || 'update',
    text: str(text, 240),
  });
  if (db.activity.length > MAX_ACTIVITY) db.activity.length = MAX_ACTIVITY;
}

function sanitizeUser(db, u) {
  return {
    id: u.id,
    name: u.name,
    role: u.role || 'Team',
    isAdmin: Boolean(u.isAdmin),
    createdAt: u.createdAt,
    lastSeenAt: u.lastSeenAt || u.createdAt,
    status: safeStatusGet(db.memberStatuses, u.name),
  };
}

function buildState(db, currentUser) {
  return {
    meta: { project: db.meta.project, company: db.meta.company, version: db.meta.version, updatedAt: db.meta.updatedAt },
    specs: db.specs,
    subsystems: db.subsystems,
    tasks: db.tasks,
    batchUnits: db.batchUnits,
    launchGate: db.launchGate,
    vault: db.vault,
    decisions: db.decisions,
    activity: db.activity.slice(0, 60),
    roster: db.users.map((u) => sanitizeUser(db, u)),
    memberStatuses: db.memberStatuses || {},
    me: sanitizeUser(db, currentUser),
    inviteCode: currentUser.isAdmin ? activeInviteCode(db) : null,
    userCount: db.users.length,
  };
}

export default async function handler(req, res) {
  const url = new URL(req.url || '/', `https://${req.headers.host || 'localhost'}`);
  const pathname = url.pathname;
  const method = req.method || 'GET';

  try {
    if (!checkCsrfOrigin(req)) {
      return sendJson(res, 403, { error: 'Forbidden origin.' });
    }

    if (pathname === '/api/health' && method === 'GET') {
      // Strictly read-only: never triggers DB bootstrap or writes.
      const db = await loadDb({ allowBootstrap: false });
      return sendJson(res, 200, { ok: true, project: db.meta.project, members: db.users.length, storage: 'vercel-blob-private' });
    }

    const db = await loadDb({ allowBootstrap: pathname === '/api/auth/register' && method === 'POST' });
    const cookies = parseCookies(req.headers.cookie);
    const uid = verifySession(cookies[COOKIE_NAME]);
    const actor = uid ? db.users.find((u) => u.id === uid) || null : null;

    if (pathname === '/api/auth/me' && method === 'GET') {
      if (!actor) return sendJson(res, 200, { authenticated: false, userCount: db.users.length });
      return sendJson(res, 200, { authenticated: true, user: sanitizeUser(db, actor), userCount: db.users.length });
    }

    if (pathname === '/api/auth/register' && method === 'POST') {
      const ip = getClientIp(req);
      if (isRateLimited(db, ip)) return sendJson(res, 429, { error: 'Too many attempts. Wait 5 minutes.' });
      const body = await readBody(req);
      const name = normalizeName(body.name);
      const password = String(body.password || '');
      const role = str(body.role || 'Team Member', 40) || 'Team Member';
      const code = String(body.inviteCode || '');

      if (name.length < 2 || name.length > 40) return sendJson(res, 400, { error: 'Name must be 2–40 characters.' });
      if (password.length < MIN_PASSWORD_LEN || password.length > 128) return sendJson(res, 400, { error: `Password must be at least ${MIN_PASSWORD_LEN} characters.` });
      if (!safeInviteCompare(code, activeInviteCode(db))) {
        await recordAuthFailure(db, ip);
        return sendJson(res, 403, { error: 'Invalid team invite code.' });
      }
      if (db.users.some((u) => nameKey(u.name) === nameKey(name))) {
        return sendJson(res, 409, { error: 'A teammate with that name already exists.' });
      }

      await clearAuthFailure(db, ip);
      const isAdmin = db.users.length === 0;
      const user = {
        id: makeId('u'),
        name,
        role,
        isAdmin,
        passwordHash: await hashPassword(password),
        createdAt: new Date().toISOString(),
        lastSeenAt: new Date().toISOString(),
      };
      db.users.push(user);
      if (!safeStatusGet(db.memberStatuses, name)) safeStatusSet(db, name, 'Logged into offhours HQ');
      // Rotate single-use invite code after registration when configured
      if (process.env.HQ_SINGLE_USE_INVITE === '1') {
        db.meta.inviteCode = generateInviteCode();
      }
      logActivity(db, name, 'auth', `${name} joined offhours HQ${isAdmin ? ' (Admin)' : ''}.`);
      await saveDb(db);

      const token = signSession(user.id);
      return sendJson(res, 201, { user: sanitizeUser(db, user) }, { 'Set-Cookie': setCookieHeader(token, SESSION_TTL_SEC) });
    }

    if (pathname === '/api/auth/login' && method === 'POST') {
      const ip = getClientIp(req);
      if (isRateLimited(db, ip)) return sendJson(res, 429, { error: 'Too many failed logins. Wait 5 minutes.' });
      const body = await readBody(req);
      const key = nameKey(body.name);
      const password = String(body.password || '');
      const user = db.users.find((u) => nameKey(u.name) === key);
      if (!user || !(await verifyPassword(password, user.passwordHash))) {
        await recordAuthFailure(db, ip);
        return sendJson(res, 401, { error: 'Wrong name or password.' });
      }
      await clearAuthFailure(db, ip);
      user.lastSeenAt = new Date().toISOString();
      await saveDb(db);
      const token = signSession(user.id);
      return sendJson(res, 200, { user: sanitizeUser(db, user) }, { 'Set-Cookie': setCookieHeader(token, SESSION_TTL_SEC) });
    }

    if (pathname === '/api/auth/logout' && method === 'POST') {
      return sendJson(res, 200, { ok: true }, { 'Set-Cookie': setCookieHeader('', 0) });
    }

    if (!actor) return sendJson(res, 401, { error: 'Sign in required.' });

    if (pathname === '/api/state' && method === 'GET') {
      return sendJson(res, 200, buildState(db, actor));
    }

    if (pathname === '/api/auth/password' && method === 'POST') {
      const body = await readBody(req);
      if (!(await verifyPassword(String(body.currentPassword || ''), actor.passwordHash))) {
        return sendJson(res, 403, { error: 'Current password is incorrect.' });
      }
      const next = String(body.newPassword || '');
      if (next.length < MIN_PASSWORD_LEN || next.length > 128) {
        return sendJson(res, 400, { error: `New password must be at least ${MIN_PASSWORD_LEN} characters.` });
      }
      actor.passwordHash = await hashPassword(next);
      logActivity(db, actor.name, 'auth', `${actor.name} updated their password.`);
      await saveDb(db);
      return sendJson(res, 200, { ok: true });
    }

    if (pathname === '/api/admin/invite/rotate' && method === 'POST') {
      if (!actor.isAdmin) return sendJson(res, 403, { error: 'Admin only.' });
      const nextCode = generateInviteCode();
      db.meta.inviteCode = nextCode;
      logActivity(db, actor.name, 'admin', `${actor.name} rotated the team invite code.`);
      await saveDb(db);
      return sendJson(res, 200, { inviteCode: nextCode });
    }

    if (pathname === '/api/admin/export' && method === 'GET') {
      if (!actor.isAdmin) return sendJson(res, 403, { error: 'Admin only.' });
      const safeExport = {
        ...db,
        meta: { project: db.meta.project, company: db.meta.company, version: db.meta.version, updatedAt: db.meta.updatedAt },
        users: db.users.map((u) => sanitizeUser(db, u)),
      };
      delete safeExport.authFailures;
      return sendJson(res, 200, safeExport, { 'Content-Disposition': 'attachment; filename="offhours-hq-backup.json"' });
    }

    if (pathname === '/api/member/status' && method === 'PUT') {
      const body = await readBody(req);
      const status = str(body.status, 140);
      safeStatusSet(db, actor.name, status);
      actor.lastSeenAt = new Date().toISOString();
      logActivity(db, actor.name, 'team', `${actor.name} set status: "${status || 'Cleared'}"`);
      await saveDb(db);
      return sendJson(res, 200, { status, memberStatuses: db.memberStatuses });
    }

    // Tasks CRUD
    if (pathname === '/api/tasks' && method === 'POST') {
      const body = await readBody(req);
      const title = str(body.title, 140);
      if (!title) return sendJson(res, 400, { error: 'Task title required.' });
      const task = {
        id: makeId('t'),
        title,
        track: str(body.track || 'Product', 30) || 'Product',
        owner: str(body.owner || actor.name, 40) || actor.name,
        status: VALID_TASK_STATUS.has(body.status) ? body.status : 'todo',
        priority: VALID_PRIORITY.has(body.priority) ? body.priority : 'medium',
        due: str(body.due, 40),
        notes: str(body.notes, 600),
      };
      db.tasks.unshift(task);
      logActivity(db, actor.name, 'task', `Added task "${task.title}" (${task.track})`);
      await saveDb(db);
      return sendJson(res, 201, task);
    }

    const taskMatch = pathname.match(/^\/api\/tasks\/([^/]+)$/);
    if (taskMatch) {
      const id = safeDecode(taskMatch[1]);
      if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
      const idx = db.tasks.findIndex((t) => t.id === id);
      if (idx === -1) return sendJson(res, 404, { error: 'Task not found.' });
      if (method === 'PUT') {
        const body = await readBody(req);
        const t = db.tasks[idx];
        if (body.title !== undefined) {
          const nt = str(body.title, 140);
          if (!nt) return sendJson(res, 400, { error: 'Task title cannot be empty.' });
          t.title = nt;
        }
        if (body.track !== undefined) t.track = str(body.track, 30) || t.track;
        if (body.owner !== undefined) t.owner = str(body.owner, 40) || t.owner;
        if (body.status !== undefined && VALID_TASK_STATUS.has(body.status)) t.status = body.status;
        if (body.priority !== undefined && VALID_PRIORITY.has(body.priority)) t.priority = body.priority;
        if (body.due !== undefined) t.due = str(body.due, 40);
        if (body.notes !== undefined) t.notes = str(body.notes, 600);
        logActivity(db, actor.name, 'task', `Updated "${t.title}" → ${t.status.toUpperCase()}`);
        await saveDb(db);
        return sendJson(res, 200, t);
      }
      if (method === 'DELETE') {
        const [removed] = db.tasks.splice(idx, 1);
        logActivity(db, actor.name, 'task', `Deleted task "${removed.title}"`);
        await saveDb(db);
        return sendJson(res, 200, { ok: true, id });
      }
    }

    // Vault CRUD
    if (pathname === '/api/vault' && method === 'POST') {
      const body = await readBody(req);
      const title = str(body.title, 120);
      if (!title) return sendJson(res, 400, { error: 'Record title required.' });
      const item = {
        id: makeId('v'),
        category: str(body.category || 'Docs', 30) || 'Docs',
        title,
        location: str(body.location, 240),
        summary: str(body.summary, 600),
        owner: str(body.owner || actor.name, 40) || actor.name,
      };
      db.vault.unshift(item);
      logActivity(db, actor.name, 'vault', `Added vault record "${item.title}"`);
      await saveDb(db);
      return sendJson(res, 201, item);
    }

    const vaultMatch = pathname.match(/^\/api\/vault\/([^/]+)$/);
    if (vaultMatch) {
      const id = safeDecode(vaultMatch[1]);
      if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
      const idx = db.vault.findIndex((v) => v.id === id);
      if (idx === -1) return sendJson(res, 404, { error: 'Record not found.' });
      if (method === 'PUT') {
        const body = await readBody(req);
        const v = db.vault[idx];
        if (body.title !== undefined) v.title = str(body.title, 120) || v.title;
        if (body.category !== undefined) v.category = str(body.category, 30) || v.category;
        if (body.location !== undefined) v.location = str(body.location, 240);
        if (body.summary !== undefined) v.summary = str(body.summary, 600);
        if (body.owner !== undefined) v.owner = str(body.owner, 40) || v.owner;
        logActivity(db, actor.name, 'vault', `Updated vault record "${v.title}"`);
        await saveDb(db);
        return sendJson(res, 200, v);
      }
      if (method === 'DELETE') {
        const [removed] = db.vault.splice(idx, 1);
        logActivity(db, actor.name, 'vault', `Removed vault record "${removed.title}"`);
        await saveDb(db);
        return sendJson(res, 200, { ok: true, id });
      }
    }

    // Batch 1 tracker
    if (pathname === '/api/batch' && method === 'POST') {
      const body = await readBody(req);
      const unitLabel = str(body.unit || `B1-#${String(db.batchUnits.length + 1).padStart(2, '0')}`, 24);
      const unit = {
        id: makeId('b'),
        unit: unitLabel,
        stage: VALID_STAGE.has(body.stage) ? body.stage : 'printing',
        buyer: str(body.buyer, 80),
        cable: Boolean(body.cable),
        stickers: Boolean(body.stickers),
        paid: Boolean(body.paid),
        price: num(body.price, db.specs.launchPriceEur, 0, 500),
        notes: str(body.notes, 240),
      };
      db.batchUnits.push(unit);
      logActivity(db, actor.name, 'batch', `Added hardware slot ${unit.unit}`);
      await saveDb(db);
      return sendJson(res, 201, unit);
    }

    const batchMatch = pathname.match(/^\/api\/batch\/([^/]+)$/);
    if (batchMatch && method === 'PUT') {
      const id = safeDecode(batchMatch[1]);
      if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
      const unit = db.batchUnits.find((b) => b.id === id);
      if (!unit) return sendJson(res, 404, { error: 'Unit not found.' });
      const body = await readBody(req);
      if (body.stage !== undefined && VALID_STAGE.has(body.stage)) unit.stage = body.stage;
      if (body.buyer !== undefined) unit.buyer = str(body.buyer, 80);
      if (body.cable !== undefined) unit.cable = Boolean(body.cable);
      if (body.stickers !== undefined) unit.stickers = Boolean(body.stickers);
      if (body.paid !== undefined) unit.paid = Boolean(body.paid);
      if (body.price !== undefined) unit.price = num(body.price, unit.price, 0, 500);
      if (body.notes !== undefined) unit.notes = str(body.notes, 240);
      logActivity(db, actor.name, 'batch', `Updated ${unit.unit} → ${unit.stage.toUpperCase()}${unit.paid ? ' [PAID]' : ''}`);
      await saveDb(db);
      return sendJson(res, 200, unit);
    }

    // Launch Gate
    if (pathname === '/api/gate' && method === 'POST') {
      const body = await readBody(req);
      const label = str(body.label, 180);
      if (!label) return sendJson(res, 400, { error: 'Checklist label required.' });
      const item = { id: makeId('g'), label, owner: str(body.owner || actor.name, 40) || actor.name, done: false };
      db.launchGate.push(item);
      logActivity(db, actor.name, 'gate', `Added launch check: "${label}"`);
      await saveDb(db);
      return sendJson(res, 201, item);
    }

    const gateMatch = pathname.match(/^\/api\/gate\/([^/]+)$/);
    if (gateMatch) {
      const id = safeDecode(gateMatch[1]);
      if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
      const idx = db.launchGate.findIndex((g) => g.id === id);
      if (idx === -1) return sendJson(res, 404, { error: 'Check not found.' });
      if (method === 'PUT') {
        const body = await readBody(req);
        const item = db.launchGate[idx];
        if (body.done !== undefined) item.done = Boolean(body.done);
        if (body.label !== undefined) item.label = str(body.label, 180) || item.label;
        if (body.owner !== undefined) item.owner = str(body.owner, 40) || item.owner;
        logActivity(db, actor.name, 'gate', `${item.done ? 'Checked' : 'Reopened'} gate: "${item.label}"`);
        await saveDb(db);
        return sendJson(res, 200, item);
      }
      if (method === 'DELETE') {
        const [removed] = db.launchGate.splice(idx, 1);
        logActivity(db, actor.name, 'gate', `Removed gate item "${removed.label}"`);
        await saveDb(db);
        return sendJson(res, 200, { ok: true, id });
      }
    }

    // Decisions
    if (pathname === '/api/decisions' && method === 'POST') {
      const body = await readBody(req);
      const decision = str(body.decision, 240);
      if (!decision) return sendJson(res, 400, { error: 'Decision text required.' });
      const item = {
        id: makeId('d'),
        date: new Date().toISOString().slice(0, 10),
        author: actor.name,
        decision,
        rationale: str(body.rationale, 360),
      };
      db.decisions.unshift(item);
      logActivity(db, actor.name, 'decision', `Logged decision: "${decision}"`);
      await saveDb(db);
      return sendJson(res, 201, item);
    }

    const decMatch = pathname.match(/^\/api\/decisions\/([^/]+)$/);
    if (decMatch && method === 'DELETE') {
      const id = safeDecode(decMatch[1]);
      if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
      const idx = db.decisions.findIndex((d) => d.id === id);
      if (idx === -1) return sendJson(res, 404, { error: 'Decision not found.' });
      const [removed] = db.decisions.splice(idx, 1);
      logActivity(db, actor.name, 'decision', `Deleted decision "${removed.decision}"`);
      await saveDb(db);
      return sendJson(res, 200, { ok: true, id });
    }

    // Subsystems
    const subMatch = pathname.match(/^\/api\/subsystems\/([^/]+)$/);
    if (subMatch && method === 'PUT') {
      const id = safeDecode(subMatch[1]);
      if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
      const sub = db.subsystems.find((s) => s.id === id);
      if (!sub) return sendJson(res, 404, { error: 'Subsystem not found.' });
      const body = await readBody(req);
      if (body.status !== undefined && VALID_SUB_STATUS.has(body.status)) sub.status = body.status;
      if (body.metric !== undefined) sub.metric = str(body.metric, 32);
      if (body.detail !== undefined) sub.detail = str(body.detail, 240);
      logActivity(db, actor.name, 'system', `Subsystem ${sub.name} → ${sub.status.toUpperCase()} (${sub.metric})`);
      await saveDb(db);
      return sendJson(res, 200, sub);
    }

    // Specs
    if (pathname === '/api/specs' && method === 'PUT') {
      if (!actor.isAdmin) return sendJson(res, 403, { error: 'Admin only.' });
      const body = await readBody(req);
      if (body.cogsEur !== undefined) db.specs.cogsEur = num(body.cogsEur, db.specs.cogsEur, 1, 500);
      if (body.launchPriceEur !== undefined) db.specs.launchPriceEur = num(body.launchPriceEur, db.specs.launchPriceEur, 1, 1000);
      if (body.regularPriceEur !== undefined) db.specs.regularPriceEur = num(body.regularPriceEur, db.specs.regularPriceEur, 1, 1000);
      if (body.vatRatePct !== undefined) db.specs.vatRatePct = num(body.vatRatePct, db.specs.vatRatePct, 0, 50);
      logActivity(db, actor.name, 'specs', 'Updated canonical pricing/COGS specs.');
      await saveDb(db);
      return sendJson(res, 200, db.specs);
    }

    return sendJson(res, 404, { error: 'API endpoint not found.' });
  } catch (err) {
    const status = err.status || 500;
    const message = status >= 500 ? (status === 503 ? 'Service temporarily unavailable.' : 'Server error.') : (err.message || 'Invalid request.');
    return sendJson(res, status, { error: message });
  }
}
