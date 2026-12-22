// One place, never a cut: NOCTIS on a mirror lake, last night's range on the horizon, the real sky above. Every screen is only
// a different place to stand and a different time of day.
import * as THREE from 'three';
export const W = 402, H = 874, D = 144, clamp = (v, a, b) => Math.min(Math.max(v, a), b), mix = (a, b, t) => a + (b - a) * t, ease = (a, b, v) => { const t = clamp((v - a) / (b - a), 0, 1); return t * t * (3 - 2 * t) };
export const calm = matchMedia('(prefers-reduced-motion:reduce)').matches;
const all = new Set;
/** Everything that moves is one of these, so anything can be caught mid-flight. */
export class Spring { constructor(v, k = 170, d = 26) { this.v = this.to = v; this.s = 0; this.k = k; this.d = d; all.add(this) }
  step(dt) { if (calm) { this.v = this.to; return } for (let i = 0; i < 4; i++) { const h = dt / 4; this.s += ((this.to - this.v) * this.k - this.s * this.d) * h; this.v += this.s * h } if (Math.abs(this.s) < 1e-4 && Math.abs(this.to - this.v) < 1e-4) { this.v = this.to; this.s = 0 } }
  jump(v) { this.v = this.to = v; this.s = 0 } }
const S = (v, k = 60, d = 15) => new Spring(v, k, d);

/** The camera and the day. x, y, k: where NOCTIS's middle is on screen and how many points a centimetre takes; hor: the horizon. */
export const cam = { x: S(201), y: S(470), k: S(20), hor: S(430), z: S(0), poleY: S(157), dusk: S(620) };
export const day = S(1274, 26, 10), tail = S(1274, 9, 6); // minutes since yesterday's midnight; the tail is where the star trails begin
export const home = { house: S(0, 9, 6), eye: S(0, 150, 24), look: S(0, 90, 16), flash: S(0, 60, 10), art: S(0, 120, 22), x: S(0), big: S(2.6), rake: S(0), show: S(0, 40, 13), star: S(0, 30, 6) };
export const sway = { x: S(0, 40, 12), y: S(0, 40, 12) };

