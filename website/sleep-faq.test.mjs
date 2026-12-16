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
