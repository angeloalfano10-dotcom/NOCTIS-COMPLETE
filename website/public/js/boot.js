// Runs before first paint, so it is tiny and has no dependencies. It marks the page as scripted and decides
// whether the opening plays: once per session, and never when the address asks for a section or for ?still.
(function (c) {
  c.remove('no-js'); c.add('js');
  if (/[?&]still\b/.test(location.search)) c.add('static');
  try {
    if (location.hash || sessionStorage.getItem('oh.seen')) c.add('seen');
    sessionStorage.setItem('oh.seen', '1');
  } catch (e) { c.add('seen'); }
})(document.documentElement.classList);
