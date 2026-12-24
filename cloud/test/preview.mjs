// Isolated, loopback-only rehearsal of the control center. No live credentials, bridge, hardware or disk storage.
import {createServer} from "node:http";
import {fleet} from "../src/fleet.js";
import {consoleRoute} from "../src/console.js";
import {controlCommand} from "../src/control.js";
import {randomHex,seal,unseal,unhex,sha256hex} from "../src/crypto.js";
import {wallSeconds} from "../src/time.js";
const devices=["Studio","Bedroom","Workshop","Nightstand"].map(name=>({name,topic:name,key:randomHex(32),timezone:"UTC",build:randomHex(32)}));
const db=new Map();
// A pretend bedside NOCTIS that answers like the real board does, so every control on the page really works.
const board={name:"Nightstand",display_name:"NOCTIS",timezone:"UTC"};
const toy={alarms:[{id:"school",time:"07:00",on:true,window:20,days:[1,2,3,4,5],tone:1,light:10},{id:"weekend",time:"09:30",on:true,window:45,days:[6,7],tone:3,light:20},
  {id:"exam",time:"06:30",on:false,window:0,days:[],date:"20261220",tone:0,light:5}],
  revision:11,volume:45,brightness:70,display:1,style:1,briefing:0,mode:0,uptime:93000,rssi:-61,build:devices[3].build,firmware:"2.0.0-rehearsal"};
const bridge={
  env:{RELEASE_TOKEN:"preview",ALLOW_UNSIGNED_OTA:"test-only",NOCTIS_FLEET:JSON.stringify(devices)},
  bedside:{board:board.name,topic:"Nightstand",key:devices[3].key,owner:await sha256hex("phone-a")},
  byName:new Map([[board.name,board]]),log(){},snap:new Map(),relay:{topics:new Map([["a",1],["b",1]])},
  lines:["12:00:01 [Nightstand] app: pulse","12:00:20 [Nightstand] app: alarms","12:01:02 [Nightstand] web console: control volume"],
  st:{links:{"phone-a":{linked:Date.now()-9*86400000,board:board.name},"phone-b":{linked:Date.now()-2*86400000,board:board.name}}},
  phoneSeen:Date.now()-40000,agentUp:()=>true,
  appState:async()=>({assistant:true,calendar:{linked:true},gmail:{linked:false},settings:{personality:"Calm",voice:"Soft"}}),
  async boardSnapshot(){toy.mode=Math.floor(Date.now()/20000)%3===0?1:0;this.snap.set(board.name,[Date.now(),structuredClone(toy)])},
  async bedRequest(_owner,_channel,_rid,op,args){
    if(op==="control"){
      const c=controlCommand(args,"UTC",null);
      if(c.key==="note"){toy.note=c.text;toy.noteAt=c.at}else if(c.key!=="hop")toy[c.key]=c.value;
    } else if(op==="alarms"){
      if(args.revision!==toy.revision)throw Error("Alarms changed on NOCTIS. Refresh first.");
      toy.alarms=args.list.map(a=>({...toy.alarms.find(o=>o.id===a.id),...a}));toy.revision++;
    }
    await this.boardSnapshot();return structuredClone(toy);
  },
  store:{get:k=>structuredClone(db.get(k)),put:(k,v)=>Object.entries(typeof k==="string"?{[k]:v}:k).forEach(([n,r])=>db.set(n,structuredClone(r))),
  delete:k=>[k].flat().forEach(n=>db.delete(n))}};
const origin="http://127.0.0.1:4862";
function send(path,options){
  const u=new URL(path,origin);
  if(u.pathname.startsWith("/admin/console/"))return consoleRoute(bridge,new Request(u,options),u);
  return fleet(bridge,new Request(u,options),u);
}
async function check(d,i){
  const nonce=randomHex(12),key=unhex(d.key);
  const ping={nonce,build:d.build,wall:wallSeconds("UTC"),valid:true,ready:i!==1||Date.now()%60000<20000};
  const res=await send("/fleet/check/"+d.topic,{method:"POST",body:await seal(key,JSON.stringify(ping),"fleet/check")});
  if(!res.ok)return;
  const offer=JSON.parse(await unseal(key,await res.text(),"fleet/reply/"+nonce));
  if(!offer.url)return;
  const image=await send(new URL(offer.url).pathname);
  if(image.ok && (await image.arrayBuffer()).byteLength===offer.size)d.build=db.get("fleet:release").build;
}
await Promise.all(devices.map(check));
setInterval(()=>devices.forEach(check),12000);
createServer(async(req,res)=>{
  try {
    if(req.headers.host!=="127.0.0.1:4862" || req.headers.origin && req.headers.origin!==origin) {res.writeHead(403).end();return}
    const chunks=[];let length=0;
    for await(const chunk of req){length+=chunk.length;if(length>0x3f0000){res.writeHead(413).end();return}chunks.push(chunk)}
    const url=new URL(req.url,origin);
    const reply=await send(url.pathname==="/" ? "/releases" : url.pathname,{method:req.method,headers:req.headers,body:length?Buffer.concat(chunks):undefined});
    res.writeHead(reply.status,Object.fromEntries(reply.headers));
    if((reply.headers.get("content-type")||"").startsWith("text/html"))
      res.end((await reply.text()).replace("Control center</h1>","Control center · rehearsal</h1>").replace("Release token","Use preview as the token"));
    else res.end(Buffer.from(await reply.arrayBuffer()));
  }catch{res.writeHead(400).end()}
}).listen(4862,"127.0.0.1",()=>console.log(origin+"/releases"));
