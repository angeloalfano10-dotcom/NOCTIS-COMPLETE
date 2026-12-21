// The launch path and the open jobs, checked against the NOCTIS-COMPLETE repo on 21 Dec 2026.
// upgrade() runs once per saved data file, so anything the team deletes later stays deleted.
import { EVERYONE, groupOf } from '../public/js/people.js';

const MILESTONES = {
  base: [
    ['company', 'Student company offhours started', 'Mikey', true],
    ['shares', '€620 raised by selling shares', 'Avner', true],
    ['parts5', 'Parts bought for the first 5 units', 'Maximilian', true],
    ['proto', 'Working prototype that talks and wakes you', 'Nicholas', true],
    ['site', 'offhours.tech live with a waitlist', 'Angelo', true],
    ['video', 'Launch video made', 'Angelo', true],
    ['testflight', 'iPhone app on TestFlight', 'Angelo', true],
    ['ota', 'Device can be updated over Wi-Fi', 'Angelo', true],
  ],
  preorder: [
    ['open', 'Preorders open on offhours.tech', 'Niv'],
    ['email1', 'Send the "preorders are open" email to the waitlist', 'Karam'],
    ['videos', 'First 5 short videos posted', 'Ben'],
    ['first', 'First preorder received', 'Niv'],
    ['half', '5 of 10 units reserved', 'Maximilian'],
    ['all', 'All 10 units reserved', 'Maximilian'],
  ],
  build: [
    ['parts10', 'Parts ordered for units 6 to 10', 'Maximilian'],
    ['cases', '10 cases printed', 'Nicholas'],
    ['assembled', '10 units assembled', 'Nicholas'],
    ['tested', '10 units pass the full test', 'Nicholas'],
    ['boxed', '10 units boxed and numbered 01 to 10', 'Karam'],
  ],
  launch: [
    ['fair', 'Trade fair stand with a live 60-second demo', 'Mikey'],
    ['pay', 'Every buyer has paid', 'Avner'],
    ['deliver1', 'First unit delivered', 'Niv'],
    ['deliver10', 'All 10 units delivered', 'Maximilian'],
  ],
  first: [
    ['checkin', 'Ask every buyer how it is going after 5 days', 'Niv'],
    ['reviews', 'Collect 5 honest reviews or customer videos', 'Ben'],
    ['fix', 'Send a Wi-Fi update that fixes what buyers report', 'Angelo'],
    ['month', 'All units still working after 30 days', 'Nicholas'],
  ],
  batch2: [
    ['price', 'Change the price to €100 everywhere', 'Karam'],
    ['money', 'Batch 1 money counted and Batch 2 parts paid', 'Avner'],
    ['cloud', 'Cloud ready for more devices', 'Angelo'],
    ['ship', '11 more units built and sold', 'Maximilian'],
  ],
  grow: [
    ['colours', 'More colours offered', 'Nicholas'],
    ['app', 'Phone app available in the app stores', 'Angelo'],
    ['batch3', 'Batch 3: 18 units', 'Maximilian'],
    ['total', '39 units sold in total', 'Ben'],
  ],
  beyond: [
    ['report', 'Final JA report and numbers handed in', 'Avner'],
    ['continue', 'Decide whether offhours continues and who stays', 'Mikey'],
    ['other', 'Look at selling in other countries', 'Ben'],
  ],
};

// [id, who, urgent, title, more info]
const JOBS = [
  ['p-ci', 'Angelo', true, 'Fix the 3 failing checks on GitHub', 'Checks, Android and NoctisCore failed on the last push (1d811f1). The offline tests pass on a Windows PC, so look at the GitHub logs.'],
  ['p-flash', 'Nicholas', true, 'Put the newest software on the device and test it', 'Today\'s fixes are not tested on real hardware yet. Check: alarm with Wi-Fi off, clock change, and an update that rolls back.'],
  ['p-preorder', 'Niv', true, 'Send one test preorder and check that it arrives', 'Open offhours.tech/preorder, use your own email, then confirm it was saved and the email came.'],
  ['p-price', 'Avner', true, 'Agree the real price and cost per unit', 'The company report says it will sell for €120 and costs €78.96. The website and plans say €80 then €100, with €52 cost.'],
  ['p-parts', 'Maximilian', true, 'Order parts for units 6 to 10', 'Only parts for 5 units are bought. Batch 1 is 10 units.'],
  ['p-receipt', 'Karam', false, 'Agree the receipt wording with our JA advisor', 'No VAT is charged. Ask how the receipt should say that.'],
  ['p-repo', 'Angelo', false, 'Decide if the GitHub code should be private', 'NOCTIS-COMPLETE is public right now, so anyone can read it, including business files.'],
  ['p-hqcode', 'Angelo', false, 'Put the new HQ code on GitHub', 'GitHub still has the old HQ. Publishing from it would replace this one.'],
  ['p-prs', 'Angelo', false, 'Check the 2 open iPhone fixes on GitHub', 'Pull requests 9 (alarm editing) and 10 (alarm access after re-pairing).'],
  ['p-keys', 'Angelo', false, 'Add the missing secret keys to the cloud and GitHub', 'See "Remaining manual actions" in DAILY_LOG_2026-12-21.md. Never paste keys into this HQ.'],
  ['p-android', 'Angelo', false, 'Add the Google sign-in file to the Android app', 'apps/android/app/google-services.json is missing.'],
  ['p-specs', 'Nicholas', false, 'Write down unit weight, charger needed and what is in the box', 'The website still needs these (website/docs/INFORMATION-UPDATES.md).'],
  ['p-team', 'Karam', false, 'Add the team to the About page', 'The team section is hidden right now.'],
  ['p-social', 'Ben', false, 'Make the social accounts and link them on the website', ''],
];

