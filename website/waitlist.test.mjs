import test from 'node:test';
import assert from 'node:assert/strict';
import handler, {allowRequest, createWaitlistHandler, welcomeEmail} from './api/waitlist.js';

function response(){return {statusCode:200,headers:{},setHeader(k,v){this.headers[k]=v;},status(n){this.statusCode=n;return this;},json(value){this.body=value;return this;},send(value){this.body=value;return this;},end(){return this;}};}
function deliveryStorage(execute) {
  const delivery = new Map();
  return async command => {
    const [op, key, value, ...options] = command;
    if (!String(key).startsWith('waitlist:welcome:')) return execute(command);
    if (op === 'SET') {
      if (options.includes('NX') && delivery.has(key)) return null;
      delivery.set(key, value); return 'OK';
    }
    if (op === 'GET') return delivery.get(key) ?? null;
    if (op === 'DEL') return delivery.delete(key) ? 1 : 0;
    throw new Error('Unexpected delivery command');
  };
}
function memoryWaitlist(initial = []) {
  const rows = new Map(initial.map(entry => [entry.email, JSON.stringify(entry)]));
  return { rows, execute: deliveryStorage(async ([op, key, email, value]) => {
    if (op === 'HSETNX') { if (rows.has(email)) return 0; rows.set(email, value); return 1; }
    if (op === 'HGET') return rows.get(email) ?? null;
    if (op === 'HSET') { rows.set(email, value); return 0; }
    throw new Error('Unexpected waitlist command');
  }) };
}

test('an older signup receives its missing confirmation once and keeps its original place', async () => {
  const original = {email:'older@example.com', finish:'moss', name:'Original', at:'2026-10-01T08:00:00.000Z'};
  const storage = memoryWaitlist([original]); let sent = 0;
  const handler = createWaitlistHandler({execute:storage.execute, welcome:async entry => {sent++; assert.equal(entry.finish, 'moss'); return true;}});
  const first = response(); await handler({method:'POST', body:{email:original.email}, query:{}}, first);
  assert.deepEqual(first.body, {ok:true, already:true, confirmation:'sent'});
  const again = response(); await handler({method:'POST', body:{email:original.email}, query:{}}, again);
  assert.equal(again.body.confirmation, 'already_sent'); assert.equal(sent, 1);
  assert.deepEqual(JSON.parse(storage.rows.get(original.email)), original);
});

test('a failed email can be retried without discarding the saved signup', async () => {
  const storage = memoryWaitlist(); let attempts = 0;
  const handler = createWaitlistHandler({execute:storage.execute, welcome:async () => {if (++attempts === 1) throw new Error('Temporary email failure'); return true;}});
  const log = console.error; console.error = () => {};
  try {
    const first = response(); await handler({method:'POST', body:{email:'retry@example.com'}, query:{}}, first);
    assert.deepEqual(first.body, {ok:true, already:false, confirmation:'failed'});
    const retry = response(); await handler({method:'POST', body:{email:'retry@example.com'}, query:{}}, retry);
    assert.deepEqual(retry.body, {ok:true, already:true, confirmation:'sent'});
    assert.equal(storage.rows.size, 1); assert.equal(attempts, 2);
  } finally {console.error = log;}
});

test('concurrent submissions send only one confirmation', async () => {
  const storage = memoryWaitlist(); let release, started, sent = 0;
  const sending = new Promise(resolve => {started = resolve;});
  const gate = new Promise(resolve => {release = resolve;});
  const handler = createWaitlistHandler({execute:storage.execute, welcome:async () => {sent++; started(); await gate; return true;}});
  const first = response(); const inFlight = handler({method:'POST', body:{email:'parallel@example.com'}, query:{}}, first);
  await sending;
  const second = response(); await handler({method:'POST', body:{email:'parallel@example.com'}, query:{}}, second);
  assert.equal(second.body.confirmation, 'pending'); release(); await inFlight;
  assert.equal(first.body.confirmation, 'sent'); assert.equal(sent, 1);
  const third = response(); await handler({method:'POST', body:{email:'parallel@example.com'}, query:{}}, third);
  assert.equal(third.body.confirmation, 'already_sent'); assert.equal(sent, 1);
});

