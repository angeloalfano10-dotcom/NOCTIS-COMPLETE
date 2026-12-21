import { apply, UserError } from './model.js';

const MAX_BODY = 16 * 1024;
// The company website shows the HQ at /employee and passes its requests through to here.
const FRONTS = ['offhours.tech', 'www.offhours.tech'];

async function readJson(req) {
  if (req.body && typeof req.body === 'object' && !Buffer.isBuffer(req.body)) return req.body;
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY) throw new UserError('That is too long.', 413);
    chunks.push(chunk);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');
  } catch {
    throw new UserError('Bad request.');
  }
}

function sameOrigin(req) {
  const origin = req.headers.origin;
  if (!origin) return true;
  try {
    const { host } = new URL(origin);
    return host === req.headers.host || FRONTS.includes(host);
  } catch { return false; }
}

export function createHandler(store) {
  return async function handler(req, res) {
    const send = (status, data) => {
      res.statusCode = status;
      res.setHeader('Content-Type', 'application/json; charset=utf-8');
      res.setHeader('Cache-Control', 'no-store');
      res.setHeader('X-Robots-Tag', 'noindex');
      res.end(JSON.stringify(data));
    };
    try {
      const pathname = new URL(req.url, 'http://x').pathname.replace(/^\/employee(?=\/)/, '');
      if (pathname === '/api/state' && req.method === 'GET') return send(200, await store.load());
      if (pathname === '/api/action' && req.method === 'POST') {
        // Requiring JSON plus a matching origin stops other websites submitting changes.
        if (!sameOrigin(req) || !String(req.headers['content-type']).startsWith('application/json')) throw new UserError('Not allowed.', 403);
        const body = await readJson(req);
        return send(200, await store.update((s) => apply(s, body?.who, body?.action, new Date().toISOString())));
      }
      return send(404, { error: 'Not found.' });
    } catch (err) {
      if (!(err instanceof UserError)) console.error(err);
      return send(err.status || 500, { error: err instanceof UserError ? err.message : 'Something broke on the server.' });
    }
  };
}
