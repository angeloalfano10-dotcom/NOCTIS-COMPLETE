"""NOCTIS bridge: gives each board's assistant Google Calendar (through Composio) and lets the
board change its voice.

xiaozhi.me has no box for an MCP server URL. Instead every agent has an "MCP endpoint" (a wss://
address): a program connects out to it and offers tools, and the agent can then call them. This
script is that program, for every board listed in boards.json, all in one process.

Tools offered to the assistant:
  calendar.connect       link the owner's Google account: returns a link for self.screen.show_qr
  calendar.disconnect    unlink it again (the owner asked to)
  calendar.list_events / create_event / update_event / delete_event
                         Google Calendar through Composio. Times go in and out as the board's local
                         wall-clock time; the bridge adds the time zone (the model gets offsets and
                         daylight-saving changes wrong). Every reply carries "now" (the owner's local
                         time): tool descriptions are fetched once per connection, so a date in them goes stale.
  noctis.apply_voice     switch the agent's speaking voice (xiaozhi console API)

It also sends each board its owner's next calendar events for the clock's "Up next" page whenever they change:
Composio's calendar sync trigger tells the bridge about changes made anywhere (phone, computer), the assistant's own
calendar tools refresh it at once, and the list is published to the board's private ntfy.sh topic, which the board
reads with short requests. Works wherever the board is (home Wi-Fi, a phone hotspot), with nothing incoming on this PC.
The board's Settings page can unlink the calendar: it posts "calendar_disconnect" to the same topic + "-cmd", which
this bridge listens to.

Setup: copy .env.example to .env and boards.example.json to boards.json, fill them in, then
    python noctis_bridge.py
"""
import asyncio
import base64
import datetime
import hashlib
import hmac
import json
import logging
import os
import socket
import sys
import threading
import time
import urllib.request
from pathlib import Path
from zoneinfo import ZoneInfo

import websockets
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from dotenv import load_dotenv
from tzlocal import get_localzone_name

HERE = Path(__file__).resolve().parent
load_dotenv(HERE / ".env")
logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("noctis")

COMPOSIO_API_KEY = os.environ.get("COMPOSIO_API_KEY", "")
XIAOZHI_TOKEN = os.environ.get("XIAOZHI_CONSOLE_TOKEN", "")
XIAOZHI_API = "https://xiaozhi.me/api"

# the voices the board offers (src/noctis/onboard.c), by name
VOICES = {
    "emily": "en_female_emily_mars_bigtts",
    "smith": "en_male_smith_mars_bigtts",
    "sarah": "en_female_sarah_mars_bigtts",
    "dryw": "en_male_dryw_mars_bigtts",
    "skye": "zh_female_shuangkuaisisi_moon_bigtts",
    "alvin": "zh_male_wennuanahu_moon_bigtts",
}

MAX_RESULT = 3000          # characters of tool output sent back (the assistant speaks it)
DEFAULT_TZ = get_localzone_name()


# ---------------------------------------------------------------- Google Calendar (Composio)
def wall_time(text):
    """Parse ISO-8601 date/time strings into a naive local wall-clock datetime.
    Properly handles trailing 'Z' and explicit '+HH:MM'/'-HH:MM' timezone offsets."""
    t = str(text).strip()
    if t.endswith("Z"):
        t = t[:-1] + "+00:00"
    dt = datetime.datetime.fromisoformat(t)
    return dt.replace(tzinfo=None)


def day(text, tz):
    if not text:
        return datetime.datetime.now(ZoneInfo(tz)).date()
    return datetime.date.fromisoformat(str(text).strip()[:10])


def local_iso(iso, tz):
    """Google's start -> '2026-10-25 18:30' local (for alarms 'before my appointment')."""
    if "dateTime" in iso:
        d = datetime.datetime.fromisoformat(iso["dateTime"].replace("Z", "+00:00")).astimezone(ZoneInfo(tz))
        return d.strftime("%Y-%m-%d %H:%M")
    return iso.get("date", "")