test('missing email configuration does not mark a signup as emailed', async () => {
  const storage = memoryWaitlist(); let enabled = false;
  const handler = createWaitlistHandler({execute:storage.execute, welcome:async () => enabled});
  const first = response(); await handler({method:'POST', body:{email:'configured@example.com'}, query:{}}, first);
  assert.equal(first.body.confirmation, 'unavailable'); enabled = true;
  const retry = response(); await handler({method:'POST', body:{email:'configured@example.com'}, query:{}}, retry);
  assert.equal(retry.body.confirmation, 'sent');
});

test('repeat signups send another confirmation after the cooldown', async () => {
  const storage = memoryWaitlist(); let time = 100000, sent = 0; const ids = [];
  const handler = createWaitlistHandler({execute:storage.execute, now:() => time, welcome:async (_, id) => {sent++; ids.push(id); return true;}});
  const submit = async () => {const res = response(); await handler({method:'POST', body:{email:'repeat@example.com'}, query:{}}, res); return res.body;};
  assert.equal((await submit()).confirmation, 'sent');
  time += 15000;
  const cooldown = await submit(); assert.equal(cooldown.confirmation, 'already_sent'); assert.equal(cooldown.retryAfter, 45);
  assert.equal(sent, 1); time += 46000;
  assert.equal((await submit()).confirmation, 'sent'); assert.equal(sent, 2);
  assert.notEqual(ids[0], ids[1]); assert.equal(storage.rows.size, 1);
});

test('failed attempts keep their idempotency identifier and colour on retry', async () => {
  const storage = memoryWaitlist(); const attempts = [];
  const handler = createWaitlistHandler({execute:storage.execute, welcome:async (entry, id) => {attempts.push({finish:entry.finish,id}); if(attempts.length === 1)throw new Error('Unknown send outcome');return true;}});
  const log = console.error; console.error = () => {};
  try {
    const first = response(); await handler({method:'POST', body:{email:'uncertain@example.com',finish:'moss'}, query:{}}, first);
    assert.equal(first.body.confirmation, 'failed');
    const retry = response(); await handler({method:'POST', body:{email:'uncertain@example.com',finish:'clay'}, query:{}}, retry);
    assert.equal(retry.body.confirmation, 'sent'); assert.deepEqual(attempts[0], attempts[1]);
  } finally {console.error = log;}
});

