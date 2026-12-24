import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

function read(path) {
  return fs.readFileSync(new URL(path, import.meta.url), 'utf8');
}

function stripTags(html) {
  return html.replace(/<[^>]+>/g, '').replace(/\s+/g, ' ').trim();
}

test('details.html FAQ items match JSON-LD FAQPage structured data verbatim', () => {
  const html = read('./public/details.html');
  const ldMatch = html.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/);
  assert.ok(ldMatch, 'Expected JSON-LD block in public/details.html');
  const graph = JSON.parse(ldMatch[1])['@graph'];
  const faqNode = graph.find(item => item['@type'] === 'FAQPage');
  assert.ok(faqNode && Array.isArray(faqNode.mainEntity), 'Expected FAQPage schema');

  const pairs = [...html.matchAll(/<details><summary>(.*?)<\/summary><p>([\s\S]*?)<\/p><\/details>/g)]
    .map(([, q, a]) => ({ q: stripTags(q), a: stripTags(a) }));
  assert.equal(pairs.length, faqNode.mainEntity.length, 'Visible FAQ count must match JSON-LD FAQPage');

  for (let i = 0; i < pairs.length; i++) {
    assert.equal(pairs[i].q, faqNode.mainEntity[i].name);
    assert.equal(pairs[i].a, faqNode.mainEntity[i].acceptedAnswer.text);
  }
});

test('website sleep copy avoids stage/snore-measurement claims and states missing-sample honesty', () => {
  const details = read('./public/details.html');
  const privacy = read('./public/privacy.html');
  const about = read('./public/about.html');

  for (const [name, content] of [['details.html', details], ['privacy.html', privacy], ['about.html', about]]) {
    assert.equal(/snoring figures|sleep time and snoring|snore clip/i.test(content), false, `${name} must not claim snoring tracking/clips`);
  }

  assert.match(details, /observed quiet time/i);
  assert.match(details, /missing (readings|intervals) never (raise|count|counted as) quiet/i);
  assert.match(details, /does not measure sleep stages/i);

  const lowerPrivacy = privacy.toLowerCase();
  for (const needle of ['noctis app', 'apple calendar', 'delete your account', 'google']) {
    assert.ok(lowerPrivacy.includes(needle), `privacy.html missing store_check needle: ${needle}`);
  }
});

test('the buying path describes sound first, quiet time and optional connected services', () => {
  for (const page of ['index', 'details', 'preorder']) {
    const html = read('./public/' + page + '.html');
    const copy = stripTags(html);
    assert.doesNotMatch(html, /vibration(?: first|, then soft sound| and soft sound first)|you slept about|how you slept|your (?:calendar and )?inbox,|new email from|before orders open/i, page);
    assert.match(copy, /vibration.{0,60}30 seconds/i, page);
    assert.match(copy, /quiet time/i, page);
    assert.match(copy, /online (?:voice )?service/i, page);
    assert.match(copy, /[€]80/);
    assert.match(copy, /[€]100/);
    assert.match(copy, /approval|approve/i, page);
  }
  const home = read('./public/index.html');
  for (const sound of ['Chimes', 'First Light']) assert.ok(home.includes(sound), 'Clock sound missing: ' + sound);
  // The clock's Birds, Rain and Waves still play music tracks, not nature recordings (noctis_board.cc, hal_wake_sound).
  for (const page of ['index', 'details', 'preorder', 'setup']) {
    assert.doesNotMatch(stripTags(read('./public/' + page + '.html')), /\b(?:Birds|Waves)\b/, page + ' promises a sound the clock does not have yet');
  }
  assert.match(home, /not a recording of the clock/i);
  const privacy = stripTags(read('./public/privacy.html'));
  assert.match(privacy, /does not read your inbox/i);
  assert.match(privacy, /does not record or send audio for sleep tracking/i);
});

test('personal details forms have an email fallback and stay hidden until JS is ready', () => {
  for (const path of ['preorder', 'join']) {
    const page = read('./public/' + path + '.html');
    assert.match(page, /<form [^>]*hidden method="post"/);
    assert.match(page, /id="(?:po|join)Fallback".*mailto:hello@offhours\.tech/);
  }
  const preorder = read('./public/preorder.html');
  assert.match(preorder, /Due today<\/span><span>€0/);
  assert.match(preorder, /id="submitBtn"[^>]*><span>[^<]*€0 today/);
  assert.doesNotMatch(preorder, /name="(?:card|payment)/);
});

test('microphone claims stay within what has been checked on the clock', () => {
  for (const page of ['index', 'details', 'preorder', 'setup', 'about', 'privacy', 'join']) {
    const copy = stripTags(read('./public/' + page + '.html'));
    assert.doesNotMatch(copy, /never listen|not listening|only (?:listens|while you (?:ask|hold))|microphone is off|while you hold the face/i, page);
  }
});

test('every page shows a way to reach us as a readable address', () => {
  for (const page of ['index', 'details', 'preorder', 'setup', 'about', 'privacy', 'join', '404']) {
    assert.match(read('./public/' + page + '.html'), /class="foot-help">[^<]*<a href="mailto:hello@offhours\.tech">hello@offhours\.tech<\/a>/, page);
  }
});

test('the screen, "nothing to unlock" and what to ask are explained where buyers look', () => {
  const details = stripTags(read('./public/details.html')), home = stripTags(read('./public/index.html'));
  for (const copy of [details, home]) { assert.match(copy, /What does the screen show\?/); assert.match(copy, /What can I ask it\?/); assert.match(copy, /no passcode/i); }
});
