import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { fleet, ownerRelease, inspectImage, fleetProgress } from "../src/fleet.js";
import { seal, unseal, randomHex, unhex } from "../src/crypto.js";
import { wallSeconds } from "../src/time.js";
import { consolePage } from "../src/release-page.js";

new Function(consolePage.split("<script>")[1].split("</script>")[0]);
const db=new Map(), key=randomHex(32), token=randomHex(32);
const bridge={bedside:{board:"A",topic:"demo",key},byName:new Map([["A",{name:"A",timezone:"UTC"}]]),
  env:{RELEASE_TOKEN:token,ALLOW_UNSIGNED_OTA:"test-only",NOCTIS_FLEET:JSON.stringify([{name:"B",topic:"b",key:randomHex(32)}])},
  store:{get:k=>structuredClone(db.get(k)),put:(k,v)=>Object.entries(typeof k==="string"?{[k]:v}:k).forEach(([n,r])=>db.set(n,structuredClone(r))),
    delete:k=>[k].flat().forEach(n=>db.delete(n))}};
function call(path,body,auth=true) {
  const url=new URL(path,"https://localhost");
  return fleet(bridge,new Request(url,{method:body?"POST":"GET",body,headers:{
    authorization:auth?"Bearer "+token:"","x-release-notes":"A%20test"}}),url);
}
const admin="/admin/releases", check="/fleet/check/demo";
assert.equal((await call(admin,null,false)).status,401);
const raw=new Uint8Array(130000);
raw[0]=233;raw[12]=9;raw[23]=1;raw[176]=12;
new DataView(raw.buffer).setUint32(32,0xabcd5432,true);
for(const [offset,text] of [[48,"test"],[80,"xiaozhi"],[240,"NOCTIS-FLEET-S3-4B-NVS-V1"]])
  raw.set(new TextEncoder().encode(text),offset);
raw.set(new Uint8Array(await crypto.subtle.digest("SHA-256",raw.subarray(0,-32))),raw.length-32);
const file=process.env.TEST_IMAGE?new Uint8Array(readFileSync(process.env.TEST_IMAGE)):raw;
const bad=file.slice();bad[500]^=1;
await assert.rejects(inspectImage(bad));
bad[0]=0;
assert.equal((await call(admin+"/upload",bad)).status,400);
const {latest}=await (await call(admin+"/upload",file)).json();
assert.ok(latest.hash);
const action=(action,hash=latest.hash)=>call(admin+"/queue",JSON.stringify({action,hash,names:["A","B"]}));
let box;
async function ping(overrides={}) {
  const nonce=randomHex(12);
  box=await seal(unhex(key),JSON.stringify({nonce,wall:wallSeconds("UTC"),build:"1".repeat(64),ready:true,...overrides}),"fleet/check");
  const res=await call(check,box,false);
  assert.equal(res.status,200,await res.clone().text());
  return JSON.parse(await unseal(unhex(key),await res.text(),"fleet/reply/"+nonce));
}
assert.equal((await (await action("queue")).json()).changed,0);
await ping();
assert.equal((await call(check,box,false)).status,409);
const replay=box;
await ping();
await ping();
assert.equal((await call(check,replay,false)).status,409);
assert.equal((await call(check,"bad",false)).status,403);
assert.equal((await action("queue","old")).status,400);
assert.equal((await (await action("queue")).json()).changed,1);
assert.equal((await call(admin+"/upload",file)).status,400);
assert.equal((await ping({ready:false})).url,undefined);
await action("pause");
assert.equal((await ping()).url,undefined);
await action("resume");await action("cancel");
assert.equal((await ping()).url,undefined);
await action("queue");
const offer=await ping();
assert.equal(offer.hash,latest.hash);
await fleetProgress(bridge,"demo-out",await seal(unhex(key),JSON.stringify({wall:wallSeconds("UTC"),progress:55}),"demo-out"));
assert.equal(db.get("unit:demo").percent,55);
assert.deepEqual(new Uint8Array(await (await call(offer.url)).arrayBuffer()),file);
assert.equal((await call(offer.url)).status,200,"ticket stays valid until confirmed or expired");
await ping({progress:-2});
assert.equal((await ownerRelease(bridge,"A")).state,"failed");
assert.equal(await ownerRelease(bridge,"B",latest.hash),undefined);
assert.equal((await ownerRelease(bridge,"A",latest.hash)).state,"queued");
await ping();
await ping({build:latest.build,valid:false});
assert.equal((await ownerRelease(bridge,"A")).state,"verifying");
await ping({build:latest.build,valid:true});
assert.equal((await ownerRelease(bridge,"A")).state,"installed");
assert.equal((await (await action("queue")).json()).changed,0);
await ping();
assert.equal((await ownerRelease(bridge,"A")).state,"failed","return to an older partition");
await action("queue");
await ping();
const stuck=db.get("unit:demo");
stuck.began-=601000;
await call(admin);
assert.equal((await ownerRelease(bridge,"A")).state,"failed","lost check-in");
assert.equal(Array.from(db.keys()).filter(k=>k.startsWith("ticket:")).length,0);
console.log("Fleet lifecycle passed",file.length);