test('previous permanent sent markers do not block another confirmation forever', async () => {
  const storage = memoryWaitlist(); const hash = (await import('node:crypto')).createHash('sha256').update('legacy@example.com').digest('hex');
  await storage.execute(['SET',`waitlist:welcome:${hash}`,'sent']); let sent = 0;
  const handler = createWaitlistHandler({execute:storage.execute,welcome:async()=>{sent++;return true;}});
  const res = response(); await handler({method:'POST',body:{email:'legacy@example.com'},query:{}},res);
  assert.equal(res.body.confirmation,'sent'); assert.equal(sent,1);
});
async function call(body,execute=async()=>1,method='POST',welcome=async()=>false){const res=response();await createWaitlistHandler({execute:deliveryStorage(execute),adminKey:()=>undefined,welcome})({method,body,query:{}},res);return res;}
test('a valid signup is acknowledged only after storage confirms',async()=>{let command;const res=await call({email:' Person@Example.com ',name:' Person '},async c=>{command=c;return 1;});assert.deepEqual(res.body,{ok:true,already:false,confirmation:'unavailable'});assert.equal(command[0],'HSETNX');assert.equal(command[2],'person@example.com');assert.equal(JSON.parse(command[3]).finish,'undecided');assert.equal(res.headers['Cache-Control'],'no-store');});
test('duplicate email preserves its original entry',async()=>{const res=await call({email:'person@example.com'},async()=>0);assert.deepEqual(res.body,{ok:true,already:true,confirmation:'unavailable'});});
test('a returning email updates its name and colour but keeps the original entry',async()=>{const stored={name:'Old',email:'person@example.com',finish:'sand',interests:['Design'],at:'2026-10-01T10:00:00.000Z'};const commands=[];const res=await call({email:'Person@example.com',name:' New ',finish:'clay'},async c=>{commands.push(c);if(c[0]==='HSETNX')return 0;if(c[0]==='HGET')return JSON.stringify(stored);return 0;});assert.deepEqual(res.body,{ok:true,already:true,confirmation:'unavailable'});const write=commands.find(c=>c[0]==='HSET');assert.equal(write[2],'person@example.com');assert.deepEqual(JSON.parse(write[3]),{...stored,name:'New',finish:'clay'});});
test('a returning email with no new details writes nothing',async()=>{const commands=[];const res=await call({email:'person@example.com',name:'  ',finish:'undecided'},async c=>{commands.push(c[0]);return 0;});assert.deepEqual(res.body,{ok:true,already:true,confirmation:'unavailable'});assert.deepEqual(commands,['HSETNX','HGET']);});
test('a returning email never overwrites an unreadable stored row',async()=>{const commands=[];const res=await call({email:'person@example.com',finish:'moss'},async c=>{commands.push(c[0]);return c[0]==='HGET'?'not json':0;});assert.deepEqual(res.body,{ok:true,already:true,confirmation:'unavailable'});assert.deepEqual(commands,['HSETNX','HGET']);});
test('failed storage produces a retryable error',async()=>{const res=await call({email:'person@example.com'},async()=>{throw Error('unavailable');});assert.equal(res.statusCode,503);assert.equal(res.body.ok,undefined);});
test('unexpected storage result cannot be mistaken for success',async()=>{for(const value of [null,undefined,'OK',{error:'ERR'},2]){const res=await call({email:'person@example.com'},async()=>value);assert.equal(res.statusCode,503);}});
test('invalid body and email never reach storage',async()=>{for(const value of [undefined,null,[],12,'{bad}',{email:'bad'},{email:3},{email:'x'.repeat(250)+'@example.com'}]){let called=false;const res=await call(value,async()=>{called=true;return 1;});assert.equal(res.statusCode,400);assert.equal(called,false);}});
test('a filled hidden field is refused, never reported as saved',async()=>{for(const field of ['hp_check','company']){const res=await call({email:'bot@example.com',[field]:'x'},async()=>{throw Error('should not run');});assert.equal(res.statusCode,400);assert.deepEqual(res.body,{error:'spam'});}});
test('oversized JSON is rejected',async()=>{const res=await call(JSON.stringify({email:'x@example.com',name:'x'.repeat(9000)}));assert.equal(res.statusCode,413);});
test('unsupported methods and unauthenticated exports are blocked',async()=>{assert.equal((await call({},undefined,'PUT')).statusCode,405);assert.equal((await call({},undefined,'GET')).statusCode,404);});
test('legacy preferences are kept compatible',async()=>{let stored;await call({email:'x@example.com',finish:'clay',interests:['Design','Design',42]},async c=>{stored=JSON.parse(c[3]);return 1;});assert.equal(stored.finish,'clay');assert.deepEqual(stored.interests,['Design']);});
test('Redis HTTP 200 error body cannot acknowledge a signup',async()=>{const original=globalThis.fetch;const url=process.env.KV_REST_API_URL,token=process.env.KV_REST_API_TOKEN;process.env.KV_REST_API_URL='https://example.invalid';process.env.KV_REST_API_TOKEN='test-token';globalThis.fetch=async()=>({ok:true,json:async()=>({error:'ERR'})});try{const res=response();await handler({method:'POST',body:{email:'test@example.com'}},res);assert.equal(res.statusCode,503);}finally{globalThis.fetch=original;if(url===undefined)delete process.env.KV_REST_API_URL;else process.env.KV_REST_API_URL=url;if(token===undefined)delete process.env.KV_REST_API_TOKEN;else process.env.KV_REST_API_TOKEN=token;}});
test('admin CSV escapes formula cells and legacy records',async()=>{const res=response();await createWaitlistHandler({adminKey:()=> 'test-only',execute:async()=>['a',JSON.stringify({email:'x@example.com',name:'=1+1',at:'2026-10-03'}),'b','broken-json']})({method:'GET',query:{key:'test-only',format:'csv'}},res);assert.equal(res.statusCode,200);assert.match(res.body,/"'=1\+1"/);});
test('a new signup is sent one welcome email, after it is saved',async()=>{const order=[];const res=await call({email:'New@Example.com',finish:'moss',name:'Sam'},async()=>{order.push('saved');return 1;},'POST',async entry=>{order.push('email');assert.equal(entry.email,'new@example.com');assert.equal(entry.finish,'moss');return true;});assert.deepEqual(res.body,{ok:true,already:false,confirmation:'sent'});assert.deepEqual(order,['saved','email']);});
test('a bot, invalid input and a failed save are never emailed',async()=>{let sent=0;const welcome=async()=>{sent++;return true;};await call({email:'bot@example.com',company:'bot'},async()=>1,'POST',welcome);await call({email:'person@example.com'},async()=>{throw Error('down');},'POST',welcome);await call({email:'bad'},async()=>1,'POST',welcome);assert.equal(sent,0);});
test('a failed welcome email does not fail the signup',async()=>{const error=console.error;console.error=()=>{};try{const res=await call({email:'person@example.com'},async()=>1,'POST',async()=>{throw Error('email service down');});assert.equal(res.statusCode,200);assert.deepEqual(res.body,{ok:true,already:false,confirmation:'failed'});}finally{console.error=error;}});
test('the welcome email carries the colour and nothing else the visitor typed',async()=>{const mail=welcomeEmail({email:'person@example.com',name:'<b>Buy now</b> http://spam.example',finish:'clay',interests:['spam']});assert.match(mail.subject,/NOCTIS waitlist/);assert.match(mail.text,/colour you picked: Clay/);assert.match(mail.html,/Clay/);for(const body of [mail.text,mail.html]){assert.doesNotMatch(body,/spam/i);assert.doesNotMatch(body,/Buy now/);}assert.doesNotMatch(welcomeEmail({email:'x@example.com',finish:'undecided'}).text,/colour you picked/);});
test('without a key the welcome email is skipped and nothing is fetched',async()=>{const original=globalThis.fetch;const key=process.env.RESEND_API_KEY;delete process.env.RESEND_API_KEY;let fetched=0;globalThis.fetch=async()=>{fetched++;return {ok:true,json:async()=>({})};};try{const res=response();await createWaitlistHandler({execute:deliveryStorage(async()=>1),adminKey:()=>undefined})({method:'POST',body:{email:'person@example.com'},query:{}},res);assert.deepEqual(res.body,{ok:true,already:false,confirmation:'unavailable'});assert.equal(fetched,0);}finally{globalThis.fetch=original;if(key!==undefined)process.env.RESEND_API_KEY=key;}});
test('with a key the welcome email is posted to the email service',async()=>{const original=globalThis.fetch;const key=process.env.RESEND_API_KEY,from=process.env.WAITLIST_FROM;process.env.RESEND_API_KEY='test-key';process.env.WAITLIST_FROM='NOCTIS <hello@example.com>';let request;globalThis.fetch=async(url,init)=>{request={url,init};return {ok:true,json:async()=>({id:'1'})};};try{const res=response();await createWaitlistHandler({execute:deliveryStorage(async()=>1),adminKey:()=>undefined})({method:'POST',body:{email:'Person@Example.com',finish:'sand'},query:{}},res);assert.deepEqual(res.body,{ok:true,already:false,confirmation:'sent'});assert.equal(request.url,'https://api.resend.com/emails');assert.equal(request.init.headers.Authorization,'Bearer test-key');const sent=JSON.parse(request.init.body);assert.equal(sent.from,'NOCTIS <hello@example.com>');assert.deepEqual(sent.to,['person@example.com']);assert.match(sent.text,/Sand/);}finally{globalThis.fetch=original;for(const [k,v] of [['RESEND_API_KEY',key],['WAITLIST_FROM',from]]){if(v===undefined)delete process.env[k];else process.env[k]=v;}}});