def say_time(iso, tz):
    """Google's start/end -> 'Sun 25 Oct 18:30' in the board's time zone ('Sun 25 Oct' all day)."""
    if "dateTime" in iso:
        d = datetime.datetime.fromisoformat(iso["dateTime"].replace("Z", "+00:00")).astimezone(ZoneInfo(tz))
        return d.strftime("%a %d %b %H:%M")
    return datetime.date.fromisoformat(iso.get("date", "1970-01-01")).strftime("%a %d %b") + " (all day)"


def now_text(tz):
    return datetime.datetime.now(ZoneInfo(tz)).strftime("%A %d %B %Y, %H:%M")


def event_out(e, tz):
    return {"id": e.get("id"), "title": e.get("summary", "(no title)"),
            "start": say_time(e.get("start", {}), tz), "end": say_time(e.get("end", {}), tz),
            "start_local": local_iso(e.get("start", {}), tz),
            **({"location": e["location"]} if e.get("location") else {}),
            **({"description": e["description"][:200]} if e.get("description") else {})}


class Calendar:
    def __init__(self):
        from composio import Composio
        self.composio = Composio(api_key=COMPOSIO_API_KEY)
        self.sessions = {}

    def session(self, user_id):
        if user_id not in self.sessions:
            self.sessions[user_id] = self.composio.sessions.create(user_id=user_id, toolkits=["googlecalendar"])
        return self.sessions[user_id]

    def connected(self, user_id):
        details = self.session(user_id).toolkits(toolkits=["googlecalendar"])
        return any(i.connection and i.connection.is_active for i in details.items)

    def account(self, user_id):
        """the linked Google account: the primary calendar's name is its address"""
        data = self.run(user_id, "GOOGLECALENDAR_EVENTS_LIST", {"calendarId": "primary", "maxResults": 1})
        return data.get("summary", "")

    def connect(self, user_id):
        if self.connected(user_id):
            try:
                who = self.account(user_id)
            except Exception:
                who = ""
            return {"connected": True, "account": who,
                    "message": "Google Calendar is already connected" + (f" ({who})." if who else ".") +
                               " To link a different account, call calendar.disconnect first."}
        req = self.session(user_id).authorize("googlecalendar")
        return {"connected": False, "url": req.redirect_url,
                "next": "Call self.screen.show_qr with this url and caption 'Scan to connect Google "
                        "Calendar.', then tell the user to scan it with their phone and sign in."}

    def disconnect(self, user_id):
        """unlink every Google Calendar connection of this owner (and revoke NOCTIS's access at Google)"""
        accs = self.composio.connected_accounts.list(user_ids=[user_id], toolkit_slugs=["googlecalendar"])
        gone = 0
        revoke_failed = 0
        for a in accs.items:
            try:
                self.composio.connected_accounts.delete(a.id, revoke_on_delete=True)
            except Exception as exc:
                revoke_failed += 1
                log.warning("Google revoke failed for %s (%s): %s; deleting local link anyway", user_id, a.id, exc)
                try:
                    self.composio.connected_accounts.delete(a.id)
                except Exception as exc2:
                    log.error("Failed to delete Composio connection %s for %s: %s", a.id, user_id, exc2)
                    continue
            gone += 1
        self.sessions.pop(user_id, None)
        _links.pop(user_id, None)
        _watched.discard(user_id)
        mark_dirty(user_id)          # the board's settings show the QR code again
        log.info("Google Calendar disconnected for %s (%d connection(s) removed, %d revoke failure(s))", user_id, gone, revoke_failed)
        return {"disconnected": True,
                "revoke_failed": revoke_failed,
                "message": "Google Calendar is disconnected. NOCTIS can't see or change it any more. "
                           "To link it again, call calendar.connect."}

    def run(self, user_id, slug, args):
        res = self.session(user_id).execute(slug, arguments=args)
        if res.result_type != "completed":
            raise RuntimeError(res.error or res.result_type)
        return res.data

    def get_event(self, user_id, tz, event_id):
        e = self.run(user_id, "GOOGLECALENDAR_EVENTS_GET", {"calendar_id": "primary", "event_id": event_id, "time_zone": tz})
        return e.get("response_data", e) if isinstance(e, dict) else {}

    def list_events(self, user_id, tz, a):
        d0 = day(a.get("date_from"), tz)
        if a.get("date_to"):
            d1 = day(a["date_to"], tz)
        elif a.get("query") and not a.get("date_from"):   # looking for an event by name: the next two months
            d1 = d0 + datetime.timedelta(days=60)
        else:
            d1 = d0
        z = ZoneInfo(tz)
        args = {"calendarId": "primary", "singleEvents": True, "orderBy": "startTime", "maxResults": 15,
                "timeMin": datetime.datetime.combine(d0, datetime.time(0), z).isoformat(),
                "timeMax": datetime.datetime.combine(d1 + datetime.timedelta(days=1), datetime.time(0), z).isoformat()}
        if a.get("query"):
            args["query"] = a["query"]
        data = self.run(user_id, "GOOGLECALENDAR_EVENTS_LIST", args)
        events = [event_out(e, tz) for e in (data.get("items") or [])]
        return {"now": now_text(tz), "from": str(d0), "to": str(d1), "events": events, "account": data.get("summary", "")}

    def create_event(self, user_id, tz, a):
        start = wall_time(a["start"])
        mins = int(a.get("duration_minutes") or 60)
        args = {"calendar_id": "primary", "summary": a.get("title") or "Event",
                "start_datetime": start.strftime("%Y-%m-%dT%H:%M:%S"), "timezone": tz,
                "event_duration_hour": mins // 60, "event_duration_minutes": mins % 60,
                "create_meeting_room": False}
        for k in ("location", "description"):
            if a.get(k):
                args[k] = a[k]
        e = self.run(user_id, "GOOGLECALENDAR_CREATE_EVENT", args)
        e = e.get("response_data", e) if isinstance(e, dict) else {}
        return {"created": True, "now": now_text(tz), "id": e.get("id"), "title": args["summary"],
                "start": start.strftime("%a %d %b %Y %H:%M"), "minutes": mins}

    def update_event(self, user_id, tz, a):
        """change any of title, start, duration, location, description; reads the event back so the reply is what
        Google now has"""
        args = {"calendar_id": "primary", "event_id": a["event_id"], "timezone": tz}
        if a.get("title"):
            args["summary"] = a["title"]
        for k in ("location", "description"):
            if a.get(k):
                args[k] = a[k]
        if a.get("start") or a.get("duration_minutes"):
            cur = None if a.get("start") and a.get("duration_minutes") else self.get_event(user_id, tz, a["event_id"])
            if a.get("start"):
                start = wall_time(a["start"])
            else:
                start = datetime.datetime.fromisoformat(local_iso(cur.get("start", {}), tz).replace(" ", "T"))
            if a.get("duration_minutes"):
                mins = int(a["duration_minutes"])
            else:
                s0, e0 = cur.get("start", {}).get("dateTime"), cur.get("end", {}).get("dateTime")
                mins = int((datetime.datetime.fromisoformat(e0.replace("Z", "+00:00")) -
                            datetime.datetime.fromisoformat(s0.replace("Z", "+00:00"))).total_seconds() // 60) if s0 and e0 else 60
            args["start_time"] = start.strftime("%Y-%m-%dT%H:%M:%S")
            args["end_time"] = (start + datetime.timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%S")
        if len(args) == 3:
            return {"error": "Nothing to change: give a new title, start, duration_minutes, location or description."}
        self.run(user_id, "GOOGLECALENDAR_PATCH_EVENT", args)
        return {"updated": True, "now": now_text(tz), "event": event_out(self.get_event(user_id, tz, a["event_id"]), tz)}

    def delete_event(self, user_id, tz, a):
        self.run(user_id, "GOOGLECALENDAR_DELETE_EVENT", {"calendar_id": "primary", "event_id": a["event_id"]})
        return {"deleted": True}


def calendar_tools(tz):
    # no date in here: the assistant fetches these once per connection, which can last days
    local = "Local time as YYYY-MM-DD HH:MM (24-hour, no time zone)."
    obj = lambda props, req: {"type": "object", "properties": props, "required": req}
    return [
        {"name": "calendar.list_events",
         "description": "List the owner's Google Calendar events between two dates (inclusive), in their local time. "
                        "Each event has an id, used to update or delete it. To find one event by name, pass query "
                        "and no dates: it searches the next 60 days. The reply's 'now' is the owner's current date "
                        "and time.",
         "inputSchema": obj({"date_from": {"type": "string", "description": "YYYY-MM-DD, default today"},
                             "date_to": {"type": "string", "description": "YYYY-MM-DD, default date_from"},
                             "query": {"type": "string", "description": "only events matching these words"}}, [])},
        {"name": "calendar.create_event",
         "description": "Add an event to the owner's Google Calendar. Work out the date from today's date (the "
                        "'now' of self.noctis.get_preferences or calendar.list_events). Read back the day and time "
                        "from the reply.",
         "inputSchema": obj({"title": {"type": "string"},
                             "start": {"type": "string", "description": local},
                             "duration_minutes": {"type": "integer", "description": "default 60"},
                             "location": {"type": "string"},
                             "description": {"type": "string"}}, ["title", "start"])},
        {"name": "calendar.update_event",
         "description": "Change an event in the owner's Google Calendar: rename it, move it, change its length, "
                        "location or notes. Find its id with calendar.list_events first. Give only what changes. "
                        "The reply is the event as Google now has it: say that back. Only say it changed if the "
                        "reply says updated.",
         "inputSchema": obj({"event_id": {"type": "string"},
                             "title": {"type": "string", "description": "new title"},
                             "start": {"type": "string", "description": "new start. " + local},
                             "duration_minutes": {"type": "integer", "description": "new length"},
                             "location": {"type": "string"},
                             "description": {"type": "string", "description": "new notes"}},
                            ["event_id"])},
        {"name": "calendar.delete_event",
         "description": "Delete an event from the owner's Google Calendar (get its id from "
                        "calendar.list_events). Confirm with the user first which event they mean.",
         "inputSchema": obj({"event_id": {"type": "string"}}, ["event_id"])},
        {"name": "calendar.disconnect",
         "description": "Unlink the owner's Google Calendar from NOCTIS, when they ask to disconnect, unlink or "
                        "remove their calendar or Google account, or to link a different account. Ask them to "
                        "confirm first. Afterwards NOCTIS can't see or change their calendar until they connect "
                        "again (calendar.connect, or Settings > Google Calendar on NOCTIS).",
         "inputSchema": obj({}, [])},
    ]


# ---------------------------------------------------------------- xiaozhi console (voice)
def xiaozhi(method, path, body=None):
    req = urllib.request.Request(XIAOZHI_API + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": "Bearer " + XIAOZHI_TOKEN,
                                          "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read())


def apply_voice(agent_id, voice):
    voice_id = VOICES.get(str(voice).strip().lower())
    if not voice_id:
        return {"error": "Unknown voice. Choose one of: " + ", ".join(v.title() for v in VOICES)}
    a = xiaozhi("GET", f"/agents/{agent_id}")["data"]["agent"]
    if a["tts_voice"] == voice_id:
        return {"ok": True, "message": f"Already using {voice.title()}."}
    # the console saves the whole role config at once; send it back with only the voice changed
    cfg = {k: a[k] for k in ("language", "character", "asr_speed", "tts_speech_speed", "tts_pitch",
                             "llm_model", "memory_type", "mcp_endpoints", "knowledge_base_ids")}
    cfg["teen_mode"] = bool(a["teen_mode"])
    cfg["tts_voice"] = voice_id
    r = xiaozhi("POST", f"/agents/{agent_id}/config", cfg)
    if not r.get("success"):
        return {"error": r.get("message", "the console refused the change")}
    return {"ok": True, "message": f"Voice set to {voice.title()}. It takes effect from the next conversation."}


# ---------------------------------------------------------------- MCP over the agent's endpoint
def tool_list(board, cal):
    tools = [
        {"name": "noctis.apply_voice",
         "description": "Switch the speaking voice of NOCTIS. voice is one of: Emily, Smith, Sarah, "
                        "Dryw, Skye, Alvin. After it succeeds call self.noctis.voice_applied.",
         "inputSchema": {"type": "object", "properties": {"voice": {"type": "string"}}, "required": ["voice"]}},
    ]
    if cal:
        tools.append({"name": "calendar.connect",
                      "description": "Link the owner's Google Calendar. Returns a link to show as a QR "
                                     "code, or says it is already connected (and which account).",
                      "inputSchema": {"type": "object", "properties": {}}})
        tools += calendar_tools(board.get("timezone", DEFAULT_TZ))
    return tools


def call_tool(board, cal, name, args):
    if name == "noctis.apply_voice":
        return apply_voice(board["agent_id"], args.get("voice", ""))
    if not cal:
        return {"error": "Google Calendar is not set up on the NOCTIS server."}
    if name == "calendar.connect":
        return cal.connect(board["user_id"])
    if name == "calendar.disconnect":
        return cal.disconnect(board["user_id"])
    fn = {"calendar.list_events": cal.list_events, "calendar.create_event": cal.create_event,
          "calendar.update_event": cal.update_event, "calendar.move_event": cal.update_event,   # move: the old name
          "calendar.delete_event": cal.delete_event}.get(name)
    if not fn:
        return {"error": f"unknown tool {name}"}
    if not cal.connected(board["user_id"]):
        return {"error": "Google Calendar is not connected yet. Use calendar.connect first."}
    out = fn(board["user_id"], board.get("timezone", DEFAULT_TZ), args)
    if name != "calendar.list_events":
        mark_dirty(board["user_id"])   # the board's "Up next" page follows at once
    return out


async def handle(board, cal, ws, msg):
    method, mid = msg.get("method"), msg.get("id")
    if mid is None:                       # notifications need no reply
        return
    if method == "initialize":
        result = {"protocolVersion": msg.get("params", {}).get("protocolVersion", "2024-11-05"),
                  "capabilities": {"tools": {}}, "serverInfo": {"name": "noctis", "version": "1.0"}}
    elif method == "tools/list":
        log.info("[%s] the assistant fetched the tool list", board["name"])
        result = {"tools": tool_list(board, cal)}
    elif method == "tools/call":
        p = msg.get("params", {})
        name, args = p.get("name", ""), p.get("arguments") or {}
        log.info("[%s] %s %s", board["name"], name, json.dumps(args)[:200])
        try:
            out = await asyncio.to_thread(call_tool, board, cal, name, args)
            text, err = json.dumps(out, default=str)[:MAX_RESULT], isinstance(out, dict) and "error" in out
            if err:
                log.warning("[%s] %s -> %s", board["name"], name, text[:200])
        except Exception as e:  # report it to the assistant instead of dropping the call
            log.exception("[%s] %s failed", board["name"], name)
            text, err = json.dumps({"error": str(e)[:300]}), True
        result = {"content": [{"type": "text", "text": text}], "isError": err}
    elif method == "ping":
        result = {}
    else:
        await ws.send(json.dumps({"jsonrpc": "2.0", "id": mid,
                                  "error": {"code": -32601, "message": f"method not found: {method}"}}))
        return
    await ws.send(json.dumps({"jsonrpc": "2.0", "id": mid, "result": result}))


async def serve_board(board, cal):
    delay = 1
    while True:
        try:
            async with websockets.connect(board["mcp_endpoint"], ping_interval=30) as ws:
                log.info("[%s] connected to its agent", board["name"])
                delay = 1
                async for raw in ws:
                    try:
                        msg = json.loads(raw)
                    except ValueError:
                        continue
                    await handle(board, cal, ws, msg)
        except Exception as e:
            log.warning("[%s] disconnected (%s), retrying in %ds", board["name"], e, delay)
        await asyncio.sleep(delay)
        delay = min(delay * 2, 60)


# ---------------------------------------------------------------- the boards' "Up next" page (pushed on change)
PUSH_PORT = 8766
SYNC_TRIGGER = "GOOGLECALENDAR_GOOGLE_CALENDAR_EVENT_SYNC_TRIGGER"
_events = {}          # user_id -> last list sent
_dirty = set()        # user_ids whose events need fetching
_dirty_lock = threading.Lock()
_links = {}          # user_id -> (made at, Composio connect link) while not linked
_watched = set()     # user_ids with the calendar change trigger set up


def mark_dirty(user_id):
    with _dirty_lock:
        _dirty.add(user_id)


def board_events(board, cal):
    """the next events today and tomorrow, local times, for the board's clock page"""
    key = board["user_id"]
    tz = board.get("timezone", DEFAULT_TZ)
    out = {"linked": False, "events": []}
    if cal and not cal.connected(key):   # the board's setup shows this as a QR code
        hit = _links.get(key)
        if not hit or time.time() - hit[0] > 1200:
            r = cal.connect(key)
            hit = (time.time(), r.get("url", ""))
            _links[key] = hit
        out["connect_url"] = hit[1]
    elif cal:
        out["linked"] = True
        today = datetime.datetime.now(ZoneInfo(tz)).date()
        got = cal.list_events(key, tz, {"date_from": str(today), "date_to": str(today + datetime.timedelta(days=1))})
        out["account"] = got.get("account", "")[:63]   # the board's Settings show which Google account
        now_local = datetime.datetime.now(ZoneInfo(tz)).strftime("%Y-%m-%d %H:%M")
        for e in got["events"]:
            start = e.get("start_local", "")
            allday = len(start) == 10
            if not allday and start < now_local:
                continue
            out["events"].append({"start": start + (" 00:00" if allday else ""), "allday": allday, "title": e["title"][:47]})
            if len(out["events"]) == 8:
                break
    return out


RELAY_BASE = os.environ.get("NOCTIS_RELAY_BASE", "https://noctis-bridge.noctis-bridge.workers.dev").rstrip("/")


def board_secret_bytes(board):
    raw = board.get("secret", "")
    if isinstance(raw, list) and len(raw) == 32:
        return bytes(int(x) & 0xFF for x in raw)
    if isinstance(raw, str):
        s = raw.strip()
        if len(s) == 64:
            try:
                return bytes.fromhex(s)
            except ValueError:
                pass
        try:
            b = base64.b64decode(s, validate=True)
            if len(b) == 32:
                return b
        except Exception:
            pass
    return b""


def feed_topic(mac, secret=None):
    """Derive the board's private topic via HMAC-SHA256(board_secret, mac)."""
    if not secret or len(secret) != 32 or not any(secret):
        raise ValueError("Board secret (32 non-zero bytes) is required to derive feed_topic")
    m = "".join(ch for ch in str(mac).lower() if ch in "0123456789abcdef")
    digest = hmac.new(secret, m.encode("ascii"), hashlib.sha256).hexdigest()
    return "noctis-" + digest[:24]


def encrypt_feed_payload(secret, topic, payload_bytes):
    """AES-256-GCM encrypt payload using 12-byte random nonce + topic as AAD, returning base64."""
    if not secret or len(secret) != 32 or not any(secret):
        raise ValueError("Valid 32-byte board secret required")
    nonce = os.urandom(12)
    ct = AESGCM(secret).encrypt(nonce, payload_bytes, topic.encode("utf-8"))
    return base64.b64encode(nonce + ct).decode("ascii")


def decrypt_feed_payload(secret, topic, b64_text):
    """Decrypt AES-256-GCM payload encrypted with encrypt_feed_payload."""
    if not secret or len(secret) != 32 or not any(secret):
        raise ValueError("Valid 32-byte board secret required")
    raw = base64.b64decode(b64_text, validate=True)
    if len(raw) < 28:
        raise ValueError("Ciphertext too short")
    return AESGCM(secret).decrypt(raw[:12], raw[12:], topic.encode("utf-8"))


def verify_signed_cmd(secret, raw_msg, max_age_s=120):
    """Verify HMAC-SHA256 authenticated command envelope: {'cmd': ..., 'ts': ..., 'sig': ...}."""
    try:
        obj = json.loads(raw_msg)
        cmd = str(obj.get("cmd", ""))
        ts = int(obj.get("ts", 0))
        sig = str(obj.get("sig", "")).lower()
    except Exception:
        return None
    if not cmd or not sig or abs(int(time.time()) - ts) > max_age_s:
        return None
    expected = hmac.new(secret, f"{cmd}:{ts}".encode("utf-8"), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(sig, expected):
        return None
    return cmd


def push_feeds(boards, cal):
    """keep each board's events fresh and publish them when they change (and every 6 hours);
    re-read every 30 minutes as the day moves on. All payloads are AES-256-GCM encrypted over HTTPS."""
    def send(board):
        ev = _events.get(board["user_id"])
        if ev is None or not board.get("mac"):
            return
        secret = board_secret_bytes(board)
        if not secret or not any(secret):
            log.warning("[%s] missing 32-byte board secret; refusing to publish plaintext calendar feed", board["name"])
            return
        topic = feed_topic(board["mac"], secret)
        sealed = encrypt_feed_payload(secret, topic, json.dumps(ev, separators=(",", ":")).encode("utf-8"))
        req = urllib.request.Request(f"{RELAY_BASE}/{topic}", method="POST", data=sealed.encode("ascii"))
        try:
            urllib.request.urlopen(req, timeout=10).read()
        except Exception as e:
            log.warning("[%s] publishing events failed: %s", board["name"], e)

    def watch(b_):   # once the board's owner has linked Google Calendar
        if b_["user_id"] in _watched:
            return
        try:
            cal.composio.triggers.create(SYNC_TRIGGER, user_id=b_["user_id"], trigger_config={"calendarId": "primary", "interval": 1})
            _watched.add(b_["user_id"])
        except Exception as e:
            log.warning("[%s] calendar change trigger: %s", b_["name"], e)

    if cal:
        try:
            sub = cal.composio.triggers.subscribe()

            @sub.handle(trigger_slug=SYNC_TRIGGER)
            def on_change(event):
                uid = getattr(event, "user_id", None) or (event.get("user_id") if isinstance(event, dict) else None)
                log.info("calendar changed (%s)", uid)
                for b_ in boards:
                    if uid in (None, b_["user_id"]):
                        mark_dirty(b_["user_id"])
        except Exception as e:
            log.warning("calendar change notifications are off (%s): changes show within 30 minutes", e)

    for b_ in boards:
        mark_dirty(b_["user_id"])
    last_read, last_send = {}, time.time()
    while True:
        now = time.time()
        with _dirty_lock:
            todo = set(_dirty); _dirty.clear()
        for b_ in boards:
            uid = b_["user_id"]
            ev_old = _events.get(uid)
            not_linked = ev_old is not None and not ev_old.get("linked")
            if uid in todo or now - last_read.get(uid, 0) > (20 if not_linked else 1800):   # watch for a new link every 20 s
                last_read[uid] = now
                try:
                    ev = board_events(b_, cal)
                except Exception as e:
                    log.warning("[%s] reading events failed: %s", b_["name"], e)
                    continue
                if ev["linked"] and cal:
                    watch(b_)
                if ev != _events.get(uid):
                    _events[uid] = ev
                    log.info("[%s] %d upcoming events sent to the board", b_["name"], len(ev["events"]))
                    send(b_)
        if now - last_send > 6 * 3600:
            last_send = now
            for b_ in boards:
                send(b_)
        time.sleep(1)


def board_commands(board, cal):
    """the board's Settings > Google Calendar > Disconnect posts an HMAC-SHA256-authenticated JSON envelope
    to its topic + "-cmd" over HTTPS. Uses exponential backoff on reconnect."""
    secret = board_secret_bytes(board)
    if not secret or not any(secret):
        log.warning("[%s] missing 32-byte board secret; command listener disabled", board["name"])
        return
    base = f"{RELAY_BASE}/{feed_topic(board['mac'], secret)}-cmd/json"
    last_id = None
    delay = 1
    while True:
        try:
            with urllib.request.urlopen(base + (f"?since={last_id}" if last_id else ""), timeout=120) as r:
                delay = 1
                for raw in r:
                    try:
                        j = json.loads(raw)
                    except ValueError:
                        continue
                    if j.get("event") != "message":
                        continue
                    last_id = j.get("id") or last_id
                    cmd = verify_signed_cmd(secret, j.get("message", ""))
                    if cmd is None:
                        log.warning("[%s] rejected unauthenticated or expired command on cmd topic", board["name"])
                        continue
                    if cmd == "calendar_disconnect":
                        log.info("[%s] Settings on the board: disconnect Google Calendar", board["name"])
                        try:
                            cal.disconnect(board["user_id"])
                        except Exception as e:
                            log.warning("[%s] disconnecting failed: %s", board["name"], e)
        except Exception as e:
            log.warning("[%s] command topic disconnected (%s), retrying in %ds", board["name"], e, delay)
            time.sleep(delay)
            delay = min(delay * 2, 60)


async def main():
    boards = json.loads((HERE / "boards.json").read_text(encoding="utf-8"))
    cal = None
    if COMPOSIO_API_KEY:
        cal = await asyncio.to_thread(Calendar)
        log.info("Google Calendar ready (time zone %s)", DEFAULT_TZ)
    else:
        log.warning("COMPOSIO_API_KEY not set: Google Calendar is off")
    if not XIAOZHI_TOKEN:
        log.warning("XIAOZHI_CONSOLE_TOKEN not set: voice changes will fail")
    threading.Thread(target=push_feeds, args=(boards, cal), daemon=True).start()
    if cal:
        for b in boards:
            if b.get("mac"):
                threading.Thread(target=board_commands, args=(b, cal), daemon=True).start()
    await asyncio.gather(*(serve_board(b, cal) for b in boards))


if __name__ == "__main__":
    if "--check" in sys.argv:            # real calendar calls for the first board, then exit
        b = json.loads((HERE / "boards.json").read_text(encoding="utf-8"))[0]
        tz = b.get("timezone", DEFAULT_TZ)
        c = Calendar()
        print("connect:", c.connect(b["user_id"]))
        if c.connected(b["user_id"]):
            print(json.dumps(c.list_events(b["user_id"], tz, {}), indent=1))
            if "--write" in sys.argv:        # add a test event at 06:30 tomorrow, read it back, delete it
                tomorrow = datetime.datetime.now(ZoneInfo(tz)).date() + datetime.timedelta(days=1)
                made = c.create_event(b["user_id"], tz, {"title": "NOCTIS test", "start": f"{tomorrow} 06:30",
                                                         "duration_minutes": 30})
                print("created:", made)
                got = c.list_events(b["user_id"], tz, {"query": "NOCTIS test"})
                print("found by name:", got["events"])
                for e in got["events"]:
                    print("renamed:", c.update_event(b["user_id"], tz, {"event_id": e["id"], "title": "NOCTIS test 2"}))
                    print("moved:", c.update_event(b["user_id"], tz, {"event_id": e["id"], "start": f"{tomorrow} 06:45"}))
                    print("deleted:", c.delete_event(b["user_id"], tz, {"event_id": e["id"]}))
        sys.exit(0)
    asyncio.run(main())
