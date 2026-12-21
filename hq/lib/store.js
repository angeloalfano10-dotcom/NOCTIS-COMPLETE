// One JSON file in Vercel Blob. Writes are conditional on the version read, so two people saving at once both count.
import { emptyState, migrate, UserError } from './model.js';
import { upgrade } from './plan.js';

const CACHE_MS = 30_000;
const OLD_PATH = 'hq/db.json';

export function createStore(blob, { path, clock = () => Date.now() }) {
  let cache = null; // { state, etag, at }
  let lastBackupDay = null;

  async function read(pathname) {
    // Ask for an uncompressed copy: compressed replies carry a "weak" version tag that conditional saves reject.
    const res = await blob.get(pathname, { access: 'private', useCache: false, headers: { 'accept-encoding': 'identity' } }).catch((err) => {
      if (/not.?found|404/i.test(`${err?.name} ${err?.message}`)) return null;
      throw new UserError('The server cannot reach the saved data. Try again in a minute.', 503);
    });
    if (!res || res.statusCode === 404) return null;
    if (res.statusCode !== 200 || !res.stream) throw new UserError('The server cannot reach the saved data. Try again in a minute.', 503);
    return { data: JSON.parse(await new Response(res.stream).text()), etag: res.blob?.etag?.replace(/^W\//, '') };
  }

  const write = (pathname, state, options) =>
    blob.put(pathname, JSON.stringify(state), { access: 'private', addRandomSuffix: false, contentType: 'application/json', ...options });

  async function fresh() {
    let found = await read(path);
    if (!found) {
      const now = new Date(clock()).toISOString();
      const old = await read(OLD_PATH); // read only; the old file is never written
      const state = old ? migrate(old.data, now) : emptyState(now);
      try {
        const saved = await write(path, state, { allowOverwrite: false });
        found = { data: state, etag: saved.etag };
      } catch (err) {
        found = await read(path); // someone else created it first
        if (!found) throw err;
      }
    }
    cache = { state: upgrade(found.data), etag: found.etag, at: clock() };
    return cache;
  }

  async function backup(state) {
    const day = new Date(clock()).toISOString().slice(0, 10);
    if (day === lastBackupDay) return;
    // Fails harmlessly if today's copy already exists.
    await write(path.replace(/\.json$/, `-backup-${day}.json`), state, { allowOverwrite: false }).catch(() => {});
    lastBackupDay = day;
  }

  return {
    async load() {
      if (cache && clock() - cache.at < CACHE_MS) return cache.state;
      return (await fresh()).state;
    },
    async update(change) {
      for (let attempt = 0; attempt < 5; attempt++) {
        const { state, etag } = await fresh();
        const next = change(state);
        await backup(state);
        try {
          const saved = await write(path, next, { allowOverwrite: true, ...(etag ? { ifMatch: etag } : {}) });
          cache = { state: next, etag: saved.etag, at: clock() };
          return next;
        } catch (err) {
          if (!/precondition|etag|412/i.test(`${err?.name} ${err?.message}`)) {
            throw new UserError('Could not save. Try again in a minute.', 503);
          }
        }
      }
      throw new UserError('Lots of people are saving at once. Try that again.', 409);
    },
  };
}