test('the limit per internet address stops floods, and a broken counter never blocks a signup', async () => {
  const counts = new Map();
  const execute = async ([op, key]) => {
    if (op === 'SET') { if (!counts.has(key)) counts.set(key, 0); return 'OK'; }
    if (op === 'INCR') { counts.set(key, (counts.get(key) || 0) + 1); return counts.get(key); }
    throw new Error('unexpected ' + op);
  };
  const from = ip => ({ headers: { 'x-forwarded-for': ip } });
  for (let i = 0; i < 40; i++) assert.equal(await allowRequest(execute, 't', from('1.2.3.4')), true);
  assert.equal(await allowRequest(execute, 't', from('1.2.3.4')), false);
  assert.equal(await allowRequest(execute, 't', from('5.6.7.8')), true);
  assert.ok(![...counts.keys()].some(k => k.includes('1.2.3.4')), 'the address must not be stored readable');
  const log = console.error; console.error = () => {};
  try { assert.equal(await allowRequest(async () => { throw new Error('down'); }, 't', from('1.2.3.4')), true); } finally { console.error = log; }
});

test('a body that cannot be parsed is a bad request, not a crash', async () => {
  const handler = createWaitlistHandler({execute:async () => {throw new Error('Unexpected storage');}});
  const res = response();
  await handler({method:'POST', get body() {throw new Error('Invalid JSON');}, query:{}}, res);
  assert.equal(res.statusCode, 400); assert.deepEqual(res.body, {error:'body'});
});