const FINISHED_JOBS = ['t-1', 't-4', 't-5']; // confirmed in the repo or the 21 Dec log
const DROPPED = { jobs: ['t-9'], checklist: ['g-8'] }; // weather licence: the team decided it is not needed

// Plain-words versions of the old technical titles, by id.
const PLAIN = {
  'g-1': 'Alarm rings on time with Wi-Fi off (volume, snooze and vibration work)',
  'g-2': 'Newest software on the device, with "always listening" switched off',
  'g-3': 'Screen shows no glitches on the real device',
  'g-4': 'Decide how people pay (card, bank transfer or cash)',
  'g-5': 'Decide delivery or pickup, and who pays for shipping',
  'g-6': 'Publish the return and repair promise on the website',
  'g-7': 'Privacy page says how long voice recordings are kept',
  'g-9': 'Upgrade the cloud plan ($5 a month) before unit 6 ships',
  'g-10': 'Real photos of the white case on the website',
  'g-11': 'Tax checked: no VAT for our JA student company',
  'g-12': 'Same prices and wording everywhere (€80, then €100)',
  'g-13': 'Website and cloud tests pass',
  'g-14': 'Marketing plan and 20 video openings ready',
  't-1': 'Put the "hold to ask" software on the device',
  't-2': 'Check the screen for glitches on the real device',
  't-3': 'Leave the alarm running one full night with Wi-Fi off',
  't-4': 'Fix the alarm set just before midnight',
  't-5': 'Make the device call the cloud less often',
  't-6': 'Upgrade the cloud plan ($5 a month) after 5 units',
  't-7': 'Prepare the cloud for more than 80 devices',
  't-8': 'Add the Google sign-in file to the iPhone app',
  't-10': 'Take photos of the white case and replace the 3D pictures',
  't-11': 'Write on the privacy page how long voice recordings are kept',
  't-12': 'Film the first 5 short videos',
  't-13': 'Cloud security improved',
  't-14': 'Prices and marketing plan made consistent',
  't-15': 'Assistant and welcome text updated',
  't-16': 'Set up the trade fair demo and preorder QR card',
};

// Round 2: work sits with the person whose role it is. Production work stays with Angelo and Nicholas.
const JOB_OWNERS = { 't-2': 'Nicholas', 't-3': 'Nicholas', 't-6': 'Angelo', 't-7': 'Angelo', 't-10': 'Karam', 't-12': 'Ben', 't-16': 'Mikey' };
const STEP_OWNERS = {
  'g-1': 'Nicholas', 'g-2': 'Angelo', 'g-3': 'Nicholas', 'g-4': 'Avner', 'g-5': 'Maximilian', 'g-6': 'Niv', 'g-7': 'Angelo',
  'g-9': 'Angelo', 'g-10': 'Karam', 'm-boxed': 'Nicholas',
};
const ROLE_JOBS = [
  ['r-meet', 'Mikey', true, 'Run a 20-minute team meeting every week', 'Open Team Jobs. Everyone says what they finished and what is stuck. Stuck things get a helper.'],
  ['r-deadlines', 'Mikey', true, 'Get all JA deadlines from Mrs Evi', 'Write each date on the Notice Board.'],
  ['r-fair', 'Mikey', false, 'Book our trade fair spot and plan who stands when', ''],
  ['r-creators', 'Ben', true, 'Ask 5 student pages or creators to show NOCTIS', 'Note who said yes on the Notice Board.'],
  ['r-waitlist', 'Ben', false, 'Get 30 people on the waitlist', ''],
  ['r-email', 'Karam', true, 'Write the "preorders are open" email', 'Short and friendly.'],
  ['r-leads', 'Maximilian', true, 'List 30 people or shops who might buy one', 'Family, teachers, friends of the company. Write how to reach each one.'],
  ['r-courier', 'Maximilian', false, 'Find the price of sending one unit', 'Compare two couriers and free pickup in Limassol.'],
  ['r-ask', 'Niv', true, 'Ask 10 people if they would pay €80 for NOCTIS', 'Write down why they said yes or no, and post what you learn.'],
  ['r-buyers', 'Niv', false, 'Keep the Orders list up to date', 'For every buyer: name, paid, delivered.'],
  ['r-money', 'Avner', true, 'Write down all money in and out so far', 'Start with €620 raised and €319.78 spent. Fix the numbers in Money if they are wrong.'],
  ['r-pay', 'Avner', true, 'Set up how buyers pay and try it with €1', 'Bank transfer or cash is fine. Write the steps in Files.'],
];

