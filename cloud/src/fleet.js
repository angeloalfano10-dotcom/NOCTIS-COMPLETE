import { hex, randomHex, safeEqual, seal, unhex, unseal } from "./crypto.js";
import { wallSeconds } from "./time.js";
import { consolePage } from "./release-page.js";

const pageSize = 64000;
const response = (data, status=200) => Response.json(data, {status, headers:{"cache-control":"no-store"}});
const hash = async data => hex(await crypto.subtle.digest("SHA-256", data));
const model = "ESP32-S3 · 4B";
const active = s => ["downloading","verifying"].includes(s);
const field = (b, i, count) => new TextDecoder().decode(b.slice(i,i+count)).split("\0")[0];
export async function inspectImage(bytes) {
  if (bytes.length<65536 || bytes.length>0x3f0000) throw Error("Select an app image that fits the 4B slot.");
  const view = new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength);
  if (bytes[0]!==233 || view.getUint16(12,true)!==9 || view.getUint32(32,true)!==0xabcd5432 ||
      field(bytes,80,32)!=="xiaozhi" || bytes[23]!==1 ||
      !new TextDecoder().decode(bytes).includes("NOCTIS-FLEET-S3-4B-NVS-V1"))
    throw Error("Expected an unprovisioned NOCTIS 4B fleet app. Private builds and merged flash images are rejected.");
  if (await hash(bytes.subarray(0,-32))!==hex(bytes.subarray(-32))) throw Error("The ESP image digest is invalid.");
  const build=hex(bytes.slice(176,208));
  if (/^0+$/.test(build)) throw Error("Missing build identity.");
  return {version:field(bytes,48,32), build, hash:await hash(bytes), size:bytes.length, model};
}
function members(bridge) {
  const extra=JSON.parse(bridge.env.NOCTIS_FLEET || "[]");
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
    await store.delete("ticket:"+grant);
    if(ticket.until<Date.now()) return response({},404);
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
    const now=Date.now();
    bridge.releaseFails=(bridge.releaseFails || []).filter(t=>t>now-60000);
    if (bridge.releaseFails.length>=10) return response({error:"Too many wrong tokens. Wait a minute."},429);
    const given=(request.headers.get("authorization") || "").replace(/^Bearer /,"");
    const secure=url.protocol==="https:" || ["localhost","127.0.0.1"].includes(url.hostname);
    if (!token || !secure || !(await safeEqual(given,token))) {
      bridge.releaseFails.push(now);
      return response({error:"Sign in with the release token."},401);
    }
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
    if (+request.headers.get("content-length")>1200) return response({},400);
    const box=await request.text();
    if (box.length>1200) return response({},400);
    const ping=JSON.parse(await unseal(key,box,"fleet/check") || "null");
    if (!ping || !/^[a-f0-9]{24}$/.test(ping.nonce) || !/^[a-f0-9]{64}$/.test(ping.build) ||
        !Number.isInteger(ping.wall) || Math.abs(wallSeconds(device.timezone || "UTC")-ping.wall)>25) return response({},403);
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
      const base=bridge.env.FLEET_BASE || "https://noctis-bridge.noctis-bridge.workers.dev";
      Object.assign(reply,{hash:latest.hash,size:latest.size,url:base+"/fleet/image/"+grant,seq:Date.now()*1000});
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
    const notes=decodeURIComponent(request.headers.get("x-release-notes") || "").trim();
    if (!notes || notes.length>240) throw Error("Add release notes up to 240 characters.");
    if (+request.headers.get("content-length")>0x3f0000) throw Error("Image too large.");
    const bytes=new Uint8Array(await request.arrayBuffer());
    const release={...await inspectImage(bytes),notes,created:Date.now()};
    for(let start=0;start<bytes.length;start+=pageSize*8) {
      const chunk={};
      for(let i=start;i<Math.min(start+pageSize*8,bytes.length);i+=pageSize)
        chunk["os:"+release.hash+":"+i]=bytes.slice(i,i+pageSize);
      await store.put(chunk);
    }
    await store.put("fleet:release",release);
    for (const [i,row] of rows.entries()) {
      if (row.build && row.build!==release.build) await save(roster[i],{...row,state:"available",target:null,percent:0});
      else if(row.build && row.target!==release.hash)
        await save(roster[i],{...row,state:"verifying",target:release.hash,began:Date.now(),percent:99});
    }
    if(latest && latest.hash!==release.hash)
      await store.delete(Array.from({length:Math.ceil(latest.size/pageSize)},(_,i)=>"os:"+latest.hash+":"+i*pageSize));
    return response({latest:release});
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
    if(bridge.bedside?.board!==board) return;
    const topic="unit:"+bridge.bedside.topic;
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
    const ping=JSON.parse(message);
    if(!Number.isInteger(ping.progress) || ping.progress<0 || ping.progress>100 ||
       !Number.isInteger(ping.wall) || Math.abs(wallSeconds(device.timezone || "UTC")-ping.wall)>20) return;
    const id="unit:"+device.topic;
    const row=await bridge.store.get(id);
    if(row?.state!=="downloading" || ping.progress<=row.percent) return;
    row.percent=Math.min(99,ping.progress);
    await bridge.store.put(id,row);
  };
  return bridge.releaseQueue=(bridge.releaseQueue || Promise.resolve()).then(work,work);
}
