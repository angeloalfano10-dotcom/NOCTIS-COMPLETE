import { get, put } from '@vercel/blob';
import { createStore } from '../lib/store.js';
import { createHandler } from '../lib/http.js';

// Previews get their own data file so trying things out never touches the live one.
const path = process.env.VERCEL_ENV === 'production' ? 'hq/v2.json' : 'hq/v2-preview.json';

export default createHandler(createStore({ get, put }, { path }));
