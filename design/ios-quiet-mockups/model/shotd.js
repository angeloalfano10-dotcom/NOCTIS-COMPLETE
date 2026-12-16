const {chromium}=require('playwright');
(async()=>{const b=await chromium.launch({args:['--use-gl=swiftshader','--enable-unsafe-swiftshader']});const pg=await b.newPage({viewport:{width:1200,height:1200}});
pg.on('pageerror',e=>console.log('ERR',e.message));
for(const [q,n] of JSON.parse(process.argv[2])){await pg.goto('http://localhost:8765/d.html?'+q);await pg.waitForFunction('window.done',null,{timeout:60000});await pg.locator('canvas').screenshot({path:`/tmp/mock/${n}.png`,omitBackground:true});}
await b.close()})();
