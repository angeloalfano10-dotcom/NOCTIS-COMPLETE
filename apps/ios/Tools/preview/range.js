// Draws a night's ground: rock, scree and snow decided for every pixel, not every corner of the mesh.
import * as THREE from 'three';
import { LENGTH, DEPTH, ALPS } from './terrain.js';
export { LENGTH, DEPTH, ALPS };
const hands = [0, 1, 2, 3].map(() => new Worker(new URL('./terrain-worker.js', import.meta.url), { type: 'module' })), waiting = new Map, worker = { postMessage: m => hands[m.id % 4].postMessage(m) }; let ids = 0;
for (const h of hands) h.onmessage = ({ data: { id, g } }) => { const b = new THREE.BufferGeometry, put = (n, v) => b.setAttribute(n, new THREE.BufferAttribute(v, 3)); put('position', g.position); put('normal', g.normal); put('aData', g.data); b.setIndex(new THREE.BufferAttribute(g.index, 1)); b.userData = { loud: g.loud, cols: g.cols, rows: g.rows }; waiting.get(id)(b); waiting.delete(id) };
/** @returns {Promise<THREE.BufferGeometry>} made away from the screen, so nothing ever stutters */
export const range = ({ stages, slots, seed }, size) => new Promise(done => { waiting.set(++ids, done); worker.postMessage({ id: ids, night: { stages, slots, seed }, size }) });

export const surround = () => new Promise(done => { waiting.set(++ids, done); worker.postMessage({ id: ids }) });

