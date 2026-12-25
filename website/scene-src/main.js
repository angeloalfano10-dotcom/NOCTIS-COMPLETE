// NOCTIS in real time: the real printed-case files, a marble plastic shader, lamp and window light, and a live screen.
import {
  WebGLRenderer, Scene, PerspectiveCamera, Group, Mesh, PlaneGeometry, CircleGeometry, MeshStandardMaterial, MeshPhysicalMaterial, MeshBasicMaterial,
  SpotLight, HemisphereLight, DirectionalLight, Color, Vector3, CanvasTexture, SRGBColorSpace, PCFSoftShadowMap, NeutralToneMapping,
  PMREMGenerator, BoxGeometry, BackSide, AdditiveBlending, BufferAttribute, Raycaster, Vector2,
} from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { MeshoptDecoder } from 'three/examples/jsm/libs/meshopt_decoder.module.js';
import { Screen } from './screen.js';

const breathe = () => new Promise(r => setTimeout(r)); // lets the page answer between the heavy steps of building the scene
const lerp = (a, b, t) => a + (b - a) * t, clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v)), rad = d => d * Math.PI / 180;

function marble() {
  const m = new MeshStandardMaterial({ color: '#e4e2de', roughness: .55 });
  m.onBeforeCompile = s => {
    s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nvarying vec3 vP;').replace('#include <begin_vertex>', '#include <begin_vertex>\nvP=position;');
    s.fragmentShader = s.fragmentShader.replace('#include <common>', `#include <common>
      varying vec3 vP;
      vec3 h3(vec3 p){p=fract(p*vec3(.1031,.1030,.0973));p+=dot(p,p.yxz+33.33);return fract((p.xxy+p.yxx)*p.zyx);}
      float fleck(vec3 p,float keep,float size){p-=.5;vec3 i=floor(p),f=fract(p);float o=0.;
        for(int x=0;x<=1;x++)for(int y=0;y<=1;y++)for(int z=0;z<=1;z++){vec3 g=vec3(x,y,z),r=h3(i+g+7.);if(r.x>keep)continue;vec3 d=g+(r.yzx-.5)*.5+.0-f;d.z*=1.5+r.z;d.xy*=mat2(.8,.6,-.6,.8);d.x*=1.+r.y;float q=length(d);o=max(o,1.-smoothstep(size*r.z*.75,size*r.z+.07,q));}return o;}`)
      .replace('#include <color_fragment>', `#include <color_fragment>
      float fw=length(fwidth(vP))*.7;
      float a=fleck(vP*62.,.36,.42)*clamp(1.6-fw*62.,0.,1.), b=fleck(vP*128.+9.,.5,.44)*clamp(1.5-fw*128.,.0,1.)*.85;
      diffuseColor.rgb=mix(diffuseColor.rgb,vec3(.055,.056,.062),max(a*.86,b*.7));`);
  };
  return m;
}

// A studio of soft boxes, baked once for reflections
function studio(renderer) {
  const sc = new Scene(); sc.add(new Mesh(new BoxGeometry(20, 12, 20), new MeshBasicMaterial({ color: '#0d0f16', side: BackSide })));
  const box = (w, h, x, y, z, c, k) => { const m = new Mesh(new PlaneGeometry(w, h), new MeshBasicMaterial({ color: new Color(c).multiplyScalar(k) })); m.material.side = 2; m.position.set(x, y, z); m.lookAt(0, 0, 0); sc.add(m); };
  box(7, 4, -7, 4, 5, '#ffe7cf', 5); box(3, 7, 8, 2, 2, '#cfdcff', 5); box(9, 5, 0, 5.8, -1, '#ffffff', 2.4); box(10, 1.2, 0, 2.5, 9.5, '#ffffff', 1.4);
  const g = new PMREMGenerator(renderer), t = g.fromScene(sc, .035).texture; g.dispose(); return t;
}

