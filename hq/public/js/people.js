// The team, from the offhours Company Report. Shared by the server and the browser.
export const PEOPLE = [
  { name: 'Mikey', pic: 'chess', role: 'CEO', does: 'Leads the team and makes the big calls', color: '#d9571f' },
  { name: 'Ben', pic: 'lift-off', role: 'Head of Growth', does: 'Grows customers, sales and reach', color: '#2f7d32' },
  { name: 'Nicholas', pic: 'car', role: 'Production', does: 'Board, wiring, building units, website and app', color: '#1565c0' },
  { name: 'Angelo', pic: 'guitar', role: 'Head of Production', does: 'Runs building, testing and delivery', color: '#7b3fb5' },
  { name: 'Karam', pic: 'butterfly', role: 'Marketing & Finance', does: 'Finds customers, records sales', color: '#c2185b' },
  { name: 'Maximilian', pic: 'skater', role: 'Sales & Purchasing Director', does: 'Sales, buying materials, partners', color: '#00838f' },
  { name: 'Niv', pic: 'frog', role: 'Sales & Purchasing', does: 'Sponsors and business partners', color: '#8d6e22' },
  { name: 'Avner', pic: 'fish', role: 'Finance Director', does: 'Tracks the money', color: '#455a64' },
];

export const EVERYONE = 'Everyone';
export const UNIT_STAGES = ['waiting', 'building', 'testing', 'ready', 'delivered'];
export const STAGE_WORDS = { waiting: 'Not started', building: 'Being built', testing: 'Being tested', ready: 'Ready to hand over', delivered: 'Delivered' };

// The path, in order. "after" phases happen once customers have units.
export const PHASES = [
  { id: 'base', title: 'Foundations', when: 'Done so far', after: false },
  { id: 'ready', title: 'Get ready to sell', when: 'Now', after: false },
  { id: 'preorder', title: 'Preorders', when: 'Dec 2026 to Feb 2027', after: false },
  { id: 'build', title: 'Build Batch 1 (10 units)', when: 'Jan to Mar 2027', after: false },
  { id: 'launch', title: 'Launch and deliver', when: 'Target: Q1 2027', after: false },
  { id: 'first', title: 'First customers', when: 'Spring 2027', after: true },
  { id: 'batch2', title: 'Batch 2 at €100', when: 'After Batch 1 sells out', after: true },
  { id: 'grow', title: 'Grow', when: 'Later in 2027', after: true },
  { id: 'beyond', title: 'Beyond the JA programme', when: 'After the school year', after: true },
];

// A job can belong to a whole group: anyone in it can take it.
export const GROUPS = [
  { name: 'CEO', members: ['Mikey'] },
  { name: 'Production', members: ['Angelo', 'Nicholas', 'Ben'] },
  { name: 'Sales', members: ['Maximilian', 'Niv'] },
  { name: 'Finance', members: ['Avner', 'Karam'] },
];
export const groupOf = (name) => GROUPS.find((g) => g.members.includes(name))?.name;
export const isGroup = (name) => GROUPS.some((g) => g.name === name);
