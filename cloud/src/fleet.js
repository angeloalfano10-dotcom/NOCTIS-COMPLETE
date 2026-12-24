import { b64, hex, randomHex, safeEqual, seal, streamReadLimited, unb64, unhex, unseal } from "./crypto.js";
import { authFailed, authLocked, authPassed, clientIp } from "./net.js";
import { bedOf, fleetRows } from "./beds.js";
import { BOARD_WALL_DRIFT_S, wallSeconds } from "./time.js";
import { consolePage } from "./release-page.js";

const pageSize = 64000;
const MAX_IMAGE_BYTES = 0x3f0000;
// The public half of the update signing key, the same one every clock carries (firmware noctis_ota_key.h).
const OTA_PUBLIC_KEY = "04ff0de64eaa1d36801b8074ccb7e646604a7845183ef6e7fc7380670bebfe2da5008f90b000cef9b3846d271a495b3d121c822c3d2d4ed7f799875242b7ed65fa";
const FLEET_MARKER = new TextEncoder().encode("NOCTIS-FLEET-S3-4B-NVS-V1");
const response = (data, status=200) => Response.json(data, {status, headers:{"cache-control":"no-store"}});
const hash = async data => hex(await crypto.subtle.digest("SHA-256", data));
const model = "ESP32-S3 · 4B";
const active = s => ["downloading","verifying"].includes(s);
const field = (b, i, count) => new TextDecoder().decode(b.slice(i,i+count)).split("\0")[0];
const safeJson = (text, fallback = null) => { try { return JSON.parse(text); } catch { return fallback; } };

function findBytes(haystack, needle) {
  if (needle.length === 0 || haystack.length < needle.length) return -1;
  const first = needle[0];
  const lastStart = haystack.length - needle.length;
  for (let i = 0; i <= lastStart; i++) {
    if (haystack[i] !== first) continue;
    let match = true;
    for (let j = 1; j < needle.length; j++) {
      if (haystack[i + j] !== needle[j]) { match = false; break; }
    }
    if (match) return i;
  }
  return -1;
}