// The window: panes and curtain edges, projected by the sun
function windowCookie() {
  const c = document.createElement('canvas'); c.width = c.height = 512; const g = c.getContext('2d');
  g.fillStyle = '#000'; g.fillRect(0, 0, 512, 512); g.filter = 'blur(5px)'; g.fillStyle = '#fff';
  for (let x = 0; x < 3; x++) for (let y = 0; y < 4; y++) g.fillRect(62 + x * 134, 20 + y * 120, 118, 104);
  g.filter = 'blur(12px)'; g.globalAlpha = .75; g.fillStyle = '#000';
  for (let i = 0; i < 34; i++) { g.save(); g.translate(360 + Math.sin(i * 7.3) * 120, 80 + Math.cos(i * 4.1) * 90 + i * 5); g.rotate(i * 1.7); g.beginPath(); g.ellipse(0, 0, 24, 7, 0, 0, 7); g.fill(); g.restore(); }
  const t = new CanvasTexture(c); t.colorSpace = SRGBColorSpace; return t;
}
function radial(stops, s = 256) { const c = document.createElement('canvas'); c.width = c.height = s; const g = c.getContext('2d'), r = g.createRadialGradient(s / 2, s / 2, 0, s / 2, s / 2, s / 2); stops.forEach(([o, v]) => r.addColorStop(o, v)); g.fillStyle = r; g.fillRect(0, 0, s, s); return new CanvasTexture(c); }

const EXPLODE = { Front: .62, Glass: .3, Screen: .3, Module: .3, Hub: -.02, Light: -.12, Temp: -.12, Speaker: -.3, Motor: -.3, Back: -.72, Usb: -1.18, Screws: 0 };
export const BASE = { az: -24, el: 9, dist: 3.5, ty: .44, sx: 0, sy: 0, dawn: 0, day: 0, lamp: 1, sun: -30, explode: 0, shake: 0, level: 1, table: 1 };