/* noise the graphics chip can look up instead of working out */
const N = 32, cloud = (() => { const d = new Uint16Array(N * N * N); let q = 7; for (let i = 0; i < d.length; i++) d[i] = THREE.DataUtils.toHalfFloat((q = q * 16807 % 2147483647) / 2147483647); const t = new THREE.Data3DTexture(d, N, N, N); t.format = THREE.RedFormat; t.type = THREE.HalfFloatType; t.minFilter = t.magFilter = THREE.LinearFilter; t.wrapS = t.wrapT = t.wrapR = THREE.RepeatWrapping; t.needsUpdate = true; return t })();
const NOISE = `uniform highp sampler3D uNoise;
float vn(vec3 x){vec3 i=floor(x),f=fract(x);f=f*f*(3.-2.*f);return texture(uNoise,(i+f+.5)/32.).r;}
float rg(vec3 p){float v=1.-abs(2.*vn(p)-1.);return v*v;}
float crack(vec3 p){vec3 q=p*vec3(1.,.5,1.);q+=.35*vn(p*1.3);return .5*rg(q*2.3)+.27*rg(q*5.1+3.)+.15*rg(q*11.3+7.);}
`;
/** `uGrow` 0 to 1 raises the range out of the lake from left to right; `uMark` lights the moment under a finger. */
export function rockface() {
  const u = { uGrow: { value: 1 }, uHot: { value: 0 }, uMark: { value: 0 }, uTouch: { value: 0 }, uMist: { value: new THREE.Color }, uDay: { value: 0 }, uNoise: { value: cloud }, uAir: { value: new THREE.Vector2(182, 300) } };
  const lift = s => { Object.assign(s.uniforms, u); s.vertexShader = 'uniform float uGrow;varying vec3 vP;varying float vH,vEdge;\n' + s.vertexShader.replace('#include <begin_vertex>', `#include <begin_vertex>
    vP=position;float at=position.x/${LENGTH.toFixed(2)}+.5,q=clamp((uGrow*1.35-at)/.35,0.,1.),e=q*q*(3.-2.*q);e*=1.+.1*sin(q*3.14159);vEdge=q*(1.-q)*4.;transformed.y=(position.y+.1)*e-.1;vH=transformed.y;`) };
  const m = new THREE.MeshStandardMaterial({ roughness: .9, fog: false }); m.userData.u = u;
  m.onBeforeCompile = s => {
    lift(s); s.vertexShader = 'attribute vec3 aData;varying vec3 vD,vN;\n' + s.vertexShader.replace('#include <beginnormal_vertex>', '#include <beginnormal_vertex>\nvD=aData;vN=normal;');
    s.fragmentShader = 'uniform float uHot,uMark,uTouch,uDay;uniform vec3 uMist;uniform vec2 uAir;uniform mat3 normalMatrix;varying vec3 vP,vD,vN;varying float vH,vEdge;float gSnow;vec3 gN;\n' + NOISE + s.fragmentShader
      .replace('#include <map_fragment>', `if(vH<0.)discard;
        vec3 bn=normalize(vN);float e=.018,c0=crack(vP);vec3 g=vec3(crack(vP+vec3(e,0,0)),crack(vP+vec3(0,e,0)),crack(vP+vec3(0,0,e)))-c0;g/=e;g-=bn*dot(g,bn);
        vec3 rn=normalize(bn+g*.085);float lie=vn(vP*1.7)*.6+vn(vP*6.)*.4,line=mix(1.75,.95,vD.x);
        gSnow=smoothstep(line-.3,line+.5,vP.y+(lie-.5)*1.1)*smoothstep(.4,.56,bn.y*.75+rn.y*.25+(lie-.5)*.16+vD.x*.05+max(0.,vP.y-2.)*.085);
        float wood=(1.-smoothstep(.75,1.25,vP.y+(lie-.5)*.9))*smoothstep(.45,.7,bn.y),tree=vn(vP*vec3(26.,9.,26.));
        gN=normalize(mix(rn,normalize(bn+g*.016),gSnow));gN=normalize(mix(gN,normalize(bn+vec3(tree-.5,0.,vn(vP*27.+9.)-.5)*1.1),wood));
        float bed=.5+.5*sin(vP.y*15.+vn(vP*1.7)*5.);vec3 rock=mix(vec3(.045,.05,.062),vec3(.19,.187,.19),c0*.75+bed*.2);
        vec3 snowc=mix(vec3(.66,.76,.93),vec3(.96,.97,.99),vD.z);diffuseColor.rgb=mix(rock,snowc,gSnow);diffuseColor.rgb=mix(diffuseColor.rgb,mix(vec3(.006,.012,.012),vec3(.03,.05,.036),tree),wood);diffuseColor.rgb*=mix(.35,1.,smoothstep(.25,.9,vD.z));`)
      .replace('#include <roughnessmap_fragment>', 'float roughnessFactor=mix(.95,.58,gSnow);')
      .replace('#include <normal_fragment_maps>', 'normal=normalize(normalMatrix*gN);')
      .replace('#include <emissivemap_fragment>', `float ln=exp(-pow((vP.x-uMark)*13.,2.)),wide=exp(-pow((vP.x-uMark)*1.3,2.));
        totalEmissiveRadiance+=vec3(1.,.33,.12)*vD.y*smoothstep(.7,3.4,vP.y)*(.1+.9*max(0.,gN.x*-.6+gN.y*.4))*mix(.05,.3,gSnow)*uDay+vec3(1.,.5,.2)*vEdge*uHot*.22*smoothstep(.4,0.,vH)+(vec3(1.,.82,.58)*ln*.75+diffuseColor.rgb*vec3(1.,.8,.55)*wide*.8)*uTouch;`);
    s.fragmentShader = s.fragmentShader.replace('#include <opaque_fragment>', `float far=smoothstep(uAir.x,uAir.y,vViewPosition.z),low=exp(-max(vH,0.)*1.5)*(.45+.55*vn(vP*vec3(.55,1.6,.55)));
        vec3 cool=mix(vec3(.012,.017,.034),vec3(.2,.215,.3),uDay);outgoingLight=mix(outgoingLight,cool,clamp(.03+.3*low,0.,.9));outgoingLight=mix(outgoingLight,mix(cool,uMist,.45),far*.75);\n#include <opaque_fragment>`);
  };
  const d = new THREE.MeshDepthMaterial({ depthPacking: THREE.RGBADepthPacking }); d.onBeforeCompile = lift; m.userData.depth = d; return m;
}
