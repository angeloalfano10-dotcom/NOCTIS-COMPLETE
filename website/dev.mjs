// Local preview: serves public/ with clean URLs. Run: node dev.mjs  (then open http://localhost:3010)
// Nothing is cached, so a reload always shows the files as they are now. Byte ranges are served, which
// Safari needs before it will play (or scrub) a film.
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
const root = resolve(fileURLToPath(new URL('.', import.meta.url)), 'public');
const types = { '.html': 'text/html; charset=utf-8', '.css': 'text/css', '.js': 'text/javascript', '.webp': 'image/webp', '.jpg': 'image/jpeg', '.png': 'image/png', '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.woff2': 'font/woff2', '.glb': 'model/gltf-binary', '.json': 'application/json', '.webmanifest': 'application/manifest+json', '.mp4': 'video/mp4', '.txt': 'text/plain; charset=utf-8', '.xml': 'application/xml; charset=utf-8' };
createServer(async (req, res) => {
  const url = new URL(req.url, 'http://x');
  if (url.pathname === '/api/waitlist' && req.method === 'GET' && url.searchParams.get('public') === 'config') { res.writeHead(200, { 'content-type': 'application/json' }); return res.end('{"turnstileSiteKey":null}'); }
  if (url.pathname === '/api/waitlist' && req.method === 'POST') { res.writeHead(200, { 'content-type': 'application/json' }); return res.end('{"ok":true}'); }
  if (url.pathname === '/api/preorder' && req.method === 'GET' && url.searchParams.get('public') === 'config') { res.writeHead(200, { 'content-type': 'application/json' }); return res.end('{"turnstileSiteKey":null}'); }
  if (url.pathname === '/api/preorder' && req.method === 'GET' && url.searchParams.get('public') === 'count') { res.writeHead(200, { 'content-type': 'application/json' }); return res.end('{"count":0}'); }
  if (url.pathname === '/api/preorder' && req.method === 'POST') { res.writeHead(200, { 'content-type': 'application/json' }); return res.end('{"ok":true,"already":false,"total":80,"confirmation":"unavailable"}'); }
  let decoded;
  try { decoded = decodeURIComponent(url.pathname); } catch { res.writeHead(400, { 'content-type': 'text/plain; charset=utf-8' }); return res.end('Bad Request'); }
  if (decoded.includes('\0')) { res.writeHead(400, { 'content-type': 'text/plain; charset=utf-8' }); return res.end('Bad Request'); }
  let rel = decoded.replace(/^[/\\]+/, '');
  if (!rel) rel = 'index.html'; else if (!extname(rel)) rel += '.html';
  const filePath = resolve(root, rel);
  if (filePath !== root && !filePath.startsWith(root + sep)) {
    res.writeHead(403, { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' });
    return res.end('Forbidden');
  }
  try {
    const body = await readFile(filePath);
    const head = { 'content-type': types[extname(filePath)] || 'application/octet-stream', 'cache-control': 'no-store', 'accept-ranges': 'bytes' };
    const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range || '');
    if (range && (range[1] || range[2])) {
      const start = range[1] ? +range[1] : Math.max(0, body.length - +range[2]);
      const end = range[1] && range[2] ? Math.min(+range[2], body.length - 1) : body.length - 1;
      if (start > end || start >= body.length) { res.writeHead(416, { 'content-range': `bytes */${body.length}` }); return res.end(); }
      res.writeHead(206, { ...head, 'content-range': `bytes ${start}-${end}/${body.length}`, 'content-length': end - start + 1 });
      return res.end(body.subarray(start, end + 1));
    }
    res.writeHead(200, { ...head, 'content-length': body.length }); res.end(body);
  } catch { res.writeHead(404, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); res.end(await readFile(join(root, '404.html'))); }
}).listen(3010, () => console.log('http://localhost:3010'));
