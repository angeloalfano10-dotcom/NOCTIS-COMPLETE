// Shared by the inner pages: the nav and the shared touches (js/fx.js). Content is never hidden waiting
// for a script. Add ?still to the address for the version with no motion.
import { initNav } from './nav.js?v=2';
import { initFx } from './fx.js?v=3';

const root = document.documentElement;
root.classList.replace('no-js', 'js');
const still = /[?&]still\b/.test(location.search);
if (still) root.classList.add('static');
const reduce = still || matchMedia('(prefers-reduced-motion: reduce)').matches;

initNav();
initFx({ reduce });
