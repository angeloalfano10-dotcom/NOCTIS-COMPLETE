export const consolePage = String.raw`<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>NOCTIS · Control center</title>
<style>
*{box-sizing:border-box}body{margin:0;color:#f5f6fb;background:#10131c;font:16px/1.5 system-ui,sans-serif;--muted:#b2b9cd;--line:#313748;--sun:#ffbf7e;--ok:#8fe0a8;--bad:#ff9d94}
main,header{width:min(1080px,91vw);margin:auto}header,.row,.actions{display:flex;gap:14px;align-items:center;justify-content:space-between;flex-wrap:wrap}
header{min-height:86px;border-bottom:1px solid var(--line);padding:10px 0}header strong{letter-spacing:.18em;font-size:15px;display:flex;align-items:center;gap:16px}
i{display:inline-block;width:11px;height:20px;border-radius:8px;background:currentColor;box-shadow:17px 0 currentColor;margin-right:18px}
h1,h2,h3,p{margin:0}h1{font-size:clamp(34px,5vw,58px);letter-spacing:-.05em;line-height:1.04;font-weight:600}h2{font-size:21px;letter-spacing:-.03em}h3{font-size:16px}
p,small,time,label,dt{color:var(--muted)}small,th{font:500 13px/1.5 ui-monospace,monospace;letter-spacing:.03em}
button,input,textarea,select{font:inherit;color:inherit;border:1px solid #444d61;background:#202635;border-radius:12px;padding:11px 16px}button{cursor:pointer;font-weight:600}
button:hover{border-color:var(--sun)}button:disabled{opacity:.5;cursor:default}button.primary{background:var(--sun);color:#281c13;border-color:transparent}
input:not([type=checkbox]):not([type=range]),textarea,select{width:100%;margin:7px 0 16px;background:#111621}input[type=checkbox]{width:19px;height:19px;accent-color:var(--sun);margin:0}
input[type=range]{width:100%;accent-color:var(--sun);margin:10px 0 18px;padding:0;border:0;background:none}:focus-visible{outline:3px solid #fff;outline-offset:3px}
section{margin:32px 0}.sky{background:radial-gradient(ellipse at 87% 132%,#db895e 0%,#624046 23%,transparent 56%),linear-gradient(125deg,#1b2036,#272f55);padding:clamp(23px,4vw,48px);border-radius:26px;overflow:hidden;position:relative}
.sky small{color:#ffcca0}.sky h1{margin:12px 0}.sky p{color:#d8dced;max-width:56ch}.sky .row{margin-top:32px}.sky i{position:absolute;right:13%;top:20%;width:30px;height:50px;box-shadow:51px 0 currentColor,0 0 60px #fff3;transform:rotate(5deg)}
#login{max-width:475px;margin:9vh auto}#login h1{font-size:37px}#login p{margin-bottom:20px}
nav{display:flex;gap:6px;flex-wrap:wrap}nav button{border-color:transparent;background:none;color:var(--muted);padding:9px 15px}nav button[aria-current=page]{background:#202635;color:#fff;border-color:#444d61}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(290px,1fr));gap:18px;margin:26px 0}.card{border:1px solid var(--line);border-radius:20px;padding:22px;background:#151a27;min-width:0}.card h2{margin-bottom:12px}.card.wide{grid-column:1/-1}
dl{margin:0;display:grid;grid-template-columns:auto 1fr;gap:7px 18px}dd{margin:0;text-align:right;overflow-wrap:anywhere}dt{white-space:nowrap}
.good{color:var(--ok)}.warn{color:var(--bad)}output{float:right;color:#fff}pre{margin:0;max-height:260px;overflow:auto;font:12px/1.55 ui-monospace,monospace;color:var(--muted);white-space:pre-wrap;overflow-wrap:anywhere}
.alarm{display:grid;grid-template-columns:auto auto 1fr;gap:10px 18px;align-items:center;margin:0 0 14px}.alarm input[type=time]{width:auto;margin:0}.alarm select{width:auto;margin:0;padding:9px 12px}
.days{display:flex;gap:5px;flex-wrap:wrap}.days button{width:40px;height:40px;padding:0;border-radius:50%}.days button[aria-pressed=true]{background:var(--sun);color:#281c13;border-color:transparent}
.opts{display:flex;gap:10px;flex-wrap:wrap;grid-column:1/-1;align-items:center}.opts label{display:flex;gap:8px;align-items:center}.chips{display:flex;gap:8px;flex-wrap:wrap;margin:12px 0}
.actions{justify-content:flex-start}.table{overflow:auto}table{width:100%;border-collapse:collapse;white-space:nowrap}td,th{text-align:left;padding:17px 10px;border-bottom:1px solid var(--line)}th{color:var(--muted)}
td:first-child{width:36px}td small{display:block;color:var(--muted)}progress{accent-color:var(--sun);width:105px}dialog{border:1px solid var(--line);border-radius:24px;color:inherit;background:#191e2c;padding:28px;width:min(460px,92vw)}dialog::backdrop{background:#050811c9}
dialog p{margin:12px 0 20px}#notice{color:#ffcf9f;min-height:24px;overflow-wrap:anywhere;position:sticky;bottom:0;background:#10131cf0;padding:8px 0}#build{display:block;margin-top:16px}#notes{white-space:pre-wrap;overflow-wrap:anywhere}
.devlist{display:grid;gap:12px;margin:16px 0}.devcard{border:1px solid var(--line);border-radius:18px;padding:18px 20px;background:#151a27;display:flex;align-items:center;justify-content:space-between;gap:16px;flex-wrap:wrap}
.devinfo{display:grid;gap:4px;min-width:180px}.devinfo strong{font-size:17px;letter-spacing:-.01em}.pill{display:inline-flex;align-items:center;gap:6px;font-size:13px;font-weight:600;padding:4px 10px;border-radius:99px;background:#232a3c;color:#d6dced;width:fit-content}
.pill.ok{background:#183324;color:var(--ok)}.pill.warn{background:#3a2120;color:var(--bad)}.pill.busy{background:#3a2c18;color:var(--sun)}
.remember{display:flex;align-items:center;gap:10px;margin:0 0 18px;cursor:pointer;color:#d8dced;font-size:14px}
details.help{margin-top:18px;border-top:1px solid rgba(255,255,255,.14);padding-top:14px;font-size:14px}details.help summary{cursor:pointer;color:#ffcca0;font-weight:600;list-style:none}
details.help pre{margin:10px 0 8px;padding:10px 12px;background:#0d1018;border:1px solid var(--line);border-radius:10px;color:#f5f6fb;font-size:13px}
.copyrow{display:flex;gap:8px;align-items:center;flex-wrap:wrap}.tech{margin-top:12px;font-size:13px;color:var(--muted)}
[hidden]{display:none!important}@media(max-width:720px){.sky i{display:none}.sky .row{margin-top:20px}button{font-size:14px}.actions{gap:7px}td,th{padding:14px 6px}.alarm{grid-template-columns:1fr}.devcard{flex-direction:column;align-items:flex-start}}
</style>
<header><strong><i></i>NOCTIS</strong>
<nav id="tabs" aria-label="Sections" hidden><button data-tab="home">Home</button><button data-tab="alarms">Alarms</button><button data-tab="controls">Controls</button><button data-tab="updates">Updates</button></nav>
<button id="logout" hidden>Sign out</button></header>
<main>
<section id="login" class="sky"><h1>NOCTIS updates</h1><p>Sign in once to check your clock and push wireless updates. Your key stays saved on this browser.</p>
<form id="auth"><label>Admin key<input id="token" type="password" autocomplete="current-password" placeholder="Paste your release key" required></label>
<label class="remember"><input type="checkbox" id="remember"> Keep me signed in for this browser tab</label>
<button class="primary">Sign in</button></form>
<details class="help"><summary>Forgot your key?</summary>
<p style="margin-top:8px">Run <code>cloud\reset-token.bat</code> on your PC (or the command below) to rotate your key and update GitHub Secrets.</p>
<pre id="resetcmd">npm --prefix cloud run reset-token</pre>
<div class="copyrow"><button type="button" id="copycmd">Copy command</button></div>
<small style="display:block;margin-top:8px">Paste the new key into <code>NOCTIS_RELEASE_TOKEN</code> in your repository secrets, then sign in above.</small>
</details></section>
<div id="dash" hidden>

<div id="p-home">
<section class="sky"><i></i><small id="hs">NOCTIS</small><h1 id="ht">Checking in…</h1><p id="hp"></p>
<div class="row"><span id="ha"></span><div class="actions"><button id="syncnow" class="primary">Check in now</button></div></div></section>
<div class="grid" id="cards"></div>
</div>

<div id="p-alarms" hidden>
<div class="row" style="margin-top:28px"><h2>Alarms on the bedside NOCTIS</h2><small id="arev"></small></div>
<p style="margin:8px 0 22px">Changes go to the device and are confirmed by it, exactly like the iPhone app. If the phone changed an alarm first, you will be asked to refresh.</p>
<div id="alist"></div>
<div class="actions"><button id="aadd">Add alarm</button><button id="asave" class="primary">Save to NOCTIS</button><button id="adiscard">Discard changes</button></div>
</div>

<div id="p-controls" hidden>
<div class="grid">
<div class="card"><h2>Sound and light</h2>
<label for="vol">Volume <output id="volo"></output></label><input type="range" id="vol" min="0" max="100">
<label for="bri">Brightness <output id="brio"></output></label><input type="range" id="bri" min="5" max="100">
<label for="disp">Night display</label><select id="disp"><option value="0">Eyes</option><option value="1">Dim clock</option><option value="2">Dark</option></select></div>
<div class="card"><h2>Character</h2>
<label for="style">Face style</label><select id="style"></select>
<label for="brief">Morning briefing</label><select id="brief"><option value="0">Full</option><option value="1">Brief</option><option value="2">Calendar only</option></select>
<button id="hop">Make NOCTIS hop</button></div>
<div class="card"><h2>Sleep tracking</h2><p>The same as the phone's Start sleep. NOCTIS listens to the room and keeps the night safe until a phone collects it.</p>
<div class="actions" style="margin-top:14px"><button id="sleepstart" class="primary">Start sleep</button><button id="sleepend">End sleep</button></div><p id="sleepnote" style="margin-top:12px"></p></div>
<div class="card wide"><h2>Message for the bedside</h2><p>NOCTIS shows and reads it at the time you choose. Leave it empty and send to clear a waiting message.</p>
<form id="noteform"><label for="notet">Message (up to 72 characters)</label><input id="notet" maxlength="72" autocomplete="off">
<label for="notea">Deliver at <span id="zone"></span></label><input id="notea" type="datetime-local">
<div class="actions"><button class="primary">Schedule message</button><button type="button" id="noteclear">Clear waiting message</button></div></form></div>
</div></div>

<div id="p-updates" hidden>
<section class="sky"><i></i><small id="status">WIRELESS UPDATES</small><h1 id="version"></h1><p id="notes"></p>
<details class="tech"><summary style="cursor:pointer">Build details</summary><small id="build"></small></details>
<div class="row"><button id="upload" class="primary">Upload new update</button><div class="actions"><span id="totals"></span><button id="pause">Pause updates</button></div></div></section>
<div class="row"><h2>Your clocks</h2><button id="reload">Refresh</button></div>
<div id="devices" class="devlist"></div>
<p id="empty" style="margin:16px 0">Your NOCTIS will appear here as soon as it checks in over Wi-Fi.</p>
<div class="actions" style="margin-top:12px"><button id="everyone" class="primary">Update all clocks</button></div>
<section><p>NOCTIS updates safely in the background. It waits if you’re asleep, snoozing, or within an hour of an alarm.</p></section>
</div>

</div>
<p role="status" id="notice"></p>
<dialog id="modal"><form id="fileform"><h2>Stage a release</h2><p>Choose the 4B fleet app binary. Staging never starts an update.</p>
<label>Application image<input type="file" id="file" accept=".bin" required></label>
<label>What changed?<textarea id="changes" rows="3" maxlength="240" required></textarea></label>
<div class="row"><button type="button" id="back">Cancel</button><button class="primary" id="stage">Verify &amp; stage</button></div><p id="error" role="alert"></p></form></dialog>
</main>
<script>
const $=id=>document.getElementById(id), chosen=new Set();
const STYLES=["Original","Playful","Sleepy","Curious","Minimal","Energetic"],DISPLAYS=["Eyes","Dim clock","Dark"],BRIEFS=["Full","Brief","Calendar only"],
 TONES=["Chimes","Birds","Rain","Waves"],WINDOWS=[0,10,20,30,45],DAYS=["M","T","W","T","F","S","S"],
 DAYN=["Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday"];
let token="",ov=null,state={devices:[],latest:null,paused:false},timer,busy=false,tab="home",draft=null,draftRev=null,dirty=false;
function el(tag,attrs,...kids){const e=document.createElement(tag);for(const[k,v]of Object.entries(attrs||{})){if(k==="class")e.className=v;else if(k.startsWith("on"))e[k]=v;else if(v===true)e.setAttribute(k,"");else if(v!==false&&v!=null)e.setAttribute(k,v)}e.append(...kids.flat().filter(x=>x!=null&&x!==false));return e}
async function call(url,body,headers={}){
 const res=await fetch(url,{method:body===undefined?"GET":"POST",headers:{authorization:"Bearer "+token,...headers},body});
 let data={};try{data=await res.json()}catch(e){}
 if(!res.ok)throw Error(data.error||"Request failed ("+res.status+")");return data;
}
const con=(p,b)=>call("/admin/console/"+p,b===undefined?undefined:JSON.stringify(b));
const rel=(p,b,h)=>call("/admin/releases"+(p||""),b||undefined,h);
const note=t=>{$("notice").textContent=t};
function ago(t){if(!t)return"never";const s=Math.max(0,Math.round((Date.now()-t)/1000));if(s<60)return s+" s ago";if(s<3600)return Math.round(s/60)+" min ago";if(s<86400)return Math.round(s/3600)+" h ago";return Math.round(s/86400)+" d ago"}
function dur(sec){const h=Math.floor(sec/3600),m=Math.floor(sec/60)%60;return h>=24?Math.floor(h/24)+"d "+h%24+"h":h+"h "+m+"m"}
function when(v){const n=Number(v),t=new Date(!isNaN(n)&&n<1e11?n*1000:isNaN(n)?v:n);return isNaN(t)?String(v):t.toLocaleDateString()}
function daysText(a){if(a.date)return"Once on "+a.date.slice(0,4)+"-"+a.date.slice(4,6)+"-"+a.date.slice(6);const d=a.days||[];if(!d.length)return"Once";if(d.length===7)return"Every day";
 if(d.join()==="1,2,3,4,5")return"Weekdays";if(d.join()==="6,7")return"Weekend";return d.map(n=>DAYN[n-1].slice(0,3)).join(" ")}
function card(title,rows,extra){return el("div",{class:"card"},el("h2",{},title),el("dl",{},rows.filter(Boolean).flatMap(([k,v,c])=>[el("dt",{},k),el("dd",{class:c||""},v)])),extra)}
const yes=(v,a="Connected",b="Not connected")=>v?[a,"good"]:[b,"warn"];

function showTab(name){
 tab=name;for(const t of["home","alarms","controls","updates"])$("p-"+t).hidden=t!==name;
 for(const b of $("tabs").querySelectorAll("button"))b.dataset.tab===name?b.setAttribute("aria-current","page"):b.removeAttribute("aria-current");
 history.replaceState(null,"","#"+name);
}
function renderHome(){
 const d=ov&&ov.device;
 if(!d){$("hs").textContent="NOCTIS";$("ht").textContent="No bedside NOCTIS yet";$("hp").textContent=ovError||"Link a phone to a NOCTIS first.";$("ha").textContent="";$("cards").replaceChildren();renderPhonesOnly();return}
 $("hs").textContent=!d.heard?"NOT HEARD YET":d.online?"● ONLINE":"○ OFFLINE";
 $("ht").textContent=d.online?d.phaseLabel:d.heard?"Not answering":"Waiting for NOCTIS";
 $("hp").textContent=d.heard?["Heard "+ago(d.heard),Number.isInteger(d.rssi)&&d.rssi?d.rssi+" dBm Wi-Fi":"",d.uptime?"up "+dur(d.uptime):"",ov.now].filter(Boolean).join("  ·  "):"The bridge has not received an answer from the device yet.";
 const on=(d.alarms||[]).filter(a=>a.on).sort((a,b)=>a.time<b.time?-1:1);
 $("ha").textContent=on.length?on.length+" alarm"+(on.length>1?"s":"")+" on  ·  first at "+on[0].time+"  ·  "+daysText(on[0]):"No alarms are on";
 const s=ov.services||{},b=ov.bridge||{};
 const cards=[
  card("Device",[["Firmware",d.firmware||"—"],["Build",d.build?d.build.slice(0,12):"—"],["Volume",Number.isInteger(d.volume)?d.volume+"%":"—"],["Brightness",Number.isInteger(d.brightness)?d.brightness+"%":"—"],
   ["Night display",DISPLAYS[d.display]||"—"],["Face",STYLES[d.style]||"—"],["Briefing",BRIEFS[d.briefing]||"—"],["Sleep tracking",d.tracking?"On":"Off"],
   d.note?["Waiting message",d.note]:null]),
  card("Connections",[["Bridge","Running","good"],["Voice assistant",...yes(b.assistant)],
   s.checked?["Calendar",...yes(s.calendar,"Linked","Not linked")]:null,s.checked?["Gmail",...yes(s.gmail,"Linked","Not linked")]:null,
   s.personality?["Personality",s.personality]:null,s.voice?["Voice",s.voice]:null]),
  card("Phones and Watch",(ov.phones||[]).length?[...ov.phones.map((p,i)=>[p.owner?"Owner phone":"Phone "+(i+1),"linked "+when(p.linked)]),["Last phone activity",ago(b.phoneSeen)],
   ["Apple Watch","syncs through the phone"]]:[["Phones","None linked","warn"]]),
  card("OS updates",[["Staged build",state.latest?"OS "+state.latest.version:"None"],["Installed",state.devices.filter(x=>x.state==="installed").length+" of "+state.devices.length],
   ["Rollout",state.paused?"Paused":"Active"]],el("div",{class:"chips"},el("button",{onclick:()=>showTab("updates")},"Open updates"))),
  el("div",{class:"card wide"},el("h2",{},"Recent activity"),el("pre",{},(ov.log||[]).slice(-14).join("\n")||"Nothing yet."))
 ];
 $("cards").replaceChildren(...cards);
}
let ovError="";
function renderPhonesOnly(){}
function setIf(id,v){const e=$(id);if(document.activeElement!==e&&v!==undefined&&v!==null)e.value=v}
function renderControls(){
 const d=ov&&ov.device;if(!d||!d.heard)return;
 setIf("vol",d.volume);setIf("bri",d.brightness);setIf("disp",d.display);setIf("style",d.style);setIf("brief",d.briefing);
 $("volo").textContent=Number.isInteger(d.volume)?d.volume+"%":"";$("brio").textContent=Number.isInteger(d.brightness)?d.brightness+"%":"";
 $("zone").textContent=d.zone?"(browser time; the device is in "+d.zone+")":"";
 for(const id of["vol","bri","disp","style","brief","hop"])$(id).disabled=!d.online||!Number.isInteger(d.volume);
}
function copyAlarms(){const d=ov&&ov.device;if(!d||!d.alarms||dirty)return;draft=d.alarms.map(a=>({...a,days:[...(a.days||[])]}));draftRev=d.revision;renderAlarms()}
function renderAlarms(){
 const box=$("alist");if(!draft){box.replaceChildren(el("p",{},"No alarm list from NOCTIS yet. Use Check in now on the Home tab."));return}
 $("arev").textContent="Revision "+draftRev+(dirty?"  ·  unsaved changes":"");
 box.replaceChildren(...draft.map((a,i)=>el("div",{class:"card alarm"},
  el("input",{type:"time",value:a.time,"aria-label":"Alarm time",onchange:e=>{a.time=e.target.value;edit()}}),
  el("label",{},el("input",{type:"checkbox",checked:!!a.on,onchange:e=>{a.on=e.target.checked;edit()}})," On"),
  el("div",{class:"days"},DAYS.map((n,k)=>el("button",{type:"button","aria-pressed":String(a.days.includes(k+1)),"aria-label":DAYN[k],disabled:!!a.date,onclick:()=>{const at=a.days.indexOf(k+1);at<0?a.days.push(k+1):a.days.splice(at,1);a.days.sort();edit()}},n))),
  el("div",{class:"opts"},
   el("label",{},"Wake window",pick(WINDOWS,a.window,v=>v?v+" min":"Exact",v=>{a.window=+v;edit()})),
   el("label",{},"Sound",pick(TONES.map((_,n)=>n),a.tone,v=>TONES[v],v=>{a.tone=v===""?undefined:+v;edit()},true)),
   el("span",{},daysText(a)+(a.omit?"  ·  skipping one day":"")),
   el("button",{type:"button",onclick:()=>{draft.splice(i,1);edit()}},"Delete")))));
}
function pick(values,current,label,change,blank){
 const s=el("select",{onchange:e=>change(e.target.value)});s.style.margin="0";
 if(blank||current===undefined)s.append(el("option",{value:""},"Default"));
 for(const v of values)s.append(el("option",{value:v,selected:v===current},label(v)));
 return s;
}
function edit(){dirty=true;renderAlarms()}
$("aadd").onclick=()=>{if(!draft)return;if(draft.length>=8)return note("NOCTIS holds up to eight alarms.");draft.push({id:"w"+Math.random().toString(36).slice(2,10),time:"07:30",days:[1,2,3,4,5],window:20,on:true,tone:0});edit()};
$("adiscard").onclick=()=>{dirty=false;copyAlarms();note("Changes discarded.")};
$("asave").onclick=async()=>{
 if(!draft||!dirty)return note("Nothing to save.");if(busy)return;busy=true;$("asave").disabled=true;note("Saving to NOCTIS…");
 try{
  const list=draft.map(a=>{
   const r={id:a.id,time:a.time,days:a.date?[]:a.days,window:a.window,on:!!a.on};
   if(a.tone!==undefined)r.tone=a.tone;
   if(a.date!==undefined&&a.date!=="")r.date=String(a.date);
   if(a.targetDate!==undefined&&a.targetDate!=="")r.targetDate=a.targetDate;
   if(a.omit!==undefined&&a.omit!=null&&a.omit!=="")r.omit=String(a.omit);
   if(a.zone!==undefined)r.zone=a.zone;
   return r;
  });
  const payload={list,revision:draftRev};
  if(ov&&ov.device&&ov.device.zone)payload.boardZone=ov.device.zone;
  const r=await con("alarms",payload);ov.device=r.device;dirty=false;copyAlarms();renderHome();note("Saved. NOCTIS confirmed the alarms.");
 }catch(e){note(e.message)}finally{busy=false;$("asave").disabled=false}
};
async function send(key,value,msg){
 if(busy)return;busy=true;note("Sending to NOCTIS…");
 try{const r=await con("device",{key,value});ov.device=r.device;renderHome();renderControls();note(msg||"NOCTIS confirmed.")}
 catch(e){note(e.message);renderControls()}finally{busy=false}
}
$("vol").onchange=e=>send("volume",+e.target.value,"Volume set.");$("bri").onchange=e=>send("brightness",+e.target.value,"Brightness set.");
$("vol").oninput=e=>$("volo").textContent=e.target.value+"%";$("bri").oninput=e=>$("brio").textContent=e.target.value+"%";
$("disp").onchange=e=>send("display",+e.target.value,"Night display changed.");$("style").onchange=e=>send("style",+e.target.value,"Face style changed.");
$("brief").onchange=e=>send("briefing",+e.target.value,"Briefing changed.");$("hop").onclick=()=>send("hop",1,"NOCTIS hopped.");
$("style").replaceChildren(...STYLES.map((n,i)=>el("option",{value:i},n)));
$("noteform").onsubmit=async e=>{
 e.preventDefault();if(busy)return;const text=$("notet").value.trim(),at=Math.floor(new Date($("notea").value).getTime()/1000);
 if(!text)return note("Type a message first, or use Clear.");if(!at)return note("Choose when NOCTIS should deliver it.");
 busy=true;try{const r=await con("note",{text,at});ov.device=r.device;$("notet").value="";renderHome();note("Message scheduled.")}catch(err){note(err.message)}finally{busy=false}
};
$("noteclear").onclick=async()=>{if(busy)return;busy=true;try{const r=await con("note",{text:""});ov.device=r.device;renderHome();note("Waiting message cleared.")}catch(err){note(err.message)}finally{busy=false}};
let sleepAt=null;
$("sleepstart").onclick=async()=>{if(busy)return;busy=true;note("Asking NOCTIS to start…");
 try{const r=await con("sleep/start",{});sleepAt=r.start;$("sleepnote").textContent="Tracking since "+new Date().toLocaleTimeString();note("Sleep started.")}catch(e){note(e.message)}finally{busy=false}};
$("sleepend").onclick=async()=>{if(busy)return;if(!sleepAt)return note("Start sleep here first, or end it on the device or the phone.");busy=true;note("Asking NOCTIS for the night…");
 try{const r=await con("sleep/end",{start:sleepAt});$("sleepnote").textContent="Night recorded: about "+r.minutes+" min";sleepAt=null;note("Night ended.")}catch(e){note(e.message)}finally{busy=false}};
$("syncnow").onclick=async()=>{if(busy)return;busy=true;$("syncnow").disabled=true;note("Asking NOCTIS…");
 try{const r=await con("refresh",{});ov.device=r.device;renderAll();note("NOCTIS answered.")}catch(e){note(e.message)}finally{busy=false;$("syncnow").disabled=false}};

/* ---------- updates (simple, one-click friendly) ---------- */
const STORAGE_KEY="noctis_release_key";
function friendlyState(d){
 if(d.state==="installed")return["Up to date","ok"];
 if(d.state==="downloading")return["Downloading "+(d.percent||0)+"%","busy"];
 if(d.state==="verifying")return["Finishing up…","busy"];
 if(d.state==="queued")return[d.ready?"Starting soon":"Waiting for a quiet moment","busy"];
 if(d.state==="failed")return["Needs retry","warn"];
 if(d.state==="available")return["Update ready",""];
 return["Not seen yet",""];
}
function renderUpdates(){
 const {devices,latest,paused}=state;
 $("version").textContent=latest?"OS "+latest.version:"No update uploaded yet";
 $("status").textContent=paused?"UPDATES PAUSED":"WIRELESS UPDATES";
 $("notes").textContent=latest?.notes||"Upload a firmware file here, or push a fw-v tag on GitHub to publish one automatically.";
 $("build").textContent=latest?"Build "+latest.build.slice(0,12)+" · "+(latest.size/1048576).toFixed(2)+" MB · SHA-256 "+latest.hash.slice(0,12):"No build staged yet.";
 const done=devices.filter(d=>d.state==="installed").length;
 $("totals").textContent=devices.length?done+" of "+devices.length+" up to date":"";
 $("pause").disabled=!latest;$("pause").textContent=paused?"Resume updates":"Pause updates";
 const available=devices.filter(d=>d.build&&d.build!==latest?.build&&!["downloading","verifying","queued"].includes(d.state));
 $("everyone").disabled=!latest||!available.length;
 $("empty").hidden=devices.length>0;
 const box=$("devices");
 box.replaceChildren(...devices.map(d=>{
  const [label,cls]=friendlyState(d);
  const canUpdate=latest&&d.build&&d.build!==latest.build&&!["downloading","verifying","queued"].includes(d.state);
  const canCancel=latest&&d.state==="queued";
  const info=el("div",{class:"devinfo"},
   el("strong",{},d.name),
   el("span",{class:"pill "+cls},label),
   el("small",{},"Last seen "+ago(d.seen)),
   d.state==="downloading"?el("progress",{max:100,value:d.percent||0}):null
  );
  const actBtn=canCancel?el("button",{onclick:()=>actOne("cancel",d.name)},"Cancel")
   :canUpdate?el("button",{class:"primary",onclick:()=>actOne("queue",d.name)},d.state==="failed"?"Retry update":"Update now")
   :null;
  return el("div",{class:"devcard"},info,actBtn);
 }));
}
function renderAll(){renderHome();renderControls();copyAlarms();renderUpdates()}
async function refresh(){
 if(!token||busy)return;
 const [o,r]=await Promise.allSettled([con("overview"),rel("")]);
 if(!token)return;
 const bad=[o,r].find(x=>x.status==="rejected"&&/Sign in|Too many/.test(x.reason.message));
 if(bad){
  note(bad.reason.message==="Sign in with the release token."?"That key didn’t work. Check it or reset it below.":bad.reason.message);
  token="";try{sessionStorage.removeItem(STORAGE_KEY);localStorage.removeItem(STORAGE_KEY)}catch{}
  $("login").hidden=false;$("dash").hidden=$("tabs").hidden=$("logout").hidden=true;
  clearInterval(timer);return;
 }
 if(r.status==="fulfilled")state=r.value;
 if(o.status==="fulfilled"){ov=o.value;ovError=""}else{ov=null;ovError=o.reason.message}
 $("login").hidden=true;$("dash").hidden=$("tabs").hidden=$("logout").hidden=false;renderAll();
}
$("auth").onsubmit=async e=>{
 e.preventDefault();token=$("token").value.trim();$("token").value="";note("");
 try{localStorage.removeItem(STORAGE_KEY)}catch{}
 if($("remember").checked){try{sessionStorage.setItem(STORAGE_KEY,token)}catch{}}else{try{sessionStorage.removeItem(STORAGE_KEY)}catch{}}
 await refresh();clearInterval(timer);
 if($("login").hidden){timer=setInterval(refresh,15000);note("Signed in.");}
};
$("copycmd").onclick=async()=>{try{await navigator.clipboard.writeText($("resetcmd").textContent);note("Command copied.")}catch{note("Select and copy the command above.")}};
$("logout").onclick=()=>{try{sessionStorage.removeItem(STORAGE_KEY);localStorage.removeItem(STORAGE_KEY)}catch{}token="";clearInterval(timer);location.reload()};
$("reload").onclick=refresh;
for(const b of $("tabs").querySelectorAll("button"))b.onclick=()=>showTab(b.dataset.tab);
$("upload").onclick=()=>{$("error").textContent="";$("modal").showModal()};$("back").onclick=()=>$("modal").close();
$("fileform").onsubmit=async e=>{e.preventDefault();const file=$("file").files[0];busy=true;$("stage").disabled=true;
try{if(file.size>0x3f0000)throw Error("Too large for NOCTIS.");$("error").textContent="Uploading and verifying…";await rel("/upload",file,{"x-release-notes":encodeURIComponent($("changes").value)});$("modal").close();chosen.clear();note("Update uploaded. Tap Update now to send it to your clock.")}
catch(err){$("error").textContent=err.message}finally{busy=false;$("stage").disabled=false;await refresh()}};
async function actOne(action,name){
 if(busy)return;busy=true;note(action==="cancel"?"Cancelling…":"Sending update to "+name+"…");
 try{await rel("/queue",JSON.stringify({action,names:[name],hash:state.latest.hash}));note(action==="cancel"?"Update cancelled.":name+" will update when idle.")}
 catch(e){note(e.message)}finally{busy=false;await refresh()}
}
async function act(action,all=false){
 const names=all?state.devices.filter(d=>d.build&&d.build!==state.latest.build&&!["downloading","verifying","queued"].includes(d.state)).map(d=>d.name):Array.from(chosen);
 if(busy)return;busy=true;
 try{const r=await rel("/queue",JSON.stringify({action,names,hash:state.latest.hash}));chosen.clear();note(r.changed===undefined?"Updates "+action+"d.":r.changed+" clock(s) queued.")}catch(e){note(e.message)}finally{busy=false;await refresh()}
}
$("pause").onclick=()=>act(state.paused?"resume":"pause");$("everyone").onclick=()=>act("queue",true);
const defaultTab=location.pathname==="/releases"?"updates":"home";
showTab(["home","alarms","controls","updates"].includes(location.hash.slice(1))?location.hash.slice(1):defaultTab);
try{localStorage.removeItem(STORAGE_KEY);const saved=sessionStorage.getItem(STORAGE_KEY);if(saved){token=saved;refresh().then(()=>{if($("login").hidden)timer=setInterval(refresh,15000)})}}catch{}
</script></html>`;
