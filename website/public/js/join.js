// The /join page: the form posts to the waitlist.
import { initWaitlist } from './waitlist.js?v=2';

const form = document.querySelector('#form');
if (form) initWaitlist(form, { hide: [document.querySelector('#formHead')] });