export async function verifyOtaManifestSignature(env, manifest, sigB64) {
  // Unsigned images are refused unless a test setup says otherwise in so many words.
  const pubRaw = String(env?.NOCTIS_OTA_PUBLIC_KEY || OTA_PUBLIC_KEY).trim();
  if (env?.ALLOW_UNSIGNED_OTA === "test-only" && !sigB64) return { verified: false, required: false };
  if (!sigB64 || typeof sigB64 !== "string") throw new Error("Missing ECDSA P-256 manifest signature.");
  let sigBytes;
  try { sigBytes = unb64(sigB64); } catch { throw new Error("Invalid ECDSA P-256 manifest signature encoding."); }
  if (sigBytes.byteLength !== 64) throw new Error("Invalid ECDSA P-256 signature length (expected 64-byte IEEE P1363).");
  let key;
  if (/^04[0-9a-fA-F]{128}$/.test(pubRaw)) {
    key = await crypto.subtle.importKey("raw", unhex(pubRaw), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  } else if (pubRaw.includes("BEGIN PUBLIC KEY")) {
    const pemBody = pubRaw.replace(/-----BEGIN PUBLIC KEY-----|-----END PUBLIC KEY-----|\s+/g, "");
    key = await crypto.subtle.importKey("spki", unb64(pemBody), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
  } else {
    let rawBytes;
    try { rawBytes = unb64(pubRaw); } catch { throw new Error("Invalid NOCTIS_OTA_PUBLIC_KEY format."); }
    if (rawBytes.byteLength === 65 && rawBytes[0] === 0x04) {
      key = await crypto.subtle.importKey("raw", rawBytes, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
    } else {
      key = await crypto.subtle.importKey("spki", rawBytes, { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
    }
  }
  const ok = await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, sigBytes, new TextEncoder().encode(manifest));
  if (!ok) throw new Error("Invalid ECDSA P-256 manifest signature.");
  return { verified: true, required: true };
}

export function canonicalManifest(fieldsOrVersion, sha256, size, url, rollout = 100, pause = false) {
  if (fieldsOrVersion && typeof fieldsOrVersion === "object") {
    const m = fieldsOrVersion;
    const board = String(m.board ?? "noctis");
    const channel = String(m.channel ?? "stable");
    const version = String(m.version ?? "");
    const minVersion = String(m.min_version ?? m.minVersion ?? "0.0.0");
    const mSize = m.size ?? 0;
    const mSha = String(m.sha256 ?? "");
    const notes = String(m.notes ?? "");
    const mUrl = String(m.url ?? "");
    const mRollout = m.rollout ?? 100;
    const mPause = m.pause ? 1 : 0;
    return `NOCTIS-OTA-1\n${board}\n${channel}\n${version}\n${minVersion}\n${mSize}\n${mSha}\n${notes}\n${mUrl}\n${mRollout}\n${mPause}\n`;
  }
  const version = String(fieldsOrVersion ?? "");
  return `NOCTIS-OTA-1\nnoctis\nstable\n${version}\n0.0.0\n${size}\n${sha256}\n\n${url}\n${rollout}\n${pause ? 1 : 0}\n`;
}

export async function inspectImage(bytes) {
  if (bytes.length<65536 || bytes.length>MAX_IMAGE_BYTES) throw Error("Select an app image that fits the 4B slot.");
  const view = new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
  if (bytes[0]!==233 || view.getUint16(12,true)!==9 || view.getUint32(32,true)!==0xabcd5432 ||
      field(bytes,80,32)!=="xiaozhi" || bytes[23]!==1 ||
      findBytes(bytes, FLEET_MARKER) < 0)
    throw Error("Expected an unprovisioned NOCTIS 4B fleet app. Private builds and merged flash images are rejected.");
  if (await hash(bytes.subarray(0,-32))!==hex(bytes.subarray(-32))) throw Error("The ESP image digest is invalid.");
  const build=hex(bytes.slice(176,208));
  if (/^0+$/.test(build)) throw Error("Missing build identity.");
  return {version:field(bytes,48,32), build, hash:await hash(bytes), size:bytes.length, model};
}
function members(bridge) {
  const extra=fleetRows(bridge.env);
  const rows=[...extra];
  if (bridge.bedside && !rows.some(d=>d.topic===bridge.bedside.topic)) {
    const b=bridge.byName.get(bridge.bedside.board);
    if (b) rows.push({name:b.name,timezone:b.timezone,topic:bridge.bedside.topic,key:bridge.bedside.key});
  }
  if (new Set(rows.map(d=>d.name)).size!==rows.length || new Set(rows.map(d=>d.topic)).size!==rows.length ||
      new Set(rows.map(d=>String(d.key).toLowerCase())).size!==rows.length)
    throw Error("Duplicate enrollment.");
  if (rows.some(d=>typeof d.name!=="string" || !d.name.trim() || !/^[a-zA-Z0-9_-]{1,60}$/.test(d.topic || "") || !/^[a-f0-9]{64}$/i.test(d.key))) throw Error("Invalid enrollment.");
  return rows;
}
export async function releaseRoute(bridge, request, url) {
  const path=url.pathname;
  if (path==="/releases" || path==="/console") return new Response(consolePage,{headers:{"content-type":"text/html; charset=utf-8",
    "cache-control":"no-store","referrer-policy":"no-referrer","content-security-policy":"default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"}});
  const store=bridge.store;
  if (path.startsWith("/fleet/image/")) {
    const grant=path.slice(13);
    if (!/^[a-f0-9]{48}$/.test(grant)) return response({},404);
    const ticket=await store.get("ticket:"+grant);
    if (!ticket) return response({},404);
    if(ticket.until<Date.now()) {
      await store.delete("ticket:"+grant);
      return response({},404);
    }
    const bytes=new Uint8Array(ticket.size);
    for(let i=0;i<ticket.size;i+=pageSize) {
      const part=await store.get("os:"+ticket.hash+":"+i);
      if (!part) return response({},503);
      bytes.set(part,i);
    }
    return new Response(bytes,{headers:{"content-type":"application/octet-stream","cache-control":"private,no-store"}});
  }
  const check=path.startsWith("/fleet/check/");
  const token=String(bridge.env.RELEASE_TOKEN || "").trim();
  if (!check) {
    const ip=clientIp(request);
    if (authLocked(bridge,"release",ip)) return response({error:"Too many wrong tokens. Wait a minute."},429);
    const given=(request.headers.get("authorization") || "").replace(/^Bearer /,"");
    const secure=url.protocol==="https:" || ["localhost","127.0.0.1"].includes(url.hostname);
    if (!token || !secure || !(await safeEqual(given,token))) {
      authFailed(bridge,"release",ip);
      return response({error:"Sign in with the release token."},401);
    }
    authPassed(bridge,"release",ip);
  }
  const roster=members(bridge);
  const record=async d=> (await store.get("unit:"+d.topic)) || {state:"unseen"};
  const save=(d,row)=>store.put("unit:"+d.topic,row);
  const latest=await store.get("fleet:release");
  const paused=!!await store.get("fleet:paused");
  if (check) {
    const device=roster.find(d=>d.topic===path.slice(13));
    if (!device || request.method!=="POST") return response({},404);
    const key=unhex(device.key);
    let rawBox;
    try { rawBox=await streamReadLimited(request,1200); } catch { return response({},400); }
    const box=new TextDecoder().decode(rawBox);
    const ping=safeJson(await unseal(key,box,"fleet/check") || "null");
    if (!ping || !/^[a-f0-9]{24}$/.test(ping.nonce) || !/^[a-f0-9]{64}$/.test(ping.build) ||
        !Number.isInteger(ping.wall) || Math.abs(wallSeconds(device.timezone || "UTC")-ping.wall)>BOARD_WALL_DRIFT_S) return response({},403);
    const row=await record(device);
    row.recent=(row.recent || []).filter(r=>r.time>Date.now()-60000);
    if(row.recent.some(r=>r.nonce===ping.nonce)) return response({},409);
    if(row.recent.length>=30) return response({},429);
    row.recent.push({nonce:ping.nonce,time:Date.now()});
    if(row.ticket) { await store.delete("ticket:"+row.ticket); delete row.ticket; }
    Object.assign(row,{seen:Date.now(),build:ping.build,ready:ping.ready===true});
    if (row.state==="unseen") row.state="available";
    if (latest && ping.build===latest.build) {
      row.target=latest.hash;
      if (!row.began) row.began=Date.now();
      row.state=ping.valid===true ? "installed" : Date.now()-row.began>600000 ? "failed" : "verifying";
      row.percent=ping.valid===true ? 100 : 99;
    } else if (row.state==="installed" || row.state==="verifying") row.state="failed";
    else if (active(row.state)) {
      if (ping.progress===-2 || Date.now()-row.began>600000) row.state="failed";
    }
    const reply={nonce:ping.nonce};
    if (!paused && latest && row.target===latest.hash && row.state==="queued" && row.ready) {
      const grant=randomHex(24);
      row.ticket=grant;
      await store.put("ticket:"+grant,{hash:latest.hash,size:latest.size,until:Date.now()+180000});
      const base=bridge.env.FLEET_BASE || bridge.env.PUBLIC_URL || "https://noctis-bridge.noctis-bridge.workers.dev";
      const seq=Math.max(Date.now()*1000,(bridge.lastFleetSeq || 0)+1);
      bridge.lastFleetSeq=seq;
      Object.assign(reply,{hash:latest.hash,size:latest.size,url:base+"/fleet/image/"+grant,seq});
      if (latest.sig) reply.sig=latest.sig;
      row.state="downloading"; row.began=Date.now(); row.percent=0;
    }
    await save(device,row);
    return new Response(await seal(key,JSON.stringify(reply),"fleet/reply/"+ping.nonce),{headers:{"cache-control":"no-store"}});
  }
  const rows=await Promise.all(roster.map(record));
  for (const [i,row] of rows.entries()) {
    if (active(row.state) && Date.now()-row.began>600000) {
      row.state="failed";
      if(row.ticket) await store.delete("ticket:"+row.ticket);
      await save(roster[i],row);
    }
  }
  if (path==="/admin/releases" && request.method==="GET") {
    return response({latest,paused,devices:rows.map((r,i)=>({name:roster[i].name,state:r.state,seen:r.seen,
      build:r.build,ready:r.ready,percent:r.percent,model}))});
  }
  if (request.method!=="POST") return response({},405);
  if (path==="/admin/releases/upload") {
    if (rows.some(r=>active(r.state)||r.state==="queued")) throw Error("Finish or cancel pending work first.");
    let notes="";
    try { notes=decodeURIComponent(request.headers.get("x-release-notes") || "").trim(); } catch { throw Error("Invalid release notes."); }
    if (!notes || notes.length>240) throw Error("Add release notes up to 240 characters.");
    let bytes;
    try { bytes=await streamReadLimited(request,MAX_IMAGE_BYTES); } catch { throw Error("Image too large."); }
    const meta=await inspectImage(bytes);
    const sig=request.headers.get("x-ota-signature") || request.headers.get("x-release-signature") || "";
    const rawRollout=request.headers.get("x-ota-rollout");
    const rollout=rawRollout!==null && rawRollout!=="" ? Math.min(100,Math.max(0,parseInt(rawRollout,10)||0)) : 100;
    const rawPause=request.headers.get("x-ota-pause");
    const pauseFlag=rawPause!==null && rawPause!=="" ? (rawPause==="1" || rawPause.toLowerCase()==="true") : paused;
    let manifestUrl=request.headers.get("x-manifest-url") || "";
    let decodedManifest=null;
    const mB64=request.headers.get("x-ota-manifest");
    if (mB64) {
      decodedManifest=safeJson(new TextDecoder().decode(unb64(mB64)));
      if (!manifestUrl && decodedManifest && typeof decodedManifest.url==="string" && decodedManifest.url) manifestUrl=decodedManifest.url;
    }
    const baseUrl=(bridge.env.FLEET_BASE || bridge.env.PUBLIC_URL || "https://noctis-bridge.noctis-bridge.workers.dev").replace(/\/+$/,"");
    if (!manifestUrl) manifestUrl=`${baseUrl}/ota/noctis-${meta.version}.bin`;
    const manifestFields={
      board:decodedManifest?.board || "noctis",
      channel:decodedManifest?.channel || "stable",
      version:decodedManifest?.version || meta.version,
      min_version:decodedManifest?.min_version ?? decodedManifest?.minVersion ?? "0.0.0",
      size:meta.size,
      sha256:meta.hash,
      notes:decodedManifest && decodedManifest.notes!==undefined ? String(decodedManifest.notes) : notes,
      url:manifestUrl,
      rollout,
      pause:pauseFlag,
    };
    const manifestText=canonicalManifest(manifestFields);
    const sigCheck=await verifyOtaManifestSignature(bridge.env,manifestText,sig);
    const release={...meta,notes,created:Date.now(),rollout,pause:pauseFlag,...(sigCheck.verified?{sig,manifest:manifestText,manifestUrl}:{})};
    for(let start=0;start<bytes.length;start+=pageSize*8) {
      const chunk={};
      for(let i=start;i<Math.min(start+pageSize*8,bytes.length);i+=pageSize)
        chunk["os:"+release.hash+":"+i]=bytes.slice(i,i+pageSize);
      await store.put(chunk);
    }
    const prev=await store.get("fleet:prev");
    if(latest && latest.hash!==release.hash) {
      await store.put("fleet:prev",latest);
    }
    await store.put("fleet:release",release);
    if(pauseFlag && !paused) await store.put("fleet:paused",true);   // "upload but hold": resume it on the releases page
    for (const [i,row] of rows.entries()) {
      if (row.build && row.build!==release.build) await save(roster[i],{...row,state:"available",target:null,percent:0});
      else if(row.build && row.target!==release.hash)
        await save(roster[i],{...row,state:"verifying",target:release.hash,began:Date.now(),percent:99});
    }
    // Retain previous release ("fleet:prev") for rollback; only delete firmware older than prev. Sending the same image
    // twice leaves fleet:prev where it was, so its image has to stay too.
    if(latest && latest.hash!==release.hash && prev && prev.hash!==release.hash && prev.hash!==latest?.hash)
      await store.delete(Array.from({length:Math.ceil(prev.size/pageSize)},(_,i)=>"os:"+prev.hash+":"+i*pageSize));
    return response({latest:release,previous:latest && latest.hash!==release.hash ? latest : prev || null});
  }
  if (path==="/admin/releases/rollback") {
    // A clock that is only waiting its turn (or is switched off) must not stand in the way of taking a bad version back.
    if (rows.some(r=>active(r.state))) throw Error("Wait for the clock that is updating now, up to 10 minutes.");
    const prev=await store.get("fleet:prev");
    if (!prev || !prev.hash || !prev.size) return response({error:"No previous release available to roll back to."},404);
    if (!(await store.get("os:"+prev.hash+":0"))) return response({error:"Previous release image is missing."},404);
    const oldLatest=latest || null;
    await store.put("fleet:release",prev);
    if (oldLatest && oldLatest.hash!==prev.hash) await store.put("fleet:prev",oldLatest);
    else await store.delete("fleet:prev");
    for (const [i,row] of rows.entries()) {
      if (row.build && row.build!==prev.build) await save(roster[i],{...row,state:"available",target:null,percent:0});
      else if (row.build && row.target!==prev.hash)
        await save(roster[i],{...row,state:"verifying",target:prev.hash,began:Date.now(),percent:99});
    }
    return response({latest:prev,previous:oldLatest && oldLatest.hash!==prev.hash ? oldLatest : null,rolledBack:true});
  }
  if(path!=="/admin/releases/queue") return response({},404);
  const {action,hash:target,names}=await request.json();
  if (!latest || target!==latest.hash) throw Error("Release changed. Refresh first.");
  if (action==="pause" || action==="resume") {
    await store.put("fleet:paused",action==="pause");
    return response({paused:action==="pause"});
  }
  if (!["queue","cancel"].includes(action) || !Array.isArray(names)) throw Error("Choose devices.");
  let changed=0;
  for (const [i,row] of rows.entries()) {
    if (!names.includes(roster[i].name) || !row.build || active(row.state) || row.build===latest.build) continue;
    if (action==="cancel" && row.state!=="queued") continue;
    row.target=action==="queue"?latest.hash:null;
    row.state=action==="queue"?"queued":"available";
    row.percent=0;
    await save(roster[i],row); changed++;
  }
  return response({changed});
}

// Serialize mutations within this Durable Object, including overlapping admin sessions.
export function fleet(bridge, request, url) {
  const work=async()=> {
    try { return await releaseRoute(bridge,request,url); }
    catch (e) { return response({error:e.message || "Invalid request"},400); }
  };
  return bridge.releaseQueue=(bridge.releaseQueue || Promise.resolve()).then(work,work);
}

// Only expose an admin-approved release to the linked owner. Staging alone is private.
export function ownerRelease(bridge,board,retryHash) {
  const work=async()=>{
    const bed=bedOf(bridge,board);
    if(!bed) return;
    const topic="unit:"+bed.topic;
    const row=await bridge.store.get(topic), latest=await bridge.store.get("fleet:release");
    if(!latest || row?.target!==latest.hash) return;
    const paused=!!await bridge.store.get("fleet:paused");
    if(retryHash) {
      if(paused || retryHash!==latest.hash || row.state!=="failed" || row.build===latest.build)
        throw Error("Refresh the release before retrying.");
      row.state="queued"; row.percent=0;
      await bridge.store.put(topic,row);
    }
    return {version:latest.version,notes:latest.notes,hash:latest.hash,build:latest.build,
            state:paused && row.state==="queued" ? "paused" : row.state};
  };
  return bridge.releaseQueue=(bridge.releaseQueue || Promise.resolve()).then(work,work);
}

// Reports are authenticated independently of the phone. A completed transfer still needs boot confirmation.
export function fleetProgress(bridge,topic,box) {
  const work=async()=>{
    const device=members(bridge).find(d=>d.topic+"-out"===topic);
    if(!device) return;
    const message=await unseal(unhex(device.key),box,topic);
    if(!message) return;
    const ping=safeJson(message);
    if(!ping || !Number.isInteger(ping.progress) || ping.progress<0 || ping.progress>100 ||
       !Number.isInteger(ping.wall) || Math.abs(wallSeconds(device.timezone || "UTC")-ping.wall)>BOARD_WALL_DRIFT_S) return;
    const id="unit:"+device.topic;
    const row=await bridge.store.get(id);
    if(row?.state!=="downloading" || ping.progress<=row.percent) return;
    row.percent=Math.min(99,ping.progress);
    await bridge.store.put(id,row);
  };
  return bridge.releaseQueue=(bridge.releaseQueue || Promise.resolve()).then(work,work);
}
