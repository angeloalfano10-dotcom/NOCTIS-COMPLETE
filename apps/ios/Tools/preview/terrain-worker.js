import { terrain, alpsMesh } from './terrain.js';
onmessage = async ({ data: { id, night, size } }) => { const g = night ? terrain(night, size) : alpsMesh(Float32Array.from(new Uint16Array(await (await fetch(new URL('./alps.bin', import.meta.url))).arrayBuffer()), v => v / 8192)); postMessage({ id, g }, [g.position.buffer, g.normal.buffer, g.data.buffer, g.index.buffer]) };
