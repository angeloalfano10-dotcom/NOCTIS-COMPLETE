import * as THREE from 'three';
import {W,H,D,clamp,mix,ease,calm,Spring,cam,day,tail,home,sway,scene,drop,lakeAt,spin,draw,art,artTex,altitude} from './world.js';
import {estimate,learn,wakeAt,AWAKE,REM,LIGHT,DEEP,NAMES} from './stages.js';
import {night,random} from './nights.js';
import {range,surround,rockface,LENGTH,DEPTH,ALPS} from './range.js';
import {stl} from './terrain.js';
const $=s=>document.querySelector(s),$$=s=>[...document.querySelectorAll(s)],scale=()=>$('#phone').getBoundingClientRect().width/W;

/* ---------- the phone would buzz; here it clicks ---------- */
let ac;const buzz=(level=.3,f=1900,len=.012)=>{if(!navigator.userActivation?.hasBeenActive)return;navigator.vibrate?.(level>.5?12:6);if(!$('#snd').checked)return;
  ac??=new AudioContext;const t=ac.currentTime,o=ac.createOscillator(),g=ac.createGain();o.frequency.setValueAtTime(f,t);o.frequency.exponentialRampToValueAtTime(f*.4,t+len);
  g.gain.setValueAtTime(level*.09,t);g.gain.exponentialRampToValueAtTime(.0001,t+len*2.5);o.connect(g).connect(ac.destination);o.start(t);o.stop(t+len*3)};
const tick=()=>buzz(.22),hour=()=>buzz(.7,900,.02),thud=()=>buzz(1,170,.09);

/* ---------- time ---------- */
const NOW=21*60+14,BED=23*60+20,TOMORROW=1440;let alarm=7*60+30,edit=0;
const WD=[1,1,1,1,1,0,0],alarms=[{m:alarm,days:[...WD],win:30,sound:0,on:true},{m:540,days:WD.map(d=>1-d),win:0,sound:1,on:false}],SOUNDS=['Chimes','Birdsong'];
const daysWord=d=>{const s=d.join('');return s==='1111100'?'Weekdays':s==='0000011'?'Weekends':s==='1111111'?'Every day':s==='0000000'?'Once':['Mon','Tue','Wed','Thu','Fri','Sat','Sun'].filter((_,i)=>d[i]).join(', ')};
const parts=m=>{m=((Math.round(m)%1440)+1440)%1440;const h=Math.floor(m/60);return{t:`${h%12||12}:${String(m%60).padStart(2,'0')}`,half:h<12?'AM':'PM'}};
const say=m=>{const p=parts(m);return p.t+' '+p.half},span=m=>{m=Math.round(m);return m<60?`${m} min`:m%60?`${Math.floor(m/60)} h ${m%60} min`:`${m/60} h`};
const WORD=['','One','Two','Three','Four','Five','Six','Seven'];

/* ---------- the nights: 28 of them, read by the same engine the app uses ---------- */
const NIGHTS=[...Array(28)].map((_,i)=>{const r=random(i*77+5),last=i===27,wake=last?6*60+48:6*60+38+(r()*34|0),bed=last?23*60+20:22*60+48+(r()*84|0),hours=(wake+1440-bed)/60,noises=last?[[3.35,7]]:r()>.55?[[1+r()*4.5,3+r()*14]]:[];
  const n=night(i+40,{hours,latency:9+r()*14,cycle:89+r()*7,busy:last?1:.6+r()*r()*3.4,noises}),e=estimate(n.slots);return{...e,slots:n.slots,seed:i+1,bed,date:new Date(2026,11,22-27+i)}});
const CYCLE=learn(NIGHTS),LATENCY=Math.round(NIGHTS.slice(-7).reduce((a,n)=>a+n.latency,0)/7),last=NIGHTS[27];
const hhmm=m=>`${Math.floor(m/60)}:${String(Math.round(m)%60).padStart(2,'0')}`,mean=(a,f)=>a.reduce((s,n)=>s+f(n),0)/Math.max(1,a.length);


/* ---------- the clock: one on every screen, geared like a real one. Whatever it shows next, it turns there. ---------- */
const clock=new Spring(alarm+TOMORROW,70,15),clockY=new Spring(157,60,15),clockK=new Spring(1,60,15),clockO=new Spring(1,60,15);let halfWord='';
const reel=el=>{const a=document.createElement('span'),b=document.createElement('span');el.append(a,b);return(v,fmt)=>{const i=Math.floor(v+1e-6),f=clamp(v-i,0,1),x=fmt(i),y=fmt(i+1);if(a.textContent!==x)a.textContent=x;if(b.textContent!==y)b.textContent=y;a.style.transform=`translateY(${-f*92}%) rotateX(${f*58}deg)`;b.style.transform=`translateY(${(1-f)*92}%) rotateX(${(f-1)*58}deg)`;a.style.opacity=1-f*1.05;b.style.opacity=f*1.05-.05;return f>.5?y:x}};
const [rH,rT,rO]=['#c-h','#c-t','#c-o'].map(s=>reel($(s)));
function paintClock(scroll){const v=((clock.v%720)+720)%720,q=Math.abs(clock.s)<.4&&Math.abs(clock.v-Math.round(clock.v))<.03?Math.round(v):v,o=q%10,m=q%60,h=Math.floor(q/60)+Math.max(0,m-59);
  const s=rH(h,x=>String(x%12||12));$('#c-h').style.width=s.length*.6+'em';rT(Math.floor(m/10)+Math.max(0,o-9),x=>String(x%6));rO(o,x=>String(x%10));$('#c-o').style.filter=Math.abs(clock.s)>90?`blur(${Math.min(5,(Math.abs(clock.s)-90)/90)}px)`:'';
  const b=$('#big').style;b.transform=`translate(${sway.x.v*-46}px,${clockY.v-scroll}px) scale(${clockK.v})`;b.opacity=clamp(clockO.v,0,1)*clamp(1-scroll/150,0,1)}
function show(m,half,jump){let t=m+720*Math.round((clock.v-m)/720);jump?clock.jump(t):clock.to=t;if(half!==halfWord){halfWord=half;const d=half==='hours';$('#c-half').textContent=d?'m':half;$('#big b').textContent=d?'h':':';$('#big').classList.toggle('long',d)}}
const showTime=(m,jump)=>show(m,parts(m).half,jump);

