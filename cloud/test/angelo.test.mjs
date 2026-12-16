import assert from "node:assert/strict";
import { Bridge3 } from "../src/index.js";
import { controlCommand } from "../src/control.js";
import { wallSeconds } from "../src/time.js";

const zone = "Europe/Chisinau";
const bridge = Object.create(Bridge3.prototype);
bridge.bedside = { board:"test" };
bridge.claim = async () => {};
const ask = (op,args,owner=true) => bridge.bedRequest(owner,"test","rid",op,args,zone);
const start = 1800000000;
const data = "Ev8A"; // three epochs, middle missing
const calls = [];
bridge.exchange = async cmd => {
  calls.push(cmd);
  assert.equal(cmd.start, wallSeconds(zone,start*1000));
  if (calls.length % 2) throw Error("NOCTIS hasn’t confirmed.");
  if (cmd.op === "finish") return {start:cmd.start, slices:3, data};
  assert.equal(cmd.op,"receipt");
  assert.equal(cmd.slices,3);
  return {received:true};
};
assert.deepEqual(await ask("finish",{start}),{start,slices:3,data});
assert.deepEqual(await ask("receipt",{start,slices:3}),{received:true});
assert.equal(calls.length,4);
await assert.rejects(ask("receipt",{start,slices:3},false),/owner/);
await assert.rejects(ask("receipt",{start,slices:1921}),/length/);
await assert.rejects(ask("alarms",{revision:2,boardZone:"UTC",list:[]}),/zone/);
assert.equal(calls.length,4);
bridge.exchange = async cmd => ({start:cmd.start,data});
assert.deepEqual(await ask("finish",{start}),{start,data});
for(let value=0; value<=5; value++) assert.equal(controlCommand({key:"briefing",value},zone).value,value);
assert.throws(()=>controlCommand({key:"briefing",value:6},zone));
const state=bridge.snapshotOf({rows:[],rev:2,clockWall:wallSeconds(zone),signedUpdates:false},zone);
assert.ok(Math.abs(state.clockSkew)<2);
assert.equal(state.signedUpdates,false);
const original = Date.now;
try {
  Date.now = () => Date.UTC(2026,11,15,5,0);
  bridge.agendaOf = () => null;
  bridge.cal = {connected: async()=>true};
  bridge.listEvents = async()=>({events:[
    {start_local:"2026-12-15 09:00",private:true,title:"Hidden"},
    {start_local:"2026-12-16 08:30",travelMinutes:30,title:"School"}
  ]});
  const feed = await bridge.boardEvents({name:"test",timezone:zone});
  assert.deepEqual(feed.events.map(e=>e.title),["School"]);
  assert.equal(feed.events[0].travelMinutes,30);
} finally { Date.now=original; }
console.log("Report retries, legacy reads, offline conflicts, device health and briefing checks passed.");

const planned = { id:"planned", time:"07:15", days:[], window:0, on:true, targetDate:20261216 };
assert.equal(bridge.rows([planned])[0].targetDate,20261216);
for (const date of [20260229,20261301,20260431,20260100]) assert.throws(()=>bridge.rows([{...planned,targetDate:date}]));
assert.throws(()=>bridge.rows([{...planned,days:[1]}]));
assert.throws(()=>controlCommand({key:"mute",value:0},zone));
assert.equal(controlCommand({key:"mute",value:1},zone).value,1);
const {sha256hex}=await import("../src/crypto.js");
const board={name:"test",timezone:zone};
let revision=7, writes=0, reads=0;
Object.assign(bridge,{
  bedside:{board:"test",owner:await sha256hex("owner")},
  byName:new Map([["test",board]]),snap:new Map(),log(){},appState:async()=>({board:"test"}),
  exchange:async cmd=>{
    if(cmd.op==="alarms"){
      assert.equal(cmd.rev,revision);
      assert.equal(cmd.rows[0].targetDate,20261216);
      writes++;
      revision++;
      throw Error("NOCTIS hasn’t confirmed.");
    }
    reads++;
    return {rows:[{id:"planned",h:7,m:15,w:0,d:0,on:1,date:20261216}],rev:revision,micMuted:true,datedAlarms:true};
  }
});
const request=(channel,op,args={})=>bridge.appRequest(channel,{board:"test"},{id:op,op,args});
for(const op of ["alarms","inspect","start","receipt","control","forget"])
  assert.equal((await request("visitor",op)).ok,false);
assert.equal(reads+writes,0);
assert.equal((await request("owner","alarms",{list:[planned],revision,boardZone:zone})).ok,false);
for(let attempt=0;attempt<2;attempt++){
  const result=await request("owner","inspect");
  assert.equal(result.state.alarmOwner,true);
  assert.equal(result.state.micMuted,true);
  assert.equal(result.state.revision,8);
  assert.equal(result.state.alarms.length,1);
  assert.equal(result.state.alarms[0].date,"20261216");
}
assert.equal(writes,1);
assert.equal(reads,2);
console.log("PASS dated alarm, two reconnects, second phone denied, mute-only and lost write response");

Object.assign(bridge,{
  st:{owners:{test:{}},links:{owner:{board:"test"}}}, save:async()=>{},
  cal:{disconnectAll:async()=>{throw Error("provider unavailable");}},
  conns:new Map(),accounts:new Map(),connectLinks:new Map(),feeds:new Map(),dirty:new Set(),
  store:{put:async()=>{}}
});
assert.equal((await request("owner","forget")).forgotten,false);
assert.ok(bridge.st.links.owner);
bridge.cal.disconnectAll=async()=>true;
assert.equal((await request("owner","forget")).forgotten,true);
assert.equal(bridge.st.links.owner,undefined);
console.log("PASS provider deletion failure retained authorization for confirmed retry");