export async function createNoctis(canvas, { model = '/models/noctis-v2.glb?v=2', reduced = false, drag = true, onFrame, onSlow, small = false } = {}) {
  const renderer = new WebGLRenderer({ canvas, antialias: true, alpha: true, powerPreference: 'high-performance' });
  renderer.toneMapping = NeutralToneMapping; renderer.outputColorSpace = SRGBColorSpace; renderer.shadowMap.enabled = true; renderer.shadowMap.type = PCFSoftShadowMap; renderer.shadowMap.autoUpdate = false;
  const scene = new Scene(), cam = new PerspectiveCamera(26, 1, .1, 40), dev = new Group(); scene.add(dev);
  await breathe(); scene.environment = studio(renderer); await breathe();
  const screen = new Screen(); try { await Promise.race([Promise.all([300, 600, 700].map(w => document.fonts.load(`${w} 40px Manrope`))), new Promise(r => setTimeout(r, 1500))]); } catch { /* system font */ }

  const gltf = await new GLTFLoader().setMeshoptDecoder(MeshoptDecoder).loadAsync(model);
  const parts = {}, mats = {
    marble: marble(), module: new MeshStandardMaterial({ color: '#d9dade', roughness: .5 }), glass: new MeshPhysicalMaterial({ color: '#09090b', emissive: '#17171a', roughness: .12, clearcoat: 1, clearcoatRoughness: .04, envMapIntensity: .8 }),
    pcb: new MeshStandardMaterial({ color: '#0f4a33', roughness: .5 }), black: new MeshStandardMaterial({ color: '#0b0b0d', roughness: .42 }), metal: new MeshStandardMaterial({ color: '#b9bcc4', roughness: .28, metalness: 1 }), speaker: new MeshStandardMaterial({ color: '#17181c', roughness: .6, metalness: .2 }),
  };
  await breathe(); gltf.scene.updateMatrixWorld(true);
  gltf.scene.traverse(o => {
    if (!o.isMesh) return;
    const g = o.geometry; for (const k of Object.keys(g.attributes)) { const a = g.attributes[k], f = new Float32Array(a.count * a.itemSize); for (let i = 0; i < a.count; i++) for (let j = 0; j < a.itemSize; j++) f[i * a.itemSize + j] = a.getComponent(i, j); g.setAttribute(k, new BufferAttribute(f, a.itemSize)); }
    g.applyMatrix4(o.matrixWorld);
    let n = o; while (n && !(n.name in EXPLODE)) n = n.parent; const name = n ? n.name : o.name;
    const m = new Mesh(g, name === 'Screen' ? new MeshBasicMaterial({ map: screen.tex, opacity: .94, transparent: true, depthWrite: false, toneMapped: false }) : mats[o.material.name] || mats.black);
    if (name === 'Screen') { g.computeBoundingBox(); const b = g.boundingBox, q = g.attributes.position, uv = new Float32Array(q.count * 2); for (let i = 0; i < q.count; i++) { uv[i * 2] = (q.getX(i) - b.min.x) / (b.max.x - b.min.x); uv[i * 2 + 1] = (q.getY(i) - b.min.y) / (b.max.y - b.min.y); } g.setAttribute('uv', new BufferAttribute(uv, 2)); } m.name = name; m.castShadow = name !== 'Screen' && name !== 'Glass'; m.receiveShadow = name !== 'Screen'; if (name === 'Glass') { m.material.polygonOffset = true; m.material.polygonOffsetFactor = -1; } dev.add(m); parts[name] = m;
  });
  for (const n of ['Light', 'Temp']) if (parts[n]) { dev.remove(parts[n]); delete parts[n]; }   // the base version has no room sensors
  const inner = ['Module', 'Hub', 'Speaker', 'Motor'].map(n => parts[n]).filter(Boolean);

  const table = new Mesh(new CircleGeometry(4.2, 64), new MeshStandardMaterial({ color: '#2a2018', roughness: .55, transparent: true, alphaMap: radial([[0, '#fff'], [.26, '#fff'], [.5, '#8a8a8a'], [.78, '#1e1e1e'], [1, '#000']]), envMapIntensity: .5 }));
  table.rotation.x = -Math.PI / 2; table.position.y = -.002; table.receiveShadow = true; scene.add(table);
  const contact = new Mesh(new PlaneGeometry(1.5, 1.4), new MeshBasicMaterial({ color: '#000', transparent: true, depthWrite: false, alphaMap: radial([[0, '#fff'], [.45, '#bbb'], [.72, '#2a2a2a'], [1, '#000']]) })); contact.rotation.x = -Math.PI / 2; contact.position.y = .002; scene.add(contact);

  const sm = small ? 1024 : 2048;
  const lamp = new SpotLight('#fff0e2', 0, 12, .56, 1, 1.6); lamp.position.set(-2.6, 2.6, 1.9); lamp.target.position.set(0, .3, 0); lamp.castShadow = true;
  const sun = new SpotLight('#ffd2a2', 0, 16, .3, .25, .4); sun.position.set(4.6, 2.6, 3.6); sun.target.position.set(0, .3, 0); sun.castShadow = true; sun.map = windowCookie();
  for (const l of [lamp, sun]) { l.shadow.mapSize.set(sm, sm); l.shadow.bias = -.0006; l.shadow.normalBias = .012; l.shadow.radius = 5; l.shadow.camera.near = 1; l.shadow.camera.far = 12; scene.add(l, l.target); }
  const hemi = new HemisphereLight('#6f8cff', '#120d0a', .3), rim = new DirectionalLight('#6f8cff', .5), face = new Mesh(new PlaneGeometry(1.7, 1.5), new MeshBasicMaterial({ color: '#aebcff', transparent: true, depthWrite: false, blending: AdditiveBlending, alphaMap: radial([[0, '#fff'], [.35, '#777'], [.7, '#181818'], [1, '#000']]) })); rim.position.set(3.4, .7, -1.6); face.rotation.x = -Math.PI / 2; face.position.set(0, .004, .78); scene.add(hemi, rim, face);

  const cur = { ...BASE }, to = { ...BASE }; let W = 1, H = 1, visible = true, raf = 0, last = 0, spin = 0, spinTo = 0, px = 0, py = 0, mx = 0, my = 0, dead = false, slow = 0, lastDpr = 0, shKey = '', ready = false, born = performance.now(), dpr = Math.min(devicePixelRatio || 1, small ? 1.6 : 1.75);
  const cA = new Color(), mixc = (t, a, b, c) => cA.set(a).lerp(new Color(b), clamp(t * 2)).lerp(new Color(c), clamp(t * 2 - 1));
  function size() { const r = canvas.getBoundingClientRect(), w = Math.max(1, Math.round(r.width)), h = Math.max(1, Math.round(r.height)); if (w === W && h === H && dpr === lastDpr) return false; W = w; H = h; lastDpr = dpr; renderer.setPixelRatio(dpr); renderer.setSize(W, H, false); cam.aspect = W / H; return true; }
  const v = new Vector3();
  let drawn = [], drew = false, crawl = 0;
  // Draws only when something moved. Outside the loop (resize, scroll setup) it always draws.
  function step(dt, now, force = true) {
    const k = reduced ? 1 : 1 - Math.exp(-dt * 7); for (const n in to) cur[n] = lerp(cur[n], to[n], k);
    mx = lerp(mx, px, 1 - Math.exp(-dt * 4)); my = lerp(my, py, 1 - Math.exp(-dt * 4)); if (!dragging) spinTo *= Math.exp(-dt * .9); spin = lerp(spin, spinTo, 1 - Math.exp(-dt * 8));
    const p = reduced ? 0 : 1, az = rad(cur.az + spin + mx * 5 * p), el = rad(cur.el - my * 2.5 * p), d = cur.dist;
    cam.position.set(Math.sin(az) * Math.cos(el) * d, cur.ty + Math.sin(el) * d, Math.cos(az) * Math.cos(el) * d); cam.lookAt(0, cur.ty, 0);
    cam.setViewOffset(W, H, -cur.sx * W, -cur.sy * H, W, H); cam.updateProjectionMatrix();
    const e = cur.explode; for (const n in parts) parts[n].position.z = (EXPLODE[n] || 0) * e; inner.forEach(o => { o.visible = e > .01; }); face.position.z = .78 + .6 * e; if (parts.Screws) parts.Screws.visible = e < .02;
    const j = reduced ? 0 : cur.shake; dev.position.x = Math.sin(now * .09) * .0035 * j; dev.rotation.y = Math.sin(now * .071) * .003 * j;
    const dn = cur.dawn, dy = cur.day;
    lamp.intensity = 27 * cur.lamp; sun.intensity = lerp(0, lerp(56, 25, dy), dn); sun.color.copy(mixc(dy, '#ff9d58', '#ffd0a4', '#fffaf2'));
    const sa = rad(lerp(cur.sun, 36, 0)); sun.position.set(Math.cos(sa) * 5.4 * .75 + 1, 1.7 + 1.7 * dy, 4.2 + Math.sin(sa) * 1.2);
    hemi.intensity = lerp(lerp(.75, 1, dn), 1.5, dy); hemi.color.copy(mixc(Math.max(dn * .5, dy), '#5a74e0', '#c5b4e6', '#e9f0ff')); hemi.groundColor.copy(mixc(dy, '#120d0a', '#4a3a34', '#c9c4bd'));
    scene.environmentIntensity = lerp(lerp(.16, .3, dn), .5, dy); rim.intensity = lerp(1.5, .7, dy); face.material.opacity = .13 * cur.level * (1 - dn) * (.4 + .6 * cur.lamp);
    table.material.color.copy(mixc(Math.max(dn * .45, dy), '#4d4340', '#8d7268', '#dfe3ee')); table.material.opacity = cur.table; table.visible = cur.table > .01; contact.material.opacity = .62 * cur.table * (1 - clamp(e * 1.6)); 
    parts.Screen.material.color.setScalar(cur.level);
    screen.aim.x = clamp(px * 1.15 - Math.sin(rad(cur.az + spin)) * .9, -1, 1); screen.aim.y = clamp(py * .9, -1, 1); const face2 = screen.update(dt);
    const sk = [cur.sun, cur.explode, dn, dy, cur.lamp].map(n => n.toFixed(2)).join() + (j ? now : ''); if (sk !== shKey) { shKey = sk; renderer.shadowMap.needsUpdate = true; }
    const state = [spin, mx, my, W, H, lastDpr]; for (const n in cur) state.push(cur[n]);
    if (!force && !face2 && !j && state.every((x, i) => Math.abs(x - drawn[i]) < 1e-4)) return false;
    drawn = state; if (ready) onFrame?.(cur, now); renderer.render(scene, cam); return true;
  }
  function loop(now) {
    raf = 0; if (dead || !visible) return; const dt = Math.min(.05, (now - last) / 1000 || .016); 
    if (now - last > 34 && now - born > 4000) slow++; else slow = Math.max(0, slow - .5); if (slow > 40 && dpr > 1) { dpr = Math.max(1, dpr - .35); slow = 0; size(); }
    // Still crawling (under 9 frames a second) once it has settled: try low resolution, then hand back to the still picture.
    const gap = now - last; if (drew && !document.hidden && now - born > 3000 && gap < 3000) crawl = gap > 110 ? crawl + 1 : Math.max(0, crawl - 1);
    if (onSlow && crawl > 12) { crawl = 0; if (dpr > 1) { dpr = 1; size(); } else { dead = true; onSlow(); return; } }
    last = now; drew = step(dt, now, false); raf = requestAnimationFrame(loop);
  }
  const wake = () => { if (!raf && visible && !dead) { last = performance.now(); raf = requestAnimationFrame(loop); } };
  let dragging = false, sx0 = 0, sp0 = 0, moved = 0; const ray = new Raycaster(), v2 = new Vector2();
  addEventListener('pointermove', e => { if (e.pointerType === 'touch' && !dragging) return; px = e.clientX / innerWidth * 2 - 1; py = e.clientY / innerHeight * 2 - 1; if (dragging) { spinTo = sp0 - (e.clientX - sx0) * .32; moved += Math.abs(e.movementX || 0); } }, { passive: true });
  const hit = e => { const r = canvas.getBoundingClientRect(); v2.set((e.clientX - r.left) / W * 2 - 1, -(e.clientY - r.top) / H * 2 + 1); ray.setFromCamera(v2, cam); return ray.intersectObjects([parts.Front, parts.Glass, parts.Back], false).length > 0; };
  const api = {
    screen, parts, cam, to, cur, wake, renderer,
    set(o) { Object.assign(to, o); wake(); }, jump(o) { Object.assign(to, o); Object.assign(cur, to); },
    hit, startDrag(e) { if (!drag) return; dragging = true; moved = 0; sx0 = e.clientX; sp0 = spinTo; }, endDrag() { dragging = false; return moved; }, poke() { screen.poke = 1; },
    project(name, off = [0, 0, 0]) { const o = parts[name]; o.geometry.boundingBox || o.geometry.computeBoundingBox(); o.geometry.boundingBox.getCenter(v); v.x += off[0]; v.y += off[1]; v.z += off[2]; v.add(o.position).project(cam); return [(v.x + 1) / 2 * W, (1 - v.y) / 2 * H, v.z]; },
    show(on) { visible = on; if (on) wake(); }, resize: size, render: () => step(.016, performance.now()),
    settle(n = 90) { for (let i = 0; i < n; i++) step(.03, i * 30); },
  };
  // Resizing clears the canvas, so draw again in the same frame. Otherwise it blinks.
  new ResizeObserver(() => { if (size() && !dead) step(0.001, performance.now()); }).observe(canvas); size();
  document.addEventListener('visibilitychange', () => { if (!document.hidden) wake(); });
  canvas.addEventListener('webglcontextlost', e => { e.preventDefault(); dead = true; });
  canvas.addEventListener('webglcontextrestored', () => { dead = false; shKey = ''; scene.environment = studio(renderer); wake(); });
  await breathe(); await renderer.compileAsync(scene, cam);
  // draw every part once now, in daylight and pulled apart, so nothing has to load halfway through a scroll
  api.jump({ explode: 1, dawn: 1, day: .5 }); step(.001, 0); await breathe(); api.jump({ ...BASE }); step(.001, 0);
  ready = true; wake(); return api;
}
