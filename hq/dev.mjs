// Local server with in-memory data. Nothing here touches the real database.
import http from 'node:http';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createStore } from './lib/store.js';
import { createHandler } from './lib/http.js';
import { memoryBlob } from './lib/memory-blob.js';

const root = path.join(path.dirname(fileURLToPath(import.meta.url)), 'public');
const types = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.png': 'image/png', '.jpg': 'image/jpeg', '.mp3': 'audio/mpeg' };
// Optional: node dev.mjs path/to/old-db.json  starts from a copy of old data.
const seed = process.argv[2] ? { 'hq/db.json': JSON.parse(await readFile(process.argv[2], 'utf8')) } : {};
const api = createHandler(createStore(memoryBlob(seed), { path: 'hq/v2.json' }));
const { headers } = JSON.parse(await readFile(new URL('./vercel.json', import.meta.url))).headers[0];

http.createServer(async (req, res) => {
  req.url = req.url.replace(/^\/employee(?=\/|$)/, '') || '/';
  if (req.url.startsWith('/api/')) return api(req, res);
  const file = path.join(root, decodeURIComponent(new URL(req.url, 'http://x').pathname).replace(/\/$/, '/index.html'));
  if (!file.startsWith(root + path.sep)) return res.writeHead(403).end();
  try {
    const body = await readFile(file);
    for (const h of headers) res.setHeader(h.key, h.value);
    res.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream' }).end(body);
  } catch {
    res.writeHead(404).end('Not found');
  }
}).listen(Number(process.env.PORT) || 3040, '127.0.0.1', () => console.log('offhours XP on http://localhost:3040'));
