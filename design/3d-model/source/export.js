const {chromium}=require('playwright');const fs=require('fs');
(async()=>{const b=await chromium.launch({args:['--use-gl=swiftshader','--enable-unsafe-swiftshader']});const pg=await b.newPage({viewport:{width:600,height:600}});
pg.on('pageerror',e=>console.log('ERR',e.message));pg.on('console',m=>console.log('LOG',m.text()));
for(const [eyes,name] of [['open','NOCTIS'],['happy','NOCTIS-happy'],['closed','NOCTIS-asleep']]){
await pg.goto('http://localhost:8765/export.html?export=1&a=0&p=0&eyes='+eyes);await pg.waitForFunction('window.exported||window.expErr',null,{timeout:120000});
const r=await pg.evaluate(()=>({glb:window.glb,usdz:window.usdz,e:window.expErr,ue:window.usdzErr}));
if(r.e||r.ue)console.log(name,r.e,r.ue);
fs.writeFileSync('./'+name+'.glb',Buffer.from(r.glb,'base64'));if(r.usdz)fs.writeFileSync('./'+name+'.usdz',Buffer.from(r.usdz,'base64'));}
await b.close()})();
