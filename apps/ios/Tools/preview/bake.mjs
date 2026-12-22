// Works out the Alps once and keeps them: node bake.mjs
import { writeFileSync } from 'node:fs';
import { alpsHeights } from './terrain.js';
writeFileSync(new URL('./alps.bin', import.meta.url), Buffer.from(Uint16Array.from(alpsHeights(), v => Math.min(65535, v * 8192)).buffer));