const SKY = `
uniform float uAlt,uRot,uTail,uT,uHor,uStar,uDawn;uniform vec2 uPole,uSun;uniform vec3 uClear;
float h1(float n){return fract(sin(n*127.1)*43758.5453);}
vec3 key(float a,vec3 n,vec3 b,vec3 d,vec3 r,vec3 y){return a<-8.?mix(n,b,smoothstep(-18.,-8.,a)):a<-2.?mix(b,d,smoothstep(-8.,-2.,a)):a<5.?mix(d,r,smoothstep(-2.,5.,a)):mix(r,y,smoothstep(5.,24.,a));}
vec3 stars(vec2 p){
  vec2 d=p-uPole;float r=length(d),a=atan(d.y,d.x),lo=min(uRot,uTail),len=min(abs(uRot-uTail),6.2);vec3 c=vec3(0.);float i0=floor(r/2.7);
  for(int i=-1;i<=1;i++){float ring=i0+float(i);if(ring<2.)continue;for(int j=0;j<4;j++){
    float id=ring*4.+float(j);if(h1(id+.11)>.12+ring*.0042)continue;
    float R=(ring+h1(id+.31))*2.7,st=h1(id+.71)*6.28318-lo-len,da=mod(a-st,6.28318),s=da<len?0.:min(da-len,6.28318-da)*R,m=pow(h1(id+.91),7.);
    float q=length(vec2(r-R,s)),z=.46+.62*m,tw=.8+.2*sin(uT*(1.5+3.*h1(id))+id);c+=mix(vec3(1.,.82,.66),vec3(.72,.83,1.),h1(id+.51))*exp(-q*q/(z*z))*(.13+1.1*m)*mix(tw,1.,min(1.,len*8.))/(1.+len*.9);}}
  return c+vec3(.9,.95,1.)*uStar*(exp(-r*r/2.4)*1.6+.16*exp(-r/9.));
}
/** p: points right of the left edge, and above the horizon. Linear light. */
vec3 sky(vec2 p){
  float h=max(p.y,0.)/430.;vec3 zen=key(uAlt,vec3(.0018,.0026,.0065),vec3(.006,.013,.042),vec3(.026,.05,.125),vec3(.06,.115,.23),vec3(.11,.23,.42)),
  mid=key(uAlt,vec3(.0035,.005,.012),vec3(.015,.026,.075),vec3(.115,.085,.15),vec3(.27,.2,.22),vec3(.26,.38,.52)),
  low=key(uAlt,vec3(.0075,.0105,.022),vec3(.075,.058,.1),vec3(.62,.2,.085),vec3(.88,.43,.18),vec3(.52,.58,.62));
  vec3 c=mix(low,mid,1.-exp(-h*5.2));c=mix(c,zen,smoothstep(.12,1.05,h));
  vec2 g=p-uSun;float up=smoothstep(-13.,-1.,uAlt)*(1.-smoothstep(9.,30.,uAlt)*.8);
  c+=up*(vec3(1.,.34,.1)*.55*exp(-length(g/vec2(190.,62.)))+vec3(1.,.5,.2)*.5*exp(-length(g/vec2(60.,46.))));
  float sd=length(g);c+=smoothstep(-2.4,-.6,uAlt)*vec3(1.,.74,.42)*(smoothstep(15.5,14.,sd)*1.5+.5*exp(-sd/15.));
  return c+stars(p)*(1.-smoothstep(-13.,-5.,uAlt))*smoothstep(26.,80.,p.y)*(1.-uClear.z*(1.-smoothstep(.75,1.15,length((p-uClear.xy)/vec2(185.,82.)))));
}
vec3 show(vec3 c){return mix(c*12.92,1.055*pow(max(c,vec3(0.)),vec3(1./2.4))-.055,step(.0031308,c));}
float grain(vec2 p){return fract(52.9829189*fract(dot(p,vec2(.06711056,.00583715))))-.5;}`;
const u = { uAlt: { value: -30 }, uRot: { value: 0 }, uTail: { value: 0 }, uT: { value: 0 }, uHor: { value: 430 }, uStar: { value: 0 }, uDawn: { value: 0 }, uPole: { value: new THREE.Vector2 }, uSun: { value: new THREE.Vector2 }, uClear: { value: new THREE.Vector3(201, 0, 0) }, uRes: { value: new THREE.Vector2 } };
const quad = m => { const q = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), m); q.frustumCulled = false; return q }, FLAT = 'void main(){gl_Position=vec4(position.xy,1.,1.);}';
const $ = s => document.querySelector(s);
const dpr = Math.min(devicePixelRatio, 2);

/* the sky is its own layer, so the clock can stand between it and the mountains */
const RS = new THREE.WebGLRenderer({ canvas: $('#sky'), antialias: false }); RS.setPixelRatio(dpr); RS.setSize(W, H, false); u.uRes.value.set(W * dpr, H * dpr);
const skyScene = new THREE.Scene, flatCam = new THREE.Camera;
skyScene.add(quad(new THREE.ShaderMaterial({ uniforms: u, vertexShader: FLAT, depthTest: false, depthWrite: false, toneMapped: false, fragmentShader: `uniform vec2 uRes;${SKY}
void main(){vec2 s=gl_FragCoord.xy/uRes*vec2(${W}.,${H}.);float y=${H}.-s.y;gl_FragColor=vec4(show(sky(vec2(s.x,uHor-y)))+grain(gl_FragCoord.xy)/200.,1.);}` })));

const R = new THREE.WebGLRenderer({ canvas: $('#stage'), antialias: true, alpha: true, premultipliedAlpha: true }); R.setPixelRatio(dpr); R.setSize(W, H, false); R.setClearColor(0, 0);
R.shadowMap.enabled = true; R.shadowMap.type = THREE.VSMShadowMap; R.toneMapping = THREE.NeutralToneMapping;
const gl = R.getContext(), front = gl.frontFace.bind(gl); let mirrored = false, face = gl.CCW; const turnFace = m => front(mirrored ? (m === gl.CW ? gl.CCW : gl.CW) : m); gl.frontFace = m => { face = m; turnFace(m) };
export const scene = new THREE.Scene; scene.fog = new THREE.Fog(0, 150, 300);
const eyeCam = new THREE.PerspectiveCamera(17, W / H, 5, 900), under = new THREE.PerspectiveCamera(17, W / H, 5, 900); under.matrixAutoUpdate = under.matrixWorldAutoUpdate = false;
const lake = new THREE.WebGLRenderTarget(W * 1.25, H * 1.25, { samples: 2, type: THREE.HalfFloatType });