export function upgrade(state) {
  return signups(groups(roles(plan(state))));
}

// Round 3: work belongs to a group. Growth and marketing work stays with the person, as do jobs already started.
const PERSONAL = ['t-10', 't-12', 'p-social', 'p-team', 'r-creators', 'r-waitlist', 'r-email', 'g-10', 'm-email1', 'm-videos', 'm-reviews', 'm-price', 'm-total', 'm-other'];

function groups(state) {
  if (state.plan >= 3) return state;
  const s = structuredClone(state);
  const move = (x) => { if (!PERSONAL.includes(x.id)) x.for = groupOf(x.for) || x.for; };
  s.jobs.filter((j) => j.status === 'todo').forEach(move);
  s.checklist.forEach(move);
  s.plan = 3;
  return s;
}

// Round 4: the "sign-ups are broken" job was a mistake. The website hides those addresses on purpose.
const REWORD = {
  'p-preorder': { title: 'Send one test preorder and check that it arrives' },
  'r-waitlist': { notes: '' },
  'r-email': { notes: 'Short and friendly.' },
};

function signups(state) {
  if (state.plan >= 4) return state;
  const s = structuredClone(state);
  s.jobs = s.jobs.filter((j) => j.id !== 'p-orders');
  for (const j of s.jobs) Object.assign(j, REWORD[j.id]);
  s.plan = 4;
  return s;
}

function roles(state) {
  if (state.plan >= 2) return state;
  const s = structuredClone(state);
  for (const j of s.jobs) {
    j.for = JOB_OWNERS[j.id] || j.for;
    if (j.id === 'p-hqcode') Object.assign(j, { status: 'done', why: '', doneAt: s.updatedAt });
  }
  for (const c of s.checklist) c.for = STEP_OWNERS[c.id] || c.for;
  s.jobs.push(...ROLE_JOBS.map(([id, who, urgent, title, notes]) => ({ id, title, for: who, status: 'todo', urgent, due: '', notes, why: '', updatedAt: s.updatedAt, doneAt: null, doneBy: null })));
  s.plan = 2;
  return s;
}

function plan(state) {
  if (state.plan >= 1) return state;
  const s = structuredClone(state);
  const now = s.updatedAt;

  for (const [key, ids] of Object.entries(DROPPED)) {
    const type = key === 'jobs' ? 'job' : 'check';
    for (const item of s[key].filter((x) => ids.includes(x.id))) s.trash.unshift({ id: `drop-${item.id}`, type, item, by: 'the cleanup', at: now });
    s[key] = s[key].filter((x) => !ids.includes(x.id));
  }
  for (const j of s.jobs) if (FINISHED_JOBS.includes(j.id)) Object.assign(j, { status: 'done', why: '', doneAt: now });

  for (const c of s.checklist) { c.phase ??= 'ready'; c.label = PLAIN[c.id] || c.label; }
  for (const j of s.jobs) j.title = PLAIN[j.id] || j.title;
  for (const [phase, list] of Object.entries(MILESTONES)) {
    for (const [key, label, who, done] of list) s.checklist.push({ id: `m-${key}`, label, for: who, done: Boolean(done), phase });
  }
  if (!s.checklist.some((c) => c.phase === 'ready')) s.checklist.push({ id: 'm-ready', label: 'Payment, returns and delivery rules agreed', for: EVERYONE, done: false, phase: 'ready' });

  s.jobs.push(...JOBS.map(([id, who, urgent, title, notes]) => ({ id, title, for: who, status: 'todo', urgent, due: '', notes, why: '', updatedAt: now, doneAt: null, doneBy: null })));
  s.plan = 1;
  return s;
}