/* ---------- the ranges: one per night ---------- */
const FAR=-42,NEXT=12.5,rock=rockface(),shelfRock=rockface(),solid=(g,m)=>{const a=new THREE.Mesh(g,m);a.customDepthMaterial=m.userData.depth;a.frustumCulled=false;return a};
const lone=solid(new THREE.BufferGeometry,rock);lone.castShadow=lone.receiveShadow=true;lone.position.z=FAR;scene.add(lone);
/* the Alps it belongs to */
const farRock=rockface(),alp=solid(new THREE.BufferGeometry,farRock);farRock.userData.u.uGrow.value=99;alp.receiveShadow=true;alp.visible=false;scene.add(alp);let alpReady=false,alpUp=0;surround().then(g=>{alp.geometry=g;alpReady=true});
const cache=new Map,full=i=>{if(!cache.has(i)){if(cache.size>9){const k=[...cache.keys()].find(k=>k!==chosen&&k!==27);cache.get(k).then(g=>g.dispose());cache.delete(k)}cache.set(i,range(NIGHTS[i]))}return cache.get(i)};
let chosen=27,ask=0;const rise=new Spring(0,5,5),hot=new Spring(0,20,9),mark=new Spring(0,300,32),touch=new Spring(0,160,24);
const loudAt=v=>{const l=lone.geometry.userData.loud;return l?l[clamp(v*l.length|0,0,l.length-1)]:0};let grew=99,whenGrown=null;
/** A night comes up out of the lake from bed to morning, and plays itself into your hand as it does. The one before goes under first. */
async function grow(i,slow,done){const me=++ask,swap=!slow&&lone.geometry.userData.loud&&rise.v>.2;whenGrown=null;if(swap){grew=99;[rise.k,rise.d]=[60,15];rise.to=0;hot.to=1}chosen=i;const[g]=await Promise.all([full(i),swap&&!calm?new Promise(r=>setTimeout(r,430)):0]);if(me!==ask)return;
  lone.geometry=g;rise.jump(0);rise.to=1.02;[rise.k,rise.d]=slow?[3.6,3.9]:[16,8];hot.jump(1);grew=0;whenGrown=done??null}
function growing(){if(grew>=40)return;const n=clamp(rise.v,0,1)*40|0;if(n>grew){for(let j=grew;j<n;j++)if(j%5===0)drop((j/40-.5)*LENGTH*home.big.v,FAR+DEPTH*.5*home.big.v,.55*Math.sqrt(home.big.v));grew=n;buzz(.1+loudAt(rise.v)*.85,220+loudAt(rise.v)*700,.025);if(n>=18){whenGrown?.();whenGrown=null}if(n>=40){hot.to=0;thud()}}}
shelfRock.userData.u.uAir.value.set(150,232);const shelf=new THREE.Group;scene.add(shelf);shelf.visible=false;let gp=27,gv=0,gheld=false,gl=27,building=0;const shelfZ=i=>FAR-(27-i)*NEXT;
/** Ranges are raised as they come into view, so the page opens at once. */
function fillShelf(){while(shelf.children.length<28){const m=solid(new THREE.BufferGeometry,shelfRock);m.position.z=shelfZ(shelf.children.length);m.castShadow=m.receiveShadow=true;shelf.add(m)}if(building>2)return;let best=-1;for(let i=0;i<28;i++)if(!shelf.children[i].userData.asked&&(best<0||Math.abs(i-gp)<Math.abs(best-gp)))best=i;
  if(best>=0){building++;shelf.children[best].userData.asked=true;range(NIGHTS[best],{cols:240,rows:130}).then(g=>{const m=shelf.children[best];m.geometry=g;Object.assign(m.userData,{made:true,up:0});building--})}}

/* ---------- hands ---------- */
const drag=(el,fn)=>{let on=false;const at=e=>{const r=$('#phone').getBoundingClientRect();return[(e.clientX-r.left)/scale(),(e.clientY-r.top)/scale()]};el.addEventListener('pointerdown',e=>{on=true;el.setPointerCapture(e.pointerId);fn('start',...at(e),e)});el.addEventListener('pointermove',e=>on&&fn('move',...at(e),e));for(const n of['pointerup','pointercancel'])el.addEventListener(n,e=>{if(on){on=false;fn('end',...at(e),e)}})};
addEventListener('pointermove',e=>{const r=$('#phone').getBoundingClientRect();sway.x.to=clamp((e.clientX-r.left-r.width/2)/r.width,-1,1)*.09;sway.y.to=clamp((e.clientY-r.top-r.height/2)/r.height,-1,1)*.02;const b=e.target.closest?.('.lit');if(b){const q=b.getBoundingClientRect();b.style.setProperty('--mx',(e.clientX-q.left)/q.width*100+'%');b.style.setProperty('--my',(e.clientY-q.top)/q.height*100+'%')}});
/* NOCTIS turns under your finger; the lake answers it */
$$('.turn').forEach(el=>{let x0,t0,moved,det,wet,last;drag(el,(w,x,y,e)=>{
  if(w==='start'){const s=cam.k.v;wet=Math.hypot((x-cam.x.v)/(5.4*s),(y-cam.y.v)/(5.6*s))>1;last=0;if(wet){const p=lakeAt(x,y);if(p){drop(p.x,p.z,1);buzz(.45,240,.06)}return}spin.held=true;x0=x;t0=e.timeStamp;moved=0;spin.v=0;det=Math.round(spin.a/.26);return}
  if(wet){if(w==='move'&&e.timeStamp-last>55){last=e.timeStamp;const p=lakeAt(x,y);if(p){drop(p.x,p.z,.45);buzz(.12,300,.03)}}return}
  if(w==='move'){const d=(x-x0)/150,dt=Math.max(e.timeStamp-t0,4)/1000;x0=x;t0=e.timeStamp;spin.a+=d;moved+=Math.abs(d);spin.v=mix(spin.v,d/dt,.35);const n=Math.round(spin.a/.26);if(n!==det){det=n;tick();drop(home.x.v,1,.18)}}
  else{spin.held=false;spin.idle=0;if(e.timeStamp-t0>90)spin.v=0;if(moved<.03&&e.type==='pointerup'){spin.v=0;spin.blink=1;home.flash.s=9;drop(home.x.v,1.5,1.3);hour()}}})});
