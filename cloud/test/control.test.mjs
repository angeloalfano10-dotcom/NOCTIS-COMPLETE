import assert from "node:assert/strict";
import { controlCommand } from "../src/control.js";
import { wallSeconds } from "../src/time.js";
const zone = "Europe/Chisinau";
const valid = { key: "exception", value: -1, id: "n-10", revision: 42, at: Math.floor(Date.now()/1000)+3600 };
assert.deepEqual(controlCommand(valid, zone), { key: "exception", value: -1, id: "n-10", rev: 42, at: wallSeconds(zone, valid.at*1000) });
for (const bad of [{at: 0}, {id:""}, {revision:-1}, {key:"unknown"}, {value:1440}, {value:-2}, {value:1.5}])
  assert.throws(() => controlCommand({...valid, ...bad},zone));
for (const [key, value] of [["brightness", 5], ["volume", 0], ["display", 2], ["hop", 1]]) {
  assert.deepEqual(controlCommand({key,value},zone),{key,value});
  assert.throws(() => controlCommand({key,value:101},zone));
}
console.log("PASS owner control parameters and alarm exceptions");

// Exercise the actual owner check, request mapping and snapshot decoding without contacting a device.
import { Bridge3 } from "../src/index.js";
import { sha256hex } from "../src/crypto.js";
const board = { name: "test", timezone: zone };
const seen = new Map(), commands = [];
const bridge = Object.assign(Object.create(Bridge3.prototype), {
  bedside: { board: board.name, owner: await sha256hex("paired") },
  byName: new Map([[board.name, board]]), log() {}, snap: new Map(),
  store: { get: k => seen.get(k), put: (k,v) => seen.set(k,v) },
  appState: async () => ({ board: "test" }),
  exchange: async cmd => {
    commands.push(cmd);
    return { brightness: 45, volume: 0, display: 2, rows: [
      { id: valid.id, h: 7, m: 30, w: 10, d: 62, on: 1, omit: cmd.at }
    ], rev: 43 };
  },
});
const request = (channel, id) => bridge.appRequest(channel, {board: "test"}, {id,op:"control",args:valid});
assert.equal((await request("visitor","one")).ok, false);
assert.equal(commands.length,0);
const {ok, state} = await request("paired","one");
assert.ok(ok);
assert.equal(state.brightness,45);
assert.equal(state.volume,0);
assert.deepEqual(state.alarms[0].days,[1,2,3,4,5]);
assert.match(state.alarms[0].omit,/^\d{8}$/);
assert.equal(state.revision,43);
assert.equal(commands[0].at,wallSeconds(zone,valid.at*1000));
assert.equal((await request("paired","one")).ok,false);
assert.equal(commands.length,1);
bridge.exchange = async () => ({});
assert.equal((await request("paired","two")).ok,false);
assert.equal(bridge.snap.get("test")[1].alarms.length,1);
console.log("PASS owner-only requests, duplicate rejection and old firmware fallback");

bridge.env={AI:{run:async (_,prompt)=>({response:JSON.parse(prompt.messages[1].content).question})}};
const ownerOp=(op,args={},channel="paired")=>bridge.appRequest(channel,{board:"test"},{id:op,op,args});
for (const op of ["chat","continue","inspect","pulse","retryUpdate"])
  assert.equal((await ownerOp(op,{},"visitor")).ok,false);
bridge.exchange=async cmd=>cmd.op==="chat" ? {chat:"Last conversation"} :
    {mode:7,uptime:123,firmware:"test",build:"a".repeat(64),brightness:50,rows:[],rev:44,
     noteAt:wallSeconds(zone),note:"Hello",style:2,briefing:1};
assert.equal((await ownerOp("chat")).chat,"Last conversation");
assert.equal((await ownerOp("continue",{question:"More?",context:"Hello"})).answer,"More?");
const inspect=await ownerOp("inspect");
assert.equal(inspect.state.note,"Hello");
assert.equal(inspect.state.mode,7);
assert.equal(inspect.state.style,2);
assert.equal(inspect.state.firmware,"test");
bridge.pulse={board:"test",mode:3,progress:22,ts:Date.now()};
assert.equal((await ownerOp("pulse")).mode,3);
bridge.pulse.ts-=111000;
assert.equal((await ownerOp("pulse")).mode,undefined);
assert.throws(()=>controlCommand({key:"note",text:"💤".repeat(19),at:Date.now()/1000},zone));
assert.throws(()=>controlCommand({key:"style",value:6},zone));
assert.throws(()=>controlCommand({key:"update",hash:"old"},zone,{hash:"new"}));
console.log("PASS private chat, hardware snapshot, status expiry and validation");

// Alarm exception undo-skip, plus string date/omit in rows().
assert.deepEqual(controlCommand({ key: "exception", value: 0 }, zone), { key: "exception", value: 0 });

const parsedRows = bridge.rows([
  { id: "d1", time: "07:15", days: [], window: 20, on: true, tone: 7, date: "20261225" },
  { id: "r1", time: "06:45", days: [1, 2, 3, 4, 5], window: 30, on: true, omit: "20261222" },
]);
assert.equal(parsedRows[0].targetDate, 20261225);
assert.equal(parsedRows[0].tone, 7);
assert.equal(parsedRows[1].omit, 20261222);
console.log("PASS alarm exception undo-skip and dated/omit alarms");
