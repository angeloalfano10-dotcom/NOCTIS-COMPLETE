import { readFileSync } from "node:fs";
import { Composio } from "../src/composio.js";
const env = JSON.parse(readFileSync(new URL("../.secrets/secrets.json", import.meta.url)));
const c = new Composio(env);
const user = JSON.parse(env.BOARDS_JSON)[0].user_id;
const s = await c.session(user);
const j = await c.api("GET", `/api/v3.1/tool_router/session/${s}/toolkits?toolkits=googlecalendar`);
console.log(JSON.stringify(j.items?.map(i => ({ slug: i.slug, ca: i.connected_account && { status: i.connected_account.status } })), null, 0));
console.log("connected:", await c.connected(user), "gmail:", await c.connected(user, "gmail"));