function canvas(sel,h){const c=$(sel+' canvas'),g=c.getContext('2d');c.width=W*3;c.height=h*3;return paint=>{g.setTransform(3,0,0,3,0,0);g.clearRect(0,0,W,h);paint(g,h)}}

/* ---------- the alarm is the time itself. Pull it, and the sky goes to that morning. ---------- */
let draft=null,gripped=false,wv=0,settle=false,wl=0,homeward=0;
const floor5=v=>Math.round(v/5)*5,LO=TOMORROW+180,HI=TOMORROW+690;
const atTime=()=>draft??alarm+TOMORROW;
function words(){const w=Math.round(gripped||settle?floor5(clock.v):atTime()),s=w-BED-LATENCY;$('#t-cap').textContent=$('#a-cap').textContent=`${span(s)} of sleep`;if(cur==='tonight'){const off=!alarms[0].on&&!gripped&&!settle;$('#t-over').textContent=off?'Alarm is off':'Wake up at';if(off)$('#t-cap').textContent='Drag the time to turn it on';clockO.to=off?.4:1}const p=parts(w);if(halfWord!==p.half&&halfWord!=='hours'){halfWord=p.half;$('#c-half').textContent=p.half}$$('.grab').forEach(g=>g.setAttribute('aria-valuetext',say(w)));EASY.forEach(c=>c.b.classList.toggle('on',c.m===w%1440))}
$$('.grab').forEach(el=>{let y0,t0,moved;drag(el,(w,x,y,e)=>{
  if(w==='start'){gripped=true;settle=false;wv=0;y0=y;t0=e.timeStamp;moved=0;clearTimeout(homeward);clock.jump(clock.v);clock.jump(atTime()+720*Math.round((clock.v-atTime())/720));wl=floor5(clock.v);day.k=90;day.d=19;$('#big').classList.add('held');buzz(.5,500,.03);return}
  if(w==='move'){const d=-(y-y0)*.62,dt=Math.max(e.timeStamp-t0,4)/1000,over=clock.v<LO||clock.v>HI;clock.jump(clock.v+d*(over?.3:1));moved+=Math.abs(y-y0);wv=mix(wv,d/dt,.35);y0=y;t0=e.timeStamp;return}
  gripped=false;$('#big').classList.remove('held');if(e.timeStamp-t0>90)wv=0;if(moved<5&&cur==='tonight'){clock.jump(atTime());openAlarm();return}settle=true});
  el.onwheel=e=>{e.preventDefault();if(!settle)clock.jump(atTime());clearTimeout(homeward);settle=true;day.k=90;day.d=19;wv+=e.deltaY*.9};
  el.onkeydown=e=>{const d={ArrowUp:5,ArrowRight:5,ArrowDown:-5,ArrowLeft:-5}[e.key];if(d){e.preventDefault();choose(clamp(atTime()+d,LO,HI))}else if(e.key==='Enter'&&cur==='tonight')openAlarm()}});
function runGrab(dt){if(!gripped&&!settle)return;if(settle){const inside=clamp(clock.v,LO,HI),goal=floor5(inside);clock.jump(clock.v+wv*dt);wv*=Math.exp(-dt*3.1);if(Math.abs(wv)<26||inside!==clock.v){clock.jump(clock.v+(goal-clock.v)*(1-Math.exp(-dt*13)));wv*=.82}if(Math.abs(clock.v-goal)<.04&&Math.abs(wv)<2){settle=false;choose(goal);return}}
  const n=floor5(clock.v);if(n!==wl){EASY.some(c=>c.m===n%1440)?thud():n%60===0?hour():tick();wl=n;words()}day.to=clock.v}
/** The time is chosen: NOCTIS shows it, the sky stays there a moment, then the night runs back to now. */
function choose(m){m=Math.round(m);showTime(m);day.to=m;if(cur==='alarm'){draft=m;words();return}const same=m-TOMORROW===alarm;alarm=alarms[0].m=m-TOMORROW;const was=alarms[0].on;alarms[0].on=true;words();if(!same||!was)save();homeward=setTimeout(()=>{if(cur==='tonight'){day.k=9;day.d=6;day.to=NOW}},same?500:1900)}
function save(m=alarm){if(alarm===planned)$('#idea').classList.add('gone');listAlarms();thud();confirmOn(m);drop(home.x.v,1.5,1.5)}
function confirmOn(m){const p=parts(m),g=art.getContext('2d');let k=0;const paint=()=>{g.fillStyle='#000';g.fillRect(0,0,512,512);g.fillStyle='#f7f7f5';g.textAlign='center';g.font='300 168px Inter,sans-serif';g.fillText(p.t,256,276);g.strokeStyle='#ffb36b';g.lineWidth=15;g.lineCap=g.lineJoin='round';g.setLineDash([130*k,300]);g.beginPath();g.moveTo(214,364);g.lineTo(244,394);g.lineTo(300,334);g.stroke();artTex.needsUpdate=true};
  clearInterval(confirmOn.i);clearTimeout(confirmOn.t);paint();confirmOn.u=setTimeout(()=>home.art.to=1,200);confirmOn.i=setInterval(()=>{k=Math.min(1,k+.07);paint();if(k===1){clearInterval(confirmOn.i);home.flash.s=9;hour()}},30);confirmOn.t=setTimeout(()=>{home.art.to=0;spin.blink=1},3000)}


