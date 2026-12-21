// Stand-in for Vercel Blob (same get/put behaviour we rely on), for local runs and tests.
export function memoryBlob(initial = {}) {
  const files = new Map(Object.entries(initial).map(([k, v]) => [k, { body: JSON.stringify(v), etag: '1' }]));
  let version = 1;
  return {
    files,
    async get(pathname) {
      const f = files.get(pathname);
      return f ? { statusCode: 200, stream: new Response(f.body).body, blob: { etag: f.etag } } : null;
    },
    async put(pathname, body, { allowOverwrite, ifMatch } = {}) {
      const f = files.get(pathname);
      if (f && !allowOverwrite) throw new Error('This blob already exists');
      if (ifMatch && f?.etag !== ifMatch) throw Object.assign(new Error('Precondition failed: ETag mismatch'), { name: 'BlobPreconditionFailedError' });
      const etag = String(++version);
      files.set(pathname, { body, etag });
      return { etag };
    },
  };
}
