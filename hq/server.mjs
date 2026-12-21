import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createSeedData } from './seed.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PUBLIC_DIR = path.join(__dirname, 'public');
const COOKIE_NAME = 'offhours_hq_sid';
const SESSION_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_BODY_BYTES = 128 * 1024;
const MAX_ACTIVITY = 120;

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.ico': 'image/x-icon',
};

const VALID_TASK_STATUS = new Set(['backlog', 'todo', 'doing', 'review', 'done']);
const VALID_PRIORITY = new Set(['low', 'medium', 'high']);
const VALID_STAGE = new Set(['printing', 'wiring', 'flashing', 'qa', 'ready', 'delivered']);
const VALID_SUB_STATUS = new Set(['ok', 'warn', 'error']);
const FORBIDDEN_KEYS = new Set(['__proto__', 'constructor', 'prototype']);
const MIN_PASSWORD_LEN = 10;

function hashToken(sid) {
  return crypto.createHash('sha256').update(String(sid)).digest('hex');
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
  const candidate = req.headers.origin || req.headers.referer;
  if (!candidate) return true;
  try {
    return new URL(candidate).host.toLowerCase() === host;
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

// 128-bit invite code
function generateInviteCode() {
  const raw = crypto.randomBytes(16).toString('hex').toUpperCase();
  return `OFF-${raw.slice(0, 8)}-${raw.slice(8, 16)}-${raw.slice(16, 24)}-${raw.slice(24, 32)}`;
}

function writeJsonAtomic(filePath, obj) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true });
  const tmp = `${filePath}.${crypto.randomBytes(4).toString('hex')}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(obj, null, 2), 'utf8');
  fs.renameSync(tmp, filePath);
}

function readJsonOrNull(filePath) {
  try {
    return JSON.parse(fs.readFileSync(filePath, 'utf8'));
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

function setCookieHeader(value, { maxAgeSec, secure }) {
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
  const body = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'same-origin',
    'Strict-Transport-Security': 'max-age=31536000; includeSubDomains',
    'Content-Security-Policy': "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'",
    ...extraHeaders,
  });
  res.end(body);
}

async function readBody(req) {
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

function str(val, max = 500) {
  return String(val ?? '').trim().slice(0, max);
}

function num(val, fallback = 0, min = 0, max = 1_000_000) {
  const n = Number(val);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(max, Math.max(min, n));
}

function safeInviteCompare(a, b) {
  const ba = Buffer.from(String(a || '').trim().toUpperCase(), 'utf8');
  const bb = Buffer.from(String(b || '').trim().toUpperCase(), 'utf8');
  if (!ba.length || ba.length !== bb.length) return false;
  return crypto.timingSafeEqual(ba, bb);
}

export function createHqServer(options = {}) {
  const dataDir = options.dataDir || process.env.HQ_DATA_DIR || path.join(__dirname, 'data');
  const cookieSecure = options.cookieSecure ?? process.env.HQ_COOKIE_SECURE === '1';
  const dbPath = path.join(dataDir, 'db.json');
  const sessionsPath = path.join(dataDir, 'sessions.json');
  const invitePath = path.join(dataDir, 'invite.txt');

  fs.mkdirSync(dataDir, { recursive: true });

  let db = readJsonOrNull(dbPath);
  if (!db) {
    const nowIso = new Date().toISOString();
    db = {
      ...createSeedData(nowIso),
      users: [],
    };
    writeJsonAtomic(dbPath, db);
  }
  if (!Array.isArray(db.users)) db.users = [];

  let inviteCode = String(options.inviteCode || process.env.HQ_INVITE_CODE || '').trim().toUpperCase();
  if (!inviteCode) {
    try {
      inviteCode = fs.readFileSync(invitePath, 'utf8').trim().toUpperCase();
    } catch {
      inviteCode = '';
    }
  }
  if (!inviteCode) {
    inviteCode = generateInviteCode();
    fs.writeFileSync(invitePath, inviteCode + '\n', 'utf8');
  }

  let sessions = readJsonOrNull(sessionsPath) || {};
  const loginFailures = new Map();

  function saveDb() {
    db.meta.updatedAt = new Date().toISOString();
    writeJsonAtomic(dbPath, db);
  }

  function saveSessions() {
    const now = Date.now();
    for (const [sid, s] of Object.entries(sessions)) {
      if (!s || !s.expiresAt || s.expiresAt < now) delete sessions[sid];
    }
    writeJsonAtomic(sessionsPath, sessions);
  }

  function logActivity(actor, kind, text) {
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

  function getClientIp(req) {
    return String(req.socket?.remoteAddress || 'local');
  }

  function isRateLimited(ip) {
    const now = Date.now();
    const list = (loginFailures.get(ip) || []).filter((t) => now - t < 5 * 60 * 1000);
    loginFailures.set(ip, list);
    return list.length >= 10;
  }

  function recordLoginFailure(ip) {
    const now = Date.now();
    const list = (loginFailures.get(ip) || []).filter((t) => now - t < 5 * 60 * 1000);
    list.push(now);
    loginFailures.set(ip, list);
  }

  function getAuthUser(req) {
    const cookies = parseCookies(req.headers.cookie);
    const sid = cookies[COOKIE_NAME];
    if (!sid) return null;
    const sidHash = hashToken(sid);
    const sess = Object.hasOwn(sessions, sidHash) ? sessions[sidHash] : null;
    if (!sess || sess.expiresAt < Date.now()) {
      if (sess) {
        delete sessions[sidHash];
        saveSessions();
      }
      return null;
    }
    const user = db.users.find((u) => u.id === sess.userId);
    if (!user) return null;
    return { user, sidHash };
  }

  function sanitizeUser(u) {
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

  function buildState(currentUser) {
    return {
      meta: db.meta,
      specs: db.specs,
      subsystems: db.subsystems,
      tasks: db.tasks,
      batchUnits: db.batchUnits,
      launchGate: db.launchGate,
      vault: db.vault,
      decisions: db.decisions,
      activity: db.activity.slice(0, 60),
      roster: db.users.map(sanitizeUser),
      memberStatuses: db.memberStatuses || {},
      me: sanitizeUser(currentUser),
      inviteCode: currentUser.isAdmin ? inviteCode : null,
      userCount: db.users.length,
    };
  }

  function createSession(userId) {
    const sid = crypto.randomBytes(32).toString('hex');
    sessions[hashToken(sid)] = { userId, expiresAt: Date.now() + SESSION_TTL_MS };
    saveSessions();
    return sid;
  }

  function serveStatic(req, res, pathname) {
    let rel = pathname === '/' ? 'index.html' : pathname.replace(/^\/+/, '');
    if (rel.includes('..') || rel.includes('\0')) {
      sendJson(res, 403, { error: 'Forbidden' });
      return;
    }
    const resolvedPublic = path.resolve(PUBLIC_DIR);
    let filePath = path.resolve(resolvedPublic, rel);
    if (filePath !== resolvedPublic && !filePath.startsWith(resolvedPublic + path.sep)) {
      sendJson(res, 403, { error: 'Forbidden' });
      return;
    }
    if (!fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      filePath = path.join(resolvedPublic, 'index.html');
    }
    const ext = path.extname(filePath).toLowerCase();
    const contentType = MIME[ext] || 'application/octet-stream';
    res.writeHead(200, {
      'Content-Type': contentType,
      'Cache-Control': ext === '.html' ? 'no-cache' : 'public, max-age=300',
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'same-origin',
      'Strict-Transport-Security': 'max-age=31536000; includeSubDomains',
      'Content-Security-Policy': "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'",
    });
    fs.createReadStream(filePath).pipe(res);
  }

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
    const pathname = url.pathname;
    const method = req.method || 'GET';

    try {
      if (!pathname.startsWith('/api/')) {
        if (method !== 'GET' && method !== 'HEAD') {
          sendJson(res, 405, { error: 'Method not allowed' });
          return;
        }
        serveStatic(req, res, pathname);
        return;
      }

      if (!checkCsrfOrigin(req)) {
        sendJson(res, 403, { error: 'Forbidden origin.' });
        return;
      }

      if (pathname === '/api/health' && method === 'GET') {
        sendJson(res, 200, { ok: true, project: db.meta.project, members: db.users.length });
        return;
      }

      if (pathname === '/api/auth/me' && method === 'GET') {
        const auth = getAuthUser(req);
        if (!auth) {
          sendJson(res, 200, { authenticated: false, userCount: db.users.length });
          return;
        }
        sendJson(res, 200, { authenticated: true, user: sanitizeUser(auth.user), userCount: db.users.length });
        return;
      }

      if (pathname === '/api/auth/register' && method === 'POST') {
        const ip = getClientIp(req);
        if (isRateLimited(ip)) {
          sendJson(res, 429, { error: 'Too many attempts. Wait 5 minutes.' });
          return;
        }
        const body = await readBody(req);
        const name = normalizeName(body.name);
        const password = String(body.password || '');
        const role = str(body.role || 'Team Member', 40) || 'Team Member';
        const code = String(body.inviteCode || '');

        if (name.length < 2 || name.length > 40) {
          sendJson(res, 400, { error: 'Name must be 2–40 characters.' });
          return;
        }
        if (password.length < MIN_PASSWORD_LEN || password.length > 128) {
          sendJson(res, 400, { error: `Password must be at least ${MIN_PASSWORD_LEN} characters.` });
          return;
        }
        if (!safeInviteCompare(code, inviteCode)) {
          recordLoginFailure(ip);
          sendJson(res, 403, { error: 'Invalid team invite code.' });
          return;
        }
        if (db.users.some((u) => nameKey(u.name) === nameKey(name))) {
          sendJson(res, 409, { error: 'A teammate with that name already exists.' });
          return;
        }

        loginFailures.delete(ip);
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
        if (options.singleUseInvite) {
          inviteCode = generateInviteCode();
          fs.writeFileSync(invitePath, inviteCode + '\n', 'utf8');
        }
        logActivity(name, 'auth', `${name} joined offhours HQ${isAdmin ? ' (Admin)' : ''}.`);
        saveDb();

        const sid = createSession(user.id);
        sendJson(
          res,
          201,
          { user: sanitizeUser(user) },
          { 'Set-Cookie': setCookieHeader(sid, { maxAgeSec: SESSION_TTL_MS / 1000, secure: cookieSecure }) }
        );
        return;
      }

      if (pathname === '/api/auth/login' && method === 'POST') {
        const ip = getClientIp(req);
        if (isRateLimited(ip)) {
          sendJson(res, 429, { error: 'Too many failed logins. Wait 5 minutes.' });
          return;
        }
        const body = await readBody(req);
        const key = nameKey(body.name);
        const password = String(body.password || '');
        const user = db.users.find((u) => nameKey(u.name) === key);
        if (!user || !(await verifyPassword(password, user.passwordHash))) {
          recordLoginFailure(ip);
          sendJson(res, 401, { error: 'Wrong name or password.' });
          return;
        }
        loginFailures.delete(ip);
        user.lastSeenAt = new Date().toISOString();
        saveDb();
        const sid = createSession(user.id);
        sendJson(
          res,
          200,
          { user: sanitizeUser(user) },
          { 'Set-Cookie': setCookieHeader(sid, { maxAgeSec: SESSION_TTL_MS / 1000, secure: cookieSecure }) }
        );
        return;
      }

      if (pathname === '/api/auth/logout' && method === 'POST') {
        const auth = getAuthUser(req);
        if (auth) {
          delete sessions[auth.sidHash];
          saveSessions();
        }
        sendJson(
          res,
          200,
          { ok: true },
          { 'Set-Cookie': setCookieHeader('', { maxAgeSec: 0, secure: cookieSecure }) }
        );
        return;
      }

      // Authenticated routes below
      const auth = getAuthUser(req);
      if (!auth) {
        sendJson(res, 401, { error: 'Sign in required.' });
        return;
      }
      const actor = auth.user;

      if (pathname === '/api/state' && method === 'GET') {
        actor.lastSeenAt = new Date().toISOString();
        sendJson(res, 200, buildState(actor));
        return;
      }

      if (pathname === '/api/auth/password' && method === 'POST') {
        const body = await readBody(req);
        if (!(await verifyPassword(String(body.currentPassword || ''), actor.passwordHash))) {
          sendJson(res, 403, { error: 'Current password is incorrect.' });
          return;
        }
        const next = String(body.newPassword || '');
        if (next.length < MIN_PASSWORD_LEN || next.length > 128) {
          sendJson(res, 400, { error: `New password must be at least ${MIN_PASSWORD_LEN} characters.` });
          return;
        }
        actor.passwordHash = await hashPassword(next);
        logActivity(actor.name, 'auth', `${actor.name} updated their password.`);
        saveDb();
        sendJson(res, 200, { ok: true });
        return;
      }

      if (pathname === '/api/admin/invite/rotate' && method === 'POST') {
        if (!actor.isAdmin) {
          sendJson(res, 403, { error: 'Admin only.' });
          return;
        }
        inviteCode = generateInviteCode();
        fs.writeFileSync(invitePath, inviteCode + '\n', 'utf8');
        logActivity(actor.name, 'admin', `${actor.name} rotated the team invite code.`);
        saveDb();
        sendJson(res, 200, { inviteCode });
        return;
      }

      if (pathname === '/api/admin/export' && method === 'GET') {
        if (!actor.isAdmin) {
          sendJson(res, 403, { error: 'Admin only.' });
          return;
        }
        const { inviteCode: _redacted, ...safeMeta } = db.meta || {};
        const safeExport = {
          ...db,
          meta: safeMeta,
          users: db.users.map(sanitizeUser),
        };
        sendJson(res, 200, safeExport, {
          'Content-Disposition': 'attachment; filename="offhours-hq-backup.json"',
        });
        return;
      }

      if (pathname === '/api/member/status' && method === 'PUT') {
        const body = await readBody(req);
        const status = str(body.status, 140);
        safeStatusSet(db, actor.name, status);
        logActivity(actor.name, 'team', `${actor.name} set status: "${status || 'Cleared'}"`);
        saveDb();
        sendJson(res, 200, { status, memberStatuses: db.memberStatuses });
        return;
      }

      // Tasks CRUD
      if (pathname === '/api/tasks' && method === 'POST') {
        const body = await readBody(req);
        const title = str(body.title, 140);
        if (!title) return sendJson(res, 400, { error: 'Task title required.' });
        const status = VALID_TASK_STATUS.has(body.status) ? body.status : 'todo';
        const priority = VALID_PRIORITY.has(body.priority) ? body.priority : 'medium';
        const task = {
          id: makeId('t'),
          title,
          track: str(body.track || 'Product', 30) || 'Product',
          owner: str(body.owner || actor.name, 40) || actor.name,
          status,
          priority,
          due: str(body.due, 40),
          notes: str(body.notes, 600),
        };
        db.tasks.unshift(task);
        logActivity(actor.name, 'task', `Added task "${task.title}" (${task.track})`);
        saveDb();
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
          logActivity(actor.name, 'task', `Updated "${t.title}" → ${t.status.toUpperCase()}`);
          saveDb();
          return sendJson(res, 200, t);
        }
        if (method === 'DELETE') {
          const [removed] = db.tasks.splice(idx, 1);
          logActivity(actor.name, 'task', `Deleted task "${removed.title}"`);
          saveDb();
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
        logActivity(actor.name, 'vault', `Added vault record "${item.title}"`);
        saveDb();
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
          logActivity(actor.name, 'vault', `Updated vault record "${v.title}"`);
          saveDb();
          return sendJson(res, 200, v);
        }
        if (method === 'DELETE') {
          const [removed] = db.vault.splice(idx, 1);
          logActivity(actor.name, 'vault', `Removed vault record "${removed.title}"`);
          saveDb();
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
        logActivity(actor.name, 'batch', `Added hardware slot ${unit.unit}`);
        saveDb();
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
        logActivity(actor.name, 'batch', `Updated ${unit.unit} → ${unit.stage.toUpperCase()}${unit.paid ? ' [PAID]' : ''}`);
        saveDb();
        return sendJson(res, 200, unit);
      }

      // Launch Gate checklist
      if (pathname === '/api/gate' && method === 'POST') {
        const body = await readBody(req);
        const label = str(body.label, 180);
        if (!label) return sendJson(res, 400, { error: 'Checklist label required.' });
        const item = {
          id: makeId('g'),
          label,
          owner: str(body.owner || actor.name, 40) || actor.name,
          done: false,
        };
        db.launchGate.push(item);
        logActivity(actor.name, 'gate', `Added launch check: "${label}"`);
        saveDb();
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
          logActivity(actor.name, 'gate', `${item.done ? 'Checked' : 'Reopened'} gate: "${item.label}"`);
          saveDb();
          return sendJson(res, 200, item);
        }
        if (method === 'DELETE') {
          const [removed] = db.launchGate.splice(idx, 1);
          logActivity(actor.name, 'gate', `Removed gate item "${removed.label}"`);
          saveDb();
          return sendJson(res, 200, { ok: true, id });
        }
      }

      // Decisions log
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
        logActivity(actor.name, 'decision', `Logged decision: "${decision}"`);
        saveDb();
        return sendJson(res, 201, item);
      }

      const decMatch = pathname.match(/^\/api\/decisions\/([^/]+)$/);
      if (decMatch && method === 'DELETE') {
        const id = safeDecode(decMatch[1]);
        if (id === null) return sendJson(res, 400, { error: 'Invalid ID.' });
        const idx = db.decisions.findIndex((d) => d.id === id);
        if (idx === -1) return sendJson(res, 404, { error: 'Decision not found.' });
        const [removed] = db.decisions.splice(idx, 1);
        logActivity(actor.name, 'decision', `Deleted decision "${removed.decision}"`);
        saveDb();
        return sendJson(res, 200, { ok: true, id });
      }

      // Subsystems status update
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
        logActivity(actor.name, 'system', `Subsystem ${sub.name} → ${sub.status.toUpperCase()} (${sub.metric})`);
        saveDb();
        return sendJson(res, 200, sub);
      }

      // Specs update (admin only for core numbers)
      if (pathname === '/api/specs' && method === 'PUT') {
        if (!actor.isAdmin) return sendJson(res, 403, { error: 'Admin only.' });
        const body = await readBody(req);
        if (body.cogsEur !== undefined) db.specs.cogsEur = num(body.cogsEur, db.specs.cogsEur, 1, 500);
        if (body.launchPriceEur !== undefined) db.specs.launchPriceEur = num(body.launchPriceEur, db.specs.launchPriceEur, 1, 1000);
        if (body.regularPriceEur !== undefined) db.specs.regularPriceEur = num(body.regularPriceEur, db.specs.regularPriceEur, 1, 1000);
        if (body.vatRatePct !== undefined) db.specs.vatRatePct = num(body.vatRatePct, db.specs.vatRatePct, 0, 50);
        logActivity(actor.name, 'specs', 'Updated canonical pricing/COGS specs.');
        saveDb();
        return sendJson(res, 200, db.specs);
      }

      sendJson(res, 404, { error: 'API endpoint not found.' });
    } catch (err) {
      const status = err.status || 500;
      const message = status >= 500 ? 'Server error.' : (err.message || 'Invalid request.');
      sendJson(res, status, { error: message });
    }
  });

  return { server, inviteCode, dataDir, dbPath };
}

const isMain = process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url);
if (isMain) {
  const port = Number(process.env.PORT || 3040);
  const host = process.env.HOST || '127.0.0.1';
  const { server, inviteCode, dataDir } = createHqServer();
  server.listen(port, host, () => {
    console.log('');
    console.log('====================================================');
    console.log('  offhours HQ // NOCTIS JARVIS x XP Control Center');
    console.log('====================================================');
    console.log(`  URL:         http://${host}:${port}`);
    console.log(`  Data dir:    ${dataDir}`);
    console.log(`  Invite code: ${inviteCode}`);
    console.log('  (First user who registers becomes Admin.)');
    console.log('====================================================');
    console.log('');
  });
}