const EASY=[4,5,6].map(k=>{const b=document.createElement('button'),m=floor5(BED+LATENCY+k*CYCLE)%1440;b.className='lit';b.innerHTML=`${parts(m).t}<small>${span(m+TOMORROW-BED-LATENCY)}</small>`;b.onclick=()=>{day.k=26;day.d=10;choose(m+TOMORROW)};$('#easy').append(b);return{b,m}});
/* the first thing tomorrow, from your calendar */
const plan=wakeAt({bed:BED,latency:LATENCY,cycle:CYCLE,alarm:TOMORROW+7*60+30,window:75}),planned=floor5(plan.at)%1440;$('#idea small').textContent=`Wake at ${parts(planned).t} for an easier start?`;$('#idea-set').onclick=()=>{$('#idea').classList.add('gone');day.k=26;day.d=10;clearTimeout(homeward);choose(planned+TOMORROW)};
[1,1,1,1,1,0,0].forEach((on,i)=>{const b=document.createElement('button');b.textContent='MTWTFSS'[i];b.className=on?'on':'';b.ariaLabel=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'][i];b.onclick=()=>{form.days[i]=b.classList.toggle('on')?1:0;buzz(.4,700,.02)};$('#days').append(b)});
const segment=(sel,w,fn)=>{const b=$$(sel+' button');const to=i=>{b.forEach((x,j)=>x.classList.toggle('on',i===j));$(sel+' i').style.transform=`translateX(${i*w}px)`};b.forEach((x,i)=>x.onclick=()=>{to(i);buzz(.4,700,.02);fn(i)});return to};
let form={...alarms[0]};const winWords=()=>$('#win-why').textContent=form.win?'If sleeping lightly':'Never early';
const TUNE=[[[880,0],[1175,.16],[1568,.32]],[[2300,0],[2900,.09],[2500,.2],[3100,.29]]],toWin=segment('#window',62,i=>{form.win=[0,15,30][i];winWords()}),toSound=segment('#sound',84,i=>{form.sound=i;for(const[f,t]of TUNE[i])setTimeout(()=>buzz(.5,f,.12),t*1000)});
/** Every alarm: tap one to change it, switch it off without losing it. */
function listAlarms(){const l=$('#alarms');l.replaceChildren(...alarms.map((a,i)=>{const r=document.createElement('div'),b=document.createElement('button'),s=document.createElement('input');r.className='row big';b.innerHTML=`<b>${say(a.m)}</b><small>${daysWord(a.days)}, ${SOUNDS[a.sound]}</small>`;b.ariaLabel=`Change the ${say(a.m)} alarm`;b.onclick=()=>openAlarm(i);s.type='checkbox';s.checked=a.on;s.ariaLabel=`${say(a.m)} alarm`;s.onchange=()=>{a.on=s.checked;buzz(.6,500,.03)};r.append(b,s);return r}))}listAlarms();
function openAlarm(i=0){edit=i;const a=alarms[i]??{m:480,days:[0,0,0,0,0,0,0],win:0,sound:0};form={...a,days:[...a.days]};$$('#days button').forEach((b,j)=>b.classList.toggle('on',!!form.days[j]));toWin([0,15,30].indexOf(form.win));toSound(form.sound);winWords();$('#a-delete').style.display=i&&alarms[i]?'':'none';clearTimeout(homeward);go('alarm')}
$('#add').onclick=()=>openAlarm(alarms.length);$('#a-cancel').onclick=()=>{buzz(.4,500,.03);go(back)};$('#a-save').onclick=()=>{const m=draft-TOMORROW;alarms[edit]={...form,m,on:true};alarm=alarms[0].m;go(back);save(m);words()};$('#a-delete').onclick=()=>{alarms.splice(edit,1);thud();listAlarms();go(back)};

/* ---------- good night: the button becomes the pole star, and the sky turns around it ---------- */
let setAdvice=()=>{};let asleep=0;$('#sleepnow').onclick=()=>{const b=$('#sleepnow'),r=b.getBoundingClientRect(),p=$('#phone').getBoundingClientRect(),s=scale(),x=(r.left-p.left)/s+r.width/s/2,y=(r.top-p.top)/s+r.height/s/2,star=document.createElement('div');thud();star.className='spark';star.style.cssText=`left:${x}px;top:${y}px`;$('#phone').append(star);$('#tonight').classList.add('out');$('#tabs').classList.add('hide');clearTimeout(homeward);
  const a=(w,h,o,g)=>({width:w+'px',height:h+'px',marginLeft:-w/2+'px',marginTop:-h/2+'px',borderRadius:h+'px',transform:`translateY(${o}px)`,boxShadow:`0 0 ${g}px ${g/3}px rgba(225,235,255,.55)`});
  star.animate([{...a(r.width/s,54,0,0),easing:'cubic-bezier(.6,0,.2,1)'},{...a(54,54,0,18),offset:.26,easing:'cubic-bezier(.5,0,.8,.4)'},{...a(9,9,-14,26),offset:.42,easing:'cubic-bezier(.55,0,.1,1)'},{...a(3,3,SHOT.night.pole-y,12),offset:1}],{duration:calm?1:1750,fill:'forwards'}).onfinish=()=>{home.star.jump(0);home.star.to=1;home.star.s=calm?0:14;buzz(.5,1300,.12);star.remove()};
  setTimeout(()=>{home.eye.to=0;home.house.to=0},calm?0:350);for(let i=1;i<8;i++)setTimeout(()=>buzz(.7*.72**i,150+i*12,.08),i*210);setTimeout(()=>go('night'),calm?1:620)};
/* good morning: hold, and pull the whole night across the sky */
let hold=0,held0=0,holdT=0;const up=$('#up');
up.onpointerdown=e=>{up.setPointerCapture(e.pointerId);begin()};const begin=()=>{if(hold)return;held0=day.v;holdT=0;hold=1;$('#up span').textContent='Keep holding'},let_=()=>{if(!hold)return;hold=0;up.style.setProperty('--p',0);$('#up span').textContent='Hold to wake up';if(cur==='night'){day.k=20;day.d=9;day.to=held0;showTime(NOW);home.house.to=0}};up.onpointerup=up.onpointercancel=let_;up.onkeydown=e=>{if((e.key==='Enter'||e.key===' ')&&!e.repeat){e.preventDefault();begin()}};up.onkeyup=let_;
let lastHour=0;function runNight(dt){if(hold){holdT=Math.min(1,holdT+dt/2.1);const q=holdT*holdT*(3-2*holdT),m=mix(held0,TOMORROW+6*60+18,q);day.jump(m);tail.to=held0+(m-held0)*.35;showTime(mix(NOW,TOMORROW+6*60+48,q),true);home.house.to=q*.5;up.style.setProperty('--p',holdT);const n=m/30|0;if(n!==lastHour){lastHour=n;buzz(.12+q*.6,260+q*520,.035)}if(holdT>=1){hold=0;up.style.setProperty('--p',0);$('#up span').textContent='Hold to wake up';thud();go('morning')}}
  else{asleep=Math.min(asleep+dt*8,300);if(Math.abs(day.to-(NOW+asleep))<40)day.to=NOW+asleep;tail.to=NOW-10}}

/* ---------- sleep: a finger along the range moves through the night, and the sky goes with it ---------- */
const INKS=['#f4efe6','#ffb064','#8796c9','#4f6ff5'],ORDER=[DEEP,REM,LIGHT,AWAKE],USUAL=[AWAKE,REM,LIGHT,DEEP].map(s=>mean(NIGHTS,n=>n.minutes[s]));// your own usual
const lanes=canvas('#lanes',98),fx=new Spring(0,1100,62),reveal=new Spring(0,14,8);let at=-1,only=null,lastStage=-1;const DAWN=TOMORROW+6*60+44,nite=()=>NIGHTS[chosen],SHORT=d=>d.toLocaleDateString('en',{weekday:'long'}),LONG=d=>d.toLocaleDateString('en',{weekday:'long',day:'numeric',month:'long'});
const runs=n=>n.runs??=(()=>{const o=[];n.stages.forEach((s,i)=>{const l=o.at(-1);l&&l.s===s?l.b=i+1:o.push({s,a:i,b:i+1})});return o})();
function sleepWords(){const n=nite();if(at<0){$('#s-over').textContent=chosen===27?'Last night':SHORT(n.date);show(Math.round(n.asleep),'hours');$('#s-cap').textContent='of sleep, estimated'}
  else{const s=n.stages[at],sl=n.slots[at],l=loudAt(at/n.stages.length);$('#s-over').textContent=s==null?'No reading':s===AWAKE&&at<n.latency*2?'Falling asleep':[ 'Awake','REM sleep, when you dream most','Light sleep','Deep sleep, when your body recovers'][s];showTime(Math.round(n.bed+at/2));$('#s-cap').textContent=!sl?'NOCTIS missed this part':l>.42?'The room was loud':l>.2?'Some noise':'The room was quiet'}}
function touchAt(i){const n=nite();i=clamp(i,0,n.stages.length-1)|0;if(i===at)return;const v=i/n.stages.length;if((i>>2)!==(at>>2)){const l=loudAt(v);if(n.stages[i]!==lastStage)buzz(.75,260,.05);else buzz(.08+l*.9,[1500,900,1100,2300][n.stages[i]??2]-l*600,.012+l*.03)}lastStage=n.stages[i];at=i;fx.to=24+v*(W-48);day.k=60;day.d=15;day.to=TOMORROW*(n.bed<720?1:0)+n.bed+i/2;sleepWords()}
const letGo=()=>{at=-1;touch.to=0;day.k=14;day.d=7.5;day.to=DAWN;sleepWords();thud()};
for(const el of[$('#hold'),$('#lanes')]){drag(el,(w,x)=>{if(w==='end')return at>=0&&letGo();if(w==='start'){touch.to=1;clock.k=260;clock.d=30;if(at<0){fx.jump(x);mark.jump((x-24)/(W-48)*LENGTH-LENGTH/2)}}touchAt((x-24)/(W-48)*nite().stages.length)});el.addEventListener('lostpointercapture',()=>{clock.k=70;clock.d=15})}
$('#hold').onkeydown=e=>{const d={ArrowUp:6,ArrowRight:6,ArrowDown:-6,ArrowLeft:-6}[e.key];if(d){e.preventDefault();touch.to=1;touchAt(Math.max(at,0)+d)}else if(e.key==='Escape')letGo()};$('#hold').onblur=()=>at>=0&&letGo();
// One band, bed to morning, in the same place as the mountains above it. The part under the finger swells and lights up.
const drawLanes=()=>lanes(g=>{const n=nite(),N=n.stages.length,X=i=>24+i/N*(W-48),lit=clamp(reveal.v,0,1)*N,tv=clamp(touch.v,0,1);
  for(const r of runs(n)){if(r.a>lit)break;const x=X(r.a),w=Math.max(X(Math.min(r.b,lit))-x-1.5,1.5),here=at>=r.a&&at<r.b,c=clamp(fx.v,x,x+w),near=tv*Math.exp(-(((c-fx.v)/30)**2)),h=40+near*14;g.globalAlpha=r.s==null?.12:(only!=null&&only!==r.s?.14:1)*(at>=0&&!here?1-.55*tv:1);if(here&&tv>.02){g.shadowColor=INKS[r.s];g.shadowBlur=60*tv}g.fillStyle=INKS[r.s]??'#fff';g.beginPath();g.roundRect(x,36-h/2,w,h,Math.min(7,w/2));g.fill();g.shadowBlur=0}
  if(tv>.01){g.globalAlpha=tv;g.fillStyle='#fff';g.beginPath();g.roundRect(fx.v-1.5,2,3,68,1.5);g.fill()}
  g.globalAlpha=.6;g.fillStyle='#ebebf5';g.font='500 13px Inter,sans-serif';const end=n.bed+N/2,put=(m,x,al)=>{g.textAlign=al;g.fillText(say(m),x,90)};put(n.bed,24,'left');put(end,W-24,'right');for(let m=Math.ceil((n.bed+80)/120)*120;m<end-80;m+=120)put(m,X((m-n.bed)*2),'center');g.globalAlpha=1});
/** What a night was like, in words anyone would use, always against this person's own usual. */
const wakes=n=>n.stages.length?runs(n).filter(r=>r.s===AWAKE&&r.b-r.a>=2&&r.a>(n.latency??0)*2&&r.b<n.stages.length-2).length:0,loudest=n=>{let w=0,at=0;n.slots.forEach((s,i)=>{if(s&&i>(n.latency??0)*2+20&&i<n.slots.length-20){const v=s.level+s.bursts*3;if(v>w){w=v;at=i}}});return at};
const MY={asleep:mean(NIGHTS,n=>n.asleep),deep:mean(NIGHTS,n=>n.minutes[DEEP]),wakes:mean(NIGHTS,wakes)},TIMES=k=>k===0?'Never':k===1?'Once':k===2?'Twice':`${k} times`;
function read(n){const d=n.asleep-MY.asleep,p=n.minutes[DEEP]-MY.deep,w=wakes(n),l=n.latency==null?null:Math.round(n.latency),far=(v,by)=>v>by?1:v<-by?-1:0,D=far(d,20),P=far(p,12),Q=far(w-MY.wakes,1.2),L=l==null?0:far(l-LATENCY,8);
  const head=D<0?'A short night':Q>0?'A restless night':P>0?'More deep sleep than usual':D>0?'A long night':P<0?'Less deep sleep than usual':'A good, normal night';
  const sum=`You slept ${D?`${span(Math.abs(d))} ${d>0?'longer':'less'} than usual`:'about as long as usual'}, ${w?`woke up ${TIMES(w).toLowerCase()}`:'didn’t wake up'} and got ${P>0?'more deep sleep than you usually do':P<0?'less deep sleep than you usually do':'your usual deep sleep'}.`;
  const say3=(v,up,down)=>v>0?up:v<0?down:['About usual',''];
  return{head,sum,rows:[['Time asleep',span(n.asleep),say3(D,['Longer','good'],['Shorter','low'])],['Time to fall asleep',l==null?'Not clear':span(l),say3(L,['Slower','low'],['Faster','good'])],['Woke up',TIMES(w),say3(Q,['More','low'],['Less','good'])],['Deep sleep',span(n.minutes[DEEP]),say3(P,['More','good'],['Less','low'])]]}}
/** Takes them to a moment of the night and lights it up. */
let moment=0;function showMoment(i){clearTimeout(moment);$('#sleep').scrollTo({top:0,behavior:calm?'auto':'smooth'});setTimeout(()=>{if(cur!=='sleep')return;touch.to=1;fx.jump(24+i/nite().stages.length*(W-48));touchAt(i);thud();moment=setTimeout(()=>{if(cur==='sleep'&&at===i)letGo()},4200)},calm?0:520)}
const ABOUT=['Includes falling asleep. Short wake-ups are normal','When you dream most. Helps memory and mood','The biggest part of every normal night','When your body recovers. Mostly early in the night'];
ORDER.forEach(s=>{const k=document.createElement('span');k.textContent=NAMES[s];k.style.setProperty('--c',INKS[s]);$('#keys').append(k)});
ORDER.forEach(s=>{const b=document.createElement('button');b.style.setProperty('--c',INKS[s]);b.innerHTML=`<span>${NAMES[s]}</span><em></em><small>${ABOUT[s]}</small><small class="mine"></small><i></i>`;b.onclick=()=>{only=only===s?null:s;buzz(.4,700,.02);$('#amounts').classList.toggle('pick',only!=null);$$('#amounts button').forEach((c,i)=>c.classList.toggle('on',ORDER[i]===only))};$('#amounts').append(b)});
$('#sure').onclick=()=>{const b=$('#sure'),o=b.getAttribute('aria-expanded')!=='true';b.setAttribute('aria-expanded',o);buzz(.4,o?700:500,.02)};
function showNight(i){const n=NIGHTS[i],r=read(n);clearTimeout(moment);$('#s-head').textContent=r.head;$('#s-sum').textContent=r.sum;$('#glance').innerHTML=r.rows.map(([a,b,[c,k]])=>`<div class="row"><span>${a}</span><span class="val">${b}<small class="${k}">${c}</small></span></div>`).join('');$('#tips').hidden=i!==27;only=null;at=-1;$('#amounts').classList.remove('pick');reveal.jump(0);reveal.to=1;if(i!==chosen||grew===99&&rise.v<.5)grow(i,false);else grew=99;sleepWords();const total=n.minutes.reduce((a,b)=>a+b);
  $$('#amounts button').forEach((b,j)=>{const s=ORDER[j];b.classList.remove('on');b.children[1].textContent=span(n.minutes[s]);b.style.setProperty('--w',n.minutes[s]/total*100);b.children[3].textContent=`Usually ${span(USUAL[s])}`});
  $('#sure-title').textContent={high:'Very sure',medium:'Fairly sure',low:'Not very sure'}[n.confidence];$('#sure-more').textContent=(n.reason.startsWith('Read from')?'':n.reason+' ')+'NOCTIS estimates your sleep from how quiet and still the room was. It doesn’t measure breathing, and it isn’t a medical device.';$$('#week button').forEach((b,j)=>b.classList.toggle('on',j===i-21))}
NIGHTS.slice(21).forEach((n,i)=>{const b=document.createElement('button');b.ariaLabel=`${SHORT(n.date)}, ${span(n.asleep)} asleep`;b.innerHTML=[AWAKE,REM,LIGHT,DEEP].map(s=>`<i style="background:${INKS[s]}" data-h="${n.minutes[s]/510*142}"></i>`).join('')+`<span>${n.date.toLocaleDateString('en',{weekday:'short'})}</span>`;b.onclick=()=>{buzz(.4,700,.02);showNight(21+i);$('#sleep').scrollTo({top:0,behavior:calm?'auto':'smooth'})};$('#week').append(b)});
const week=()=>{$$('#week i').forEach(i=>i.style.height=0);$$('#week button').forEach((b,i)=>setTimeout(()=>b.querySelectorAll('i').forEach(x=>x.style.height=x.dataset.h+'px'),i*60+150))};
{const w=NIGHTS.slice(21),p=NIGHTS.slice(14,21),d=Math.round(mean(w,n=>n.minutes[DEEP])-mean(p,n=>n.minutes[DEEP])),early=NIGHTS.filter(n=>n.bed<23*60+20),late=NIGHTS.filter(n=>n.bed>=23*60+20),more=Math.round(mean(early,n=>n.asleep)-mean(late,n=>n.asleep));
  $('#s-week').textContent=`You slept ${span(mean(w,n=>n.asleep))} a night on average. Deep sleep was ${Math.abs(d)<4?'about the same as':`${Math.abs(d)} min ${d>0?'more':'less'} a night than`} the week before.`;
  /* suggestions: each one comes from their own nights, says why, and does the work when tapped */
  const five=Math.round((planned+1440-LATENCY-5*CYCLE)/5)*5,loud=loudest(last),level=last.slots[loud],tips=[];let remind=false;
  if(more>10)tips.push({t:`Be in bed by ${say(five)}`,w:`You sleep ${span(more)} longer on nights you do.`,b:()=>remind?`Reminder at ${say(five-30)}`:'Remind me',on:()=>remind,go:()=>remind=!remind});
  tips.push({t:`Wake up at ${say(planned)}`,w:`It’s between two sleep cycles, when getting up is easiest. In bed by ${parts(five).t}, that’s ${span(planned+1440-LATENCY-five)} of sleep.`,b:()=>alarms[0].on&&alarm===planned?'Alarm set':'Set alarm',on:()=>alarms[0].on&&alarm===planned,go:()=>{alarm=alarms[0].m=planned;alarms[0].on=true;$('#idea').classList.add('gone');listAlarms()}});
  if(level&&level.level+level.bursts*3>14)tips.push({t:'Make the room quieter',w:`It was loudest at ${say(last.bed+loud/2)}. If that was a phone or a window, silence it or close it tonight.`,b:()=>'Show me',on:()=>false,go:()=>showMoment(loud)});
  else if(last.latency>LATENCY+8)tips.push({t:'Wind down a little earlier',w:`It took you ${span(last.latency)} to fall asleep, longer than usual. Try putting your phone away sooner.`});
  const paint=tips.map(x=>{const d=document.createElement('div'),b=document.createElement('button'),say2=()=>{if(x.b){b.textContent=x.b();b.classList.toggle('done',x.on())}};d.className='tip';d.innerHTML=`<b>${x.t}</b><p>${x.w}</p>`;if(x.b){b.className='pillbtn';b.onclick=()=>{thud();x.go();say2()};d.append(b)}$('#tiplist').append(d);say2();return say2});setAdvice=()=>paint.forEach(f=>f())}


/* ---------- all your nights: ranges in the haze, one behind the other ---------- */
function nightWords(){const n=NIGHTS[clamp(Math.round(gp),0,27)];$('#n-how').classList.toggle('gone',gl!==27);$('#n-over').textContent=gl===27?'Last night':LONG(n.date);show(Math.round(n.asleep),'hours');$('#n-sum').textContent=`of sleep, ${span(n.minutes[DEEP])} of it deep`}
{let px,py,t1;drag($('#glide'),(w,x,y,e)=>{if(w==='start'){gheld=true;gv=0}else if(w==='move'){const dt=Math.max(e.timeStamp-t1,4)/1000,d=-((y-py)+(x-px))/84;gp+=d*(gp<0||gp>27?.35:1);gv=mix(gv,d/dt,.35)}else{gheld=false;if(e.timeStamp-t1>90)gv=0}px=x;py=y;t1=e.timeStamp})}
$('#glide').onwheel=e=>{e.preventDefault();gv+=(e.deltaY+e.deltaX)*-.02};$('#glide').onkeydown=e=>{const d={ArrowRight:1,ArrowUp:1,ArrowLeft:-1,ArrowDown:-1}[e.key];if(d){e.preventDefault();gv=d*3.1}};
function runShelf(dt){if(!gheld){gp+=gv*dt;gv*=Math.exp(-dt*3.2);const s=clamp(Math.round(gp),0,27);if(Math.abs(gv)<1.6||gp<0||gp>27){gp+=(s-gp)*(1-Math.exp(-dt*10));gv*=.86}}const i=clamp(Math.round(gp),0,27);if(i!==gl){drop(0,shelfZ(Math.max(i,gl))+4,1.2);gl=i;buzz(.55,420,.04);nightWords()}if(Math.abs(cam.z.to-shelfZ(gp))>40)cam.z.to=shelfZ(gp);else if(arrived)cam.z.jump(shelfZ(gp));else{cam.z.to=shelfZ(gp);arrived=Math.abs(cam.z.v-cam.z.to)<.3}
  fillShelf();shelf.children.forEach((m,i)=>{const d=gp-i,up=m.userData.up=Math.min(1,(m.userData.up??0)+dt*1.4),s=m.userData.made?clamp(1+d*1.6,0,1)*up:0;m.visible=s>.01&&d<9;m.scale.y=Math.max(.01,s*s*(3-2*s))})}let arrived=false;
$('#print').onclick=async()=>{const n=NIGHTS[gl],g=await full(gl),a=document.createElement('a');a.href=URL.createObjectURL(new Blob([stl({position:g.attributes.position.array,cols:g.userData.cols,rows:g.userData.rows})],{type:'model/stl'}));a.download=`night-${n.date.getFullYear()}-${n.date.getMonth()+1}-${n.date.getDate()}.stl`;a.click();setTimeout(()=>URL.revokeObjectURL(a.href),4000);thud()};
$('#l-date').textContent=LONG(new Date);$('#l-hours').textContent=`${Math.floor(last.asleep/60)}h ${String(Math.round(last.asleep%60)).padStart(2,'0')}m`;
{const r=read(last);$('#m-head').textContent=r.head+'.';$('#m-line').textContent=r.sum}
$$('.list input').forEach(i=>i.onchange=()=>buzz(.6,500,.03));

/* ---------- places to stand. One camera, one sky, never a cut. ---------- */
const at_=(y,k,hor,pole,dusk,clock,size,seen,o={})=>({x:201,y,k,hor,pole,dusk,clock,size,seen,z:0,big:2.6,away:0,rake:0,...o}),SHOT={
  welcome:at_(392,23,378,150,610,157,1,0),tonight:at_(462,20,440,157,690,157,1,1),alarm:at_(345,13.5,340,157,490,157,1,1),night:at_(640,16,596,236,900,430,.78,.62),
  morning:at_(520,11.2,470,150,625,338,1.22,1,{big:3.3,away:1.5,rake:.5}),lock:at_(560,11.2,512,150,800,178,1.06,1,{big:3.3,away:1.5,rake:.5}),
  sleep:at_(400,24,492,157,560,157,1,1,{z:FAR,big:1,away:-40,rake:1}),nights:at_(500,32,556,157,730,157,1,1,{z:FAR,big:1,away:-40,rake:1}),noctis:at_(326,26,330,150,505,157,1,0)};let cur,back='tonight';
function go(n){if(n===cur)return;const was=cur,s=SHOT[n],page=$('#'+n);if(n==='alarm')back=was==='noctis'?'noctis':'tonight';cur=n;$$('.page').forEach(p=>p.classList.toggle('on',p.id===n));$$('#jump button').forEach(b=>b.classList.toggle('on',b.dataset.n===n));clearTimeout(homeward);let_();gripped=settle=false;draft=null;
  const P=[[cam.x,s.x],[cam.y,s.y],[cam.k,s.k],[cam.hor,s.hor],[cam.poleY,s.pole],[cam.dusk,s.dusk],[cam.z,n==='nights'?shelfZ(was==='sleep'?chosen:27):s.z],[clockY,s.clock],[clockK,s.size],[clockO,s.seen],[home.x,s.away],[home.big,s.big],[home.rake,s.rake]];for(const[q,v]of P)was?q.to=v:q.jump(v);
  page.scrollTop=0;scroll=0;const dark=n==='night';home.house.to=dark?0:1;home.eye.to=dark?0:1;home.look.to=n==='morning'?.5:0;touch.to=0;at=-1;home.star.to=dark?1:0;clock.k=70;clock.d=15;const bars=['tonight','sleep','noctis'].includes(n);$('#tabs').classList.toggle('hide',!bars);$('#status').style.opacity=dark?0:1;$('#status span').textContent=n==='lock'?'':n==='morning'?'6:52':'9:14';
  day.k=11;day.d=6.6;const to={welcome:1139,tonight:NOW,noctis:NOW,night:NOW,morning:DAWN,lock:TOMORROW+385,sleep:DAWN,nights:TOMORROW+382}[n];if(to!=null){if(!was)day.jump(to-(calm?0:40));day.to=to}tail.to=day.to;if(!was)tail.jump(day.v);
  if(n==='tonight'){page.classList.remove('out');showTime(alarm+TOMORROW);words()}if(n==='alarm'){draft=form.m+TOMORROW;day.to=draft;showTime(draft);words()}if(n==='night'){asleep=0;showTime(NOW);$('#n-cap').textContent=alarms[0].on?`Alarm at ${say(alarm)}`:'No alarm set'}if(n==='lock')show(6*60+52,'');
  if(n==='morning'){page.classList.remove('formed');rise.jump(0);grew=99;show(Math.round(last.asleep),'hours');setTimeout(()=>cur==='morning'&&grow(27,true,()=>{page.classList.add('formed');home.look.to=0;spin.blink=1}),calm?0:500)}
  else if(n==='sleep'){week();setAdvice();showNight(was==='nights'?gl:27)}else if(n==='nights'){gp=gl=was==='sleep'?chosen:27;gv=0;arrived=false;nightWords()}else if(chosen!==27||rise.to<.5)grow(27,false);
  shelf.visible=n==='nights';lone.visible=n!=='nights'&&n!=='noctis'||n==='noctis';if(bars)pillX.to=['tonight','sleep','noctis'].indexOf(n)*91.3}
let scroll=0;$$('.page').forEach(p=>{[...p.querySelectorAll('.rise,.late')].forEach((e,i)=>e.style.setProperty('--i',i));p.addEventListener('scroll',()=>{if(p.id===cur)scroll=p.scrollTop})});
$$('[data-go]').forEach(b=>b.onclick=()=>{thud();go(b.dataset.go)});
const pillX=new Spring(0,210,20),pill=$('#tabs i'),names=['tonight','sleep','noctis'];$$('#tabs button').forEach(b=>b.onclick=e=>{if(e.detail===0)go(b.dataset.tab)});
{const left=()=>$('#tabs').offsetLeft;drag($('#tabs'),(w,x)=>{x-=left();const X=clamp(x-49.6,0,182.6),i=clamp(Math.floor((x-4)/91.3),0,2);if(w==='move')pillX.to=X;if(names[i]!==cur){buzz(.45,650,.025);go(names[i])}if(w==='end')pillX.to=i*91.3})}
Object.entries({welcome:'Welcome',tonight:'Tonight',alarm:'Alarm',night:'Asleep',lock:'Lock Screen',morning:'Morning',sleep:'Sleep',nights:'All nights',noctis:'NOCTIS'}).forEach(([n,s])=>{const b=document.createElement('button');b.dataset.n=n;b.textContent=s;b.onclick=()=>n==='alarm'?cur!=='alarm'&&openAlarm():go(n);$('#jump').append(b)});
const fit=()=>{const m=innerWidth<=500&&innerHeight/innerWidth>1.7,s=m?innerWidth/W:Math.min(1,(innerHeight-36)/H,(innerWidth-30)/W);document.body.classList.toggle('full',m);$('#phone').style.transform=`scale(${s})`;$('#phone').style.margin=m?0:`${(H*s-H)/2}px ${(W*s-W)/2}px`};addEventListener('resize',fit);fit();
full(27);const first=location.hash.slice(1);first==='alarm'?openAlarm():go(SHOT[first]?first:'tonight');
let t0=performance.now();function frame(t){const dt=Math.min((t-t0)/1000,.05);t0=t;runGrab(dt);if(cur==='night')runNight(dt);else tail.to=day.to;if(cur==='nights')runShelf(dt);growing();lone.scale.setScalar(home.big.v);alpUp=alpReady?Math.min(1,alpUp+dt*.7):0;alp.visible=alpReady;if(cur==='nights'){alp.scale.set(1.25,1.25*ease(0,1,alpUp),1.25);alp.position.z=cam.z.v-122;farRock.userData.u.uAir.value.set(170,330)}else{const b=home.big.v;alp.scale.set(b,b*ease(0,1,alpUp),b);alp.position.z=FAR+(DEPTH*.5-ALPS.depth*.5+.6)*b;farRock.userData.u.uAir.value.set(182+(b-1)*8,250+(b-1)*46)}const u=rock.userData.u;u.uGrow.value=clamp(rise.v,0,1);u.uHot.value=clamp(hot.v,0,1);u.uMark.value=((fx.v-24)/(W-48)-.5)*LENGTH;for(const q of[u,shelfRock.userData.u,farRock.userData.u]){q.uMist.value=scene.fog.color;q.uDay.value=ease(-9,2,altitude(day.v))}u.uTouch.value=clamp(touch.v,0,1);
  {const o=1-ease(90,330,scroll);$('#stage').style.opacity=$('#sky').style.opacity=o}draw(dt,t/1000,scroll,clockY.v-scroll,Math.min(1,clockO.v*1.7));paintClock(scroll);if(cur==='sleep')drawLanes();const st=clamp(Math.abs(pillX.s)/1400,0,.22);pill.style.transform=`translateX(${pillX.v}px) scale(${1+st},${1-st*.6})`;requestAnimationFrame(frame)}requestAnimationFrame(frame);