/* the lake: still, until something touches it */
const drops = Array.from({ length: 12 }, () => new THREE.Vector4(0, 0, 99, 0)); let next = 0;
export function drop(x, z, amp = 1) { drops[next].set(x, z, 0, amp); next = (next + 1) % drops.length }
const wu = { ...u, uLake: { value: lake.texture }, uCam: { value: new THREE.Vector3 }, uPit: { value: 0 }, uK: { value: 20 }, uDrop: { value: drops }, uDusk: { value: 620 } };
const water = quad(new THREE.ShaderMaterial({ uniforms: wu, vertexShader: FLAT, depthTest: false, depthWrite: false, fragmentShader: `uniform vec2 uRes;uniform sampler2D uLake;uniform vec3 uCam;uniform float uPit,uK,uDusk;uniform vec4 uDrop[12];${SKY}
void main(){
  vec2 s=gl_FragCoord.xy/uRes*vec2(${W}.,${H}.);float y=${H}.-s.y,below=y-uHor;if(below<-.6)discard;
  vec3 d=vec3((s.x-201.)/uK/${D}.,(437.-y)/uK/${D}.,-1.);float c=cos(uPit),n=sin(uPit);d=vec3(d.x,d.y*c+d.z*n,-d.y*n+d.z*c);float t=uCam.y/max(-d.y,1e-4);vec2 w=uCam.xz+d.xz*t;float near=${D}./max(t,40.);
  vec2 sl=vec2(0.);float crest=0.;
  for(int i=0;i<12;i++){vec4 q=uDrop[i];if(q.z>6.||q.w==0.)continue;vec2 v=w-q.xy;float r=length(v)+.001,f=r-10.*q.z,e=exp(-f*f*.09)*exp(-q.z*.85)*q.w/(1.+r*.05)*smoothstep(0.,.12,q.z);sl+=v/r*sin(f*1.9)*e;crest+=cos(f*1.9)*e;}
  sl+=.02*near*vec2(sin(w.x*.5+w.y*.22+uT*.6)+.6*sin(w.x*-.3+w.y*.5-uT*.8),sin(w.y*.6+w.x*.3+uT*.7));
  vec2 off=vec2(sl.x*7.,sl.y*13.)*near*smoothstep(0.,40.,below+2.);
  vec2 at=vec2(s.x+off.x,max(below+off.y,0.));vec4 o=texture2D(uLake,vec2(at.x/${W}.,1.-(uHor+at.y)/${H}.));vec3 k=show(sky(at));
  vec3 obj=o.a>.003?show(toneMapping(o.rgb/o.a)):vec3(0.);vec3 col=mix(k,obj,o.a);float dip=1.-smoothstep(0.,1.,(y-uDusk+150.)/190.);
  col*=mix(.9,.62,smoothstep(0.,170.,below));col+=show(sky(vec2(s.x,8.)))*clamp(crest,0.,1.)*.22*near;col*=dip;
  gl_FragColor=vec4(col+grain(gl_FragCoord.xy)/220.,1.);gl_FragColor*=smoothstep(-.6,.6,below);
}` })); water.renderOrder = -10; water.material.premultipliedAlpha = true; scene.add(water);

