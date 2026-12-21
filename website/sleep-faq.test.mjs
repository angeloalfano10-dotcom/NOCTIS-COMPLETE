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
  const index = read('./public/index.html');
  const preorder = read('./public/preorder.html');
  const setup = read('./public/setup.html');

  for (const [name, content] of [
    ['details.html', details],
    ['privacy.html', privacy],
    ['about.html', about],
    ['index.html', index],
    ['preorder.html', preorder],
    ['setup.html', setup],
  ]) {
    assert.equal(/snoring figures|sleep time and snoring|snore clip/i.test(content), false, `${name} must not claim snoring tracking/clips`);
    assert.equal(/hey noctis/i.test(content), false, `${name} must not mention banned wake word`);
    assert.equal(/before orders open/i.test(content), false, `${name} must not carry stale "before orders open" copy`);
    assert.equal(/class="sunrise"|sun-disc|sun-haze/.test(content), false, `${name} must not contain legacy sunrise CSS classes`);
  }

  assert.match(details, /observed quiet time/i);
  assert.match(details, /missing (readings|intervals) never (raise|count|counted as) quiet/i);
  assert.match(details, /does not measure sleep stages/i);

  const lowerPrivacy = privacy.toLowerCase();
  for (const needle of ['noctis app', 'apple calendar', 'delete your account', 'google', 'finish', 'interests', 'vercel', 'upstash', 'resend', 'cloudflare', 'xiaozhi']) {
    assert.ok(lowerPrivacy.includes(needle), `privacy.html missing required needle: ${needle}`);
  }
});

test('preorder and join pages expose expected DOM contract', () => {
  const preorder = read('./public/preorder.html');
  for (const id of ['poForm', 'fQty', 'fStickers', 'fCable', 'fName', 'fEmail', 'fSource', 'fCo', 'submitBtn', 'done', 'poCount', 'sheet']) {
    assert.ok(preorder.includes(`id="${id}"`), `preorder.html missing #${id}`);
  }
  assert.match(preorder, /Q1 2027/);
  assert.equal(/no app to open/i.test(preorder), false, 'preorder.html must not contradict companion app requirement');

  const join = read('./public/join.html');
  for (const id of ['form', 'formHead', 'fName', 'fEmail', 'fCo', 'submitBtn', 'done', 'msgline', 'sheet']) {
    assert.ok(join.includes(`id="${id}"`), `join.html missing #${id}`);
  }
});

test('setup.html exists with Batch 1 quick-start guide and sitemap entry', () => {
  const setup = read('./public/setup.html');
  for (const id of ['step-1', 'step-2', 'step-3', 'step-4', 'step-5', 'sheet']) {
    assert.ok(setup.includes(`id="${id}"`), `setup.html missing #${id}`);
  }
  assert.match(setup, /USB-C/i);
  assert.match(setup, /6-digit/i);
  assert.match(setup, /no wake word/i);
  assert.match(setup, /no sunrise light/i);
  assert.equal(/\/terms|CE\/RED|RoHS|WEEE|GDPR Art/i.test(setup), false, 'setup.html must not contain forbidden compliance legalese');

  const sitemap = read('./public/sitemap.xml');
  assert.match(sitemap, /https:\/\/www\.offhours\.tech\/setup/);
});
