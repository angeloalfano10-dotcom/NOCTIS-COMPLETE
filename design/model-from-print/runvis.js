const {chromium}=require('playwright');
(async()=>{const b=await chromium.launch({args:['--use-gl=swiftshader','--enable-unsafe-swiftshader','--ignore-gpu-blocklist']});
const p=await b.newPage(); p.on('console',m=>console.log(m.text())); p.on('pageerror',e=>console.log('ERR',e.message));
await p.goto('http://localhost:8790/vis.html?r=2048#'+(process.argv[2]||192)); await p.waitForFunction(()=>document.title==='done',null,{timeout:900000});
const r=await p.evaluate(()=>({c:window.RESULT,N:window.N})); require('fs').writeFileSync('vis_counts.json',JSON.stringify(r)); await b.close(); console.log('ok',r.c.length);})();
