// The /join page: the form posts to the waitlist.
import { initWaitlist } from './waitlist.js?v=6';

const form = document.querySelector('#form');
if (form) {
  initWaitlist(form, { hide: [document.querySelector('#formHead')] });
  document.querySelector('#joinFallback').hidden = true;
  form.hidden = false;
}