/* light: the sun or the moon, and the whole sky */
const key = new THREE.SpotLight(0xffffff, 0, 0, .34, 1, 0); key.castShadow = true; key.shadow.mapSize.set(1024, 1024); key.shadow.radius = 5; key.shadow.blurSamples = 12; key.shadow.bias = -.0007; key.shadow.camera.near = 30; key.shadow.camera.far = 170;
const rim = new THREE.DirectionalLight(0xffffff, 1), rim2 = new THREE.DirectionalLight(0xffffff, .4), air = new THREE.HemisphereLight(0xffffff, 0, .1); rim.position.set(18, 11, -13); rim2.position.set(-16, 9, -16); scene.add(key, key.target, rim, rim2, air);
const C = c => new THREE.Color(c), LAMP = [[0, 0xc3ceff, .5], [300, 0xc3ceff, .5], [352, 0xb58fae, .5], [385, 0xff8a52, 1.05], [415, 0xffb482, 1.5], [560, 0xffe9d2, 1.35], [1020, 0xffd3a0, 1.1], [1110, 0xffa777, 1], [1180, 0x8f97d8, .5], [1240, 0xc3ceff, .5], [1440, 0xc3ceff, .5]].map(([m, c, i]) => ({ m, c: C(c), i }));
const lampCol = C(0), white = C(0xffffff); export const altitude = m => 40 * Math.sin((m - 390) / 1440 * Math.PI * 2);
const FOG = [[-18, .0062, .0088, .0185], [-8, .05, .043, .088], [-2, .4, .16, .1], [5, .62, .36, .2], [24, .45, .52, .58]];

/* NOCTIS */
export const turn = new THREE.Group; const body = new THREE.Group; body.position.z = .92; turn.add(body); scene.add(turn);
const speck = (() => { const c = document.createElement('canvas'); c.width = c.height = 1024; const g = c.getContext('2d'); g.fillStyle = '#dededa'; g.fillRect(0, 0, 1024, 1024); let s = 11; const r = () => (s = (s * 16807) % 2147483647) / 2147483647;
  for (let i = 0; i < 2200; i++) { const x = r() * 1024, y = r() * 1024, q = i < 1400 ? 1.2 + r() * 2.2 : 3 + r() * r() * 8, k = 80 + r() * 50 | 0; g.fillStyle = `rgb(${k},${k},${k + 3})`; g.beginPath(); for (let j = 0; j < 6; j++) { const a = j + r() * .6; g.lineTo(x + Math.cos(a) * q * (.5 + r() * .6), y + Math.sin(a) * q * (.4 + r() * .5)) } g.fill() }
  const t = new THREE.CanvasTexture(c); t.wrapS = t.wrapT = THREE.RepeatWrapping; t.colorSpace = THREE.SRGBColorSpace; t.anisotropy = 8; return t })();
const plastic = new THREE.MeshStandardMaterial({ map: speck, vertexColors: true, roughness: .72 }), eyeMat = new THREE.MeshBasicMaterial({ color: 0xf7f7f5, toneMapped: false, transparent: true, fog: false });
const face3 = new THREE.Group; face3.position.set(0, 4.734, 2.365); face3.rotation.x = -Math.PI / 18; body.add(face3);
const glass = new THREE.MeshPhysicalMaterial({ color: 0x030303, roughness: .3, specularIntensity: .02, clearcoat: .05, clearcoatRoughness: .08 }); face3.add(new THREE.Mesh(new THREE.PlaneGeometry(8.4, 8.27), glass));
const eyes = new THREE.Group; eyes.position.set(0, .12, .03); face3.add(eyes);
const pill = (w, h) => { const s = new THREE.Shape, r = w / 2, y = h / 2 - r; s.absarc(0, y, r, 0, Math.PI); s.absarc(0, -y, r, Math.PI, Math.PI * 2); return new THREE.ShapeGeometry(s, 24) };
const lids = [-1, 1].map(s => { const m = new THREE.Mesh(pill(1.079, 1.349), eyeMat); m.position.x = s * .8715; eyes.add(m); return m });
export const art = document.createElement('canvas'); art.width = art.height = 512; export const artTex = new THREE.CanvasTexture(art); artTex.colorSpace = THREE.SRGBColorSpace;
const artMat = new THREE.MeshBasicMaterial({ map: artTex, transparent: true, opacity: 0, toneMapped: false, depthWrite: false, fog: false }), artMesh = new THREE.Mesh(new THREE.PlaneGeometry(8.2, 8.07), artMat); artMesh.position.z = .05; face3.add(artMesh);
fetch('../../App/NOCTIS/Resources/Model/noctis-body.bin').then(r => { if (!r.ok) throw Error(r.status); return r.arrayBuffer() }).then(b => { // the printed case itself, as the app loads it
  const v = new DataView(b), n = v.getUint32(4, true), ni = v.getUint32(8, true), z = v.getUint32(12, true), pos = new Float32Array(b.slice(16, 16 + n * 12)), q = new Int8Array(b, 16 + n * 12, n * 4), nor = new Float32Array(n * 3), uv = new Float32Array(n * 2), col = new Float32Array(n * 3);
  for (let i = 0; i < n; i++) { const a = [q[i * 4] / 127, q[i * 4 + 1] / 127, q[i * 4 + 2] / 127], p = pos.subarray(i * 3, i * 3 + 3); nor.set(a, i * 3); const [x, y, w] = a.map(Math.abs); uv.set((x >= y && x >= w ? [p[2], p[1]] : y >= w ? [p[0], p[2]] : [p[0], p[1]]).map(t => t / 4), i * 2); const o = .1 + .9 * (q[i * 4 + 3] & 255) / 255; col.set([o, o, o], i * 3) }
  const g = new THREE.BufferGeometry; g.setAttribute('position', new THREE.BufferAttribute(pos, 3)); g.setAttribute('normal', new THREE.BufferAttribute(nor, 3)); g.setAttribute('uv', new THREE.BufferAttribute(uv, 2)); g.setAttribute('color', new THREE.BufferAttribute(col, 3));
  const ix = b.slice(16 + n * 16, 16 + n * 16 + ni * z); g.setIndex(new THREE.BufferAttribute(z === 2 ? new Uint16Array(ix) : new Uint32Array(ix), 1)); const m = new THREE.Mesh(g, plastic); m.castShadow = m.receiveShadow = true; body.add(m);
}).catch(e => { console.error('The 3D model did not load:', e) });

/** Turntable: it keeps the speed you give it, stirs the water, and comes home. */
export const spin = { REST: -.5, a: -.5, v: 0, held: false, idle: 0, blink: 0, next: 3, wake: 0 };
const geo = { pit: 0, k: 20, cam: new THREE.Vector3 };
/** Where on the lake a point of the screen lands, in centimetres. */
export function lakeAt(x, y) { const a = (437 - y) / geo.k / D, c = Math.cos(geo.pit), n = Math.sin(geo.pit), dy = a * c - n, dz = -a * n - c; if (dy > -1e-3) return null; const t = geo.cam.y / -dy; return { x: geo.cam.x + (x - 201) / geo.k / D * t, z: geo.cam.z + dz * t } }

export function draw(dt, t, scroll, clockY = 157, clear = .8) {
  for (const s of all) s.step(dt);
  for (const d of drops) d.z += dt;
  const sp = spin; if (!sp.held) { sp.v *= Math.exp(-dt * 2.3); sp.a += sp.v * dt; sp.idle += dt; if (sp.idle > 1.8 && Math.abs(sp.v) < .25) { const d = Math.atan2(Math.sin(sp.REST - sp.a), Math.cos(sp.REST - sp.a)); sp.a += d * (1 - Math.exp(-dt * 1.9)) } }
  if (Math.abs(sp.v) > 1.5 && (sp.wake -= dt) < 0) { sp.wake = .16; drop(home.x.v, 1, Math.min(.5, Math.abs(sp.v) * .05)) }
  turn.rotation.y = sp.a + sway.x.v; turn.position.x = home.x.v;
  // the day
  const m = day.v, alt = altitude(m), md = ((m % 1440) + 1440) % 1440; let i = 1; while (LAMP[i].m < md) i++; const a = LAMP[i - 1], b = LAMP[i], f = (md - a.m) / (b.m - a.m); lampCol.lerpColors(a.c, b.c, f); const power = mix(a.i, b.i, f);
  u.uAlt.value = alt; u.uRot.value = m / 1440 * Math.PI * 2; u.uTail.value = tail.v / 1440 * Math.PI * 2; u.uT.value = t; u.uStar.value = Math.max(0, home.star.v); const am = md < 720; u.uSun.value.set(am ? 292 + (md - 390) * .42 : 96 + (md - 1110) * .3, alt > 0 ? 100 * (1 - Math.exp(-alt * .11)) - 4 : alt * 11 - 4); u.uSun.value.x -= sway.x.v * 90;
  let j = 1; while (j < FOG.length - 1 && FOG[j][0] < alt) j++; const p = FOG[j - 1], q = FOG[j], g = clamp((alt - p[0]) / (q[0] - p[0]), 0, 1); scene.fog.color.setRGB(mix(p[1], q[1], g), mix(p[2], q[2], g), mix(p[3], q[3], g));
  const h = clamp(home.house.v, 0, 1), rk = clamp(home.rake.v, 0, 1), w = (md - 360) / 1440 * Math.PI * 2, dir = new THREE.Vector3(mix(Math.cos(w) * .84, .88, rk), mix(.44 + .4 * Math.abs(Math.sin(w)), .42, rk), mix(.55, .2, rk)).normalize();
  // the camera
  const k = geo.k = Math.max(4, cam.k.v), hor = cam.hor.v - scroll + sway.y.v * 260, pit = geo.pit = Math.atan((437 - hor) / (D * k)), up = (437 - (cam.y.v - scroll)) / k, side = (201 - cam.x.v) / k; eyeCam.fov = 2 * Math.atan(H / k / 2 / D) * 180 / Math.PI; eyeCam.updateProjectionMatrix(); eyeCam.rotation.x = -pit;
  geo.cam.set(side + sway.x.v * 9, Math.max(.4, 4.6 + D * Math.sin(pit) - up * Math.cos(pit)), cam.z.v + D * Math.cos(pit) + up * Math.sin(pit)); eyeCam.position.copy(geo.cam); eyeCam.updateMatrixWorld(true);
  u.uHor.value = hor; u.uPole.value.set(201 - sway.x.v * 60, hor - (cam.poleY.v - scroll)); u.uClear.value.set(201, hor - clockY - 16, clear); wu.uCam.value.copy(geo.cam); wu.uPit.value = pit; wu.uK.value = k; wu.uDusk.value = cam.dusk.v - scroll;
  key.target.position.set(side, 3, cam.z.v - 8); key.position.copy(dir).multiplyScalar(90).add(key.target.position); key.color.copy(lampCol); key.intensity = (.12 + .88 * h) * power * (3.1 + home.flash.v * 2.6);
  const breath = .5 + .5 * Math.cos(t * .9); rim.color.copy(lampCol).lerp(white, .3); rim2.color.copy(rim.color); rim.intensity = mix(.25 + .4 * breath, 1.7, h) * (1 - rk * .4); rim2.intensity = mix(.1, .7, h) * (1 - rk * .5);
  { const l = Math.max(lampCol.r, lampCol.g, lampCol.b), un = c => Math.min(1.35, Math.pow(l / Math.max(c, .05), .72)); plastic.color.setRGB(un(lampCol.r), un(lampCol.g), un(lampCol.b)).multiplyScalar(.86) } // NOCTIS keeps its own colour in any light
  air.color.setRGB(.34, .47, .86); air.groundColor.copy(scene.fog.color); air.intensity = .16 + 1.5 * ease(-12, 6, alt);
  // the face
  if ((sp.next -= dt) < 0 && home.eye.to > .9) { sp.blink = 1; sp.next = 3 + Math.random() * 5 } sp.blink = Math.max(0, sp.blink - dt * 6.5); const open = Math.max(.11, home.eye.v * (1 - Math.sin(sp.blink * Math.PI) * .94)); for (const l of lids) { l.scale.y = open; l.scale.x = mix(1.15, 1, clamp(home.eye.v, 0, 1)) }
  eyes.position.x = home.look.v * .5; eyeMat.opacity = mix(.3, 1, h) * (1 - clamp(home.art.v, 0, 1)); artMat.opacity = clamp(home.art.v, 0, 1);
  // the lake looks at the same world upside down
  const flip = new THREE.Matrix4().makeScale(1, -1, 1); under.projectionMatrix.copy(eyeCam.projectionMatrix); under.projectionMatrixInverse.copy(eyeCam.projectionMatrixInverse); under.matrixWorld.multiplyMatrices(flip, eyeCam.matrixWorld); under.matrixWorldInverse.multiplyMatrices(eyeCam.matrixWorldInverse, flip);
  water.visible = false; mirrored = true; turnFace(face); R.shadowMap.autoUpdate = true; R.setRenderTarget(lake); R.clear(); R.render(scene, under); mirrored = false; turnFace(face);
  water.visible = true; R.shadowMap.autoUpdate = false; R.setRenderTarget(null); R.render(scene, eyeCam); RS.render(skyScene, flatCam);
  return { hor, k };
}
