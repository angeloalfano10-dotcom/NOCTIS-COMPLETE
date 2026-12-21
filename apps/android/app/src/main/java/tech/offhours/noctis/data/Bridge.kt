package tech.offhours.noctis.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale

sealed interface ConnectResult {
    /** Open this https link in a browser tab so the owner can sign in to Google. */
    data class Link(val url: String) : ConnectResult
    /** Already connected: here is the new state. */
    data class Connected(val state: RemoteState) : ConnectResult
}

/** Everything the app asks NOCTIS to do. Behind an interface so the screens run on sample data and the tests on a fake. */
interface BridgeApi {
    suspend fun hello(who: Person?): RemoteState
    suspend fun helloFresh(who: Person?): RemoteState = hello(who)
    suspend fun settings(settings: AiSettings): RemoteState
    suspend fun contacts(list: List<Contact>): RemoteState
    suspend fun connect(toolkit: Toolkit): ConnectResult
    suspend fun disconnect(toolkit: Toolkit): RemoteState
    suspend fun events(days: Int): List<CalendarEvent>
    /** Replaces the alarms on NOCTIS. With the last revision seen, NOCTIS refuses a stale list. */
    suspend fun alarms(list: List<DeviceAlarm>, revision: Int?): RemoteState
    /** Tells NOCTIS that now is a light moment inside an alarm's window. */
    suspend fun wake(alarmId: String) {}
    /** Sends upcoming device-local calendar events to NOCTIS (`on = false` clears). */
    suspend fun agenda(events: List<CalendarEvent>, on: Boolean, timeZoneId: String): RemoteState {
        throw BridgeError.Refused("This NOCTIS doesn’t support calendar sync from Android yet.")
    }
    /** Optional bedside control capability (`volume`, `brightness`, `exception`). */
    suspend fun control(args: JSONObject): RemoteState {
        throw BridgeError.Refused("This NOCTIS doesn’t support direct controls yet.")
    }
    suspend fun unlink()
    /** Asks NOCTIS's online service to delete everything it holds for the owner and to forget this phone's link. */
    suspend fun forget()
    /** A night command: `start` returns the UTC start second; `finish` (with that start) returns the report. */
    suspend fun night(op: String, startSeconds: Long? = null): JSONObject
}

/** Links this phone and opens the bridge for a link. */
interface BridgeProvider {
    suspend fun pair(code: String): Link
    fun bridge(link: Link): BridgeApi
}

class RelayBridgeProvider(private val relay: RelayTransport = NtfyRelay()) : BridgeProvider {
    override suspend fun pair(code: String) = Pairing.pair(code, relay)
    override fun bridge(link: Link): BridgeApi = SealedBridge(link, relay)
}

/** Linking this phone to a NOCTIS with the six-digit code it reads out ("Link my phone"). */
object Pairing {
    const val ANSWER_TIMEOUT = 15.0

    /** The six digits, from whatever was typed or pasted ("481 293" works). Null when it isn't six digits. */
    fun normalize(input: String): String? {
        val kept = input.filter { !it.isWhitespace() && it != '-' }
        return if (kept.length == 6 && kept.all { it in '0'..'9' }) kept else null
    }

    /** Extracts a six-digit pairing code from raw digits or a QR/deep-link URI (e.g. `noctis://pair?code=481293`). */
    fun parseCodeOrLink(input: String): String? {
        val trimmed = input.trim()
        normalize(trimmed)?.let { return it }
        val withoutFragment = trimmed.substringBefore('#')
        val lower = withoutFragment.lowercase(Locale.US)
        if (!lower.startsWith("noctis://pair")) return null
        val afterHost = withoutFragment.substring("noctis://pair".length)
        if (afterHost.isNotEmpty() && afterHost[0] != '?' && afterHost[0] != '/') return null
        val query = withoutFragment.substringAfter('?', "")
        val codeParam = query.split('&').firstOrNull { it.startsWith("code=", ignoreCase = true) }?.substringAfter('=')
        val decoded = codeParam?.let {
            try {
                java.net.URLDecoder.decode(it, "UTF-8")
            } catch (_: IllegalArgumentException) {
                return null
            }
        }
        return decoded?.let { normalize(it) }
    }

    suspend fun pair(
        rawCode: String,
        relay: RelayTransport,
        timeoutSec: Double = ANSWER_TIMEOUT,
        expectedBoard: String? = null,
        now: () -> Long = System::currentTimeMillis,
    ): Link {
        val code = parseCodeOrLink(rawCode) ?: throw BridgeError.InvalidCode
        val mine = Seal.keyPair()
        val myPub = Seal.publicDer(mine)
        val nonce = Topics.nonce()
        if (nonce.length < 32) throw BridgeError.LinkNotChecked
        val topic = Topics.pair(code)
        val postedAt = relay.post(topic, jsonOf("op" to "pair", "nonce" to nonce, "pub" to myPub).toString())
        val reply = relay.wait(topic, postedAt, timeoutSec) { m -> m.takeIf { it.str("re") == "pair" && it.str("nonce") == nonce } }
            ?: throw BridgeError.NoAnswerToCode
        if (reply.has("ok") && !reply.bool("ok", true)) {
            val err = reply.str("error")
            val lower = err.lowercase(Locale.US)
            if ("too many" in lower || "rate" in lower || "lock" in lower || "limit" in lower) {
                throw BridgeError.RateLimited
            }
            throw BridgeError.Refused(err)
        }
        val theirPub = reply.str("pub")
        if (theirPub.isEmpty() || theirPub == myPub) throw BridgeError.LinkNotChecked
        val key = try { Seal.derive(mine.private, Seal.decode(theirPub), nonce) } catch (e: Exception) { throw BridgeError.LinkNotChecked }
        val inner = Seal.open(key, reply.str("box"), "pair:$nonce")?.let { runCatching { JSONObject(it) }.getOrNull() }
            ?: throw BridgeError.LinkNotChecked
        val channel = inner.str("channel")
        if (!Topics.isPlausibleChannel(channel)) throw BridgeError.LinkNotChecked
        val board = inner.str("board").trim()
        if (!expectedBoard.isNullOrBlank() && !board.equals(expectedBoard.trim(), ignoreCase = true)) {
            throw BridgeError.LinkNotChecked
        }
        return Link(channel, key, board.ifEmpty { "NOCTIS" }, now())
    }
}

/** Requests to the bridge over the sealed channel: `noctis-app-<channel>-up` out, `-dn` back. */
class SealedBridge(val link: Link, private val relay: RelayTransport) : BridgeApi {

    /** One request. Throws [BridgeError], or CancellationException when the coroutine is cancelled. */
    suspend fun call(op: String, args: JSONObject = JSONObject(), who: JSONObject? = null, timeoutSec: Double = 40.0): JSONObject {
        val id = Topics.nonce()
        val up = Topics.up(link.channel)
        val dn = Topics.down(link.channel)
        val request = jsonOf("id" to id, "op" to op, "args" to args)
        if (who != null) request.put("who", who)
        val message = jsonOf("v" to 1, "box" to Seal.seal(link.key, request.toString(), up)).toString()
        if (message.toByteArray().size >= RELAY_LIMIT) throw BridgeError.TooLarge

        val postedAt = relay.post(up, message)
        val key = link.key
        val reply = relay.wait(dn, postedAt, timeoutSec) { m ->
            Seal.open(key, m.str("box"), dn)?.let { runCatching { JSONObject(it) }.getOrNull() }?.takeIf { it.str("re") == id }
        } ?: throw BridgeError.NoAnswer
        if (!reply.bool("ok")) {
            val error = reply.str("error")
            throw if (error == "unlinked") BridgeError.Forgotten else BridgeError.Refused(error)
        }
        return reply
    }

    private fun state(reply: JSONObject) = RemoteState.from(reply.obj("state") ?: reply)

    override suspend fun hello(who: Person?) = state(call("hello", who = who?.who()))
    override suspend fun helloFresh(who: Person?) = state(call("hello", args = jsonOf("fresh" to true), who = who?.who()))
    override suspend fun settings(settings: AiSettings) = state(call("settings", settings.json()))
    override suspend fun contacts(list: List<Contact>) = state(call("contacts", jsonOf("list" to Contact.cleaned(list).toJson { it.json() })))

    override suspend fun connect(toolkit: Toolkit): ConnectResult {
        val r = call("connect", jsonOf("toolkit" to toolkit.wire), timeoutSec = 30.0)
        val url = r.str("url")
        if (url.startsWith("https://")) return ConnectResult.Link(url)
        if (r.bool("connected")) return ConnectResult.Connected(state(r))
        throw BridgeError.Refused("No sign-in link came back.")
    }

    override suspend fun disconnect(toolkit: Toolkit) = state(call("disconnect", jsonOf("toolkit" to toolkit.wire), timeoutSec = 30.0))

    override suspend fun events(days: Int): List<CalendarEvent> =
        call("events", jsonOf("days" to days)).optJSONArray("events").objects().map { CalendarEvent(it.str("title"), it.str("start"), it.bool("allday")) }

    override suspend fun alarms(list: List<DeviceAlarm>, revision: Int?): RemoteState {
        val args = jsonOf("list" to list.toJson { it.json() })
        if (revision != null) args.put("revision", revision)
        return state(call("alarms", args))
    }

    override suspend fun wake(alarmId: String) {
        call("wake", jsonOf("id" to alarmId, "why" to "light"), timeoutSec = 12.0)
    }

    override suspend fun agenda(events: List<CalendarEvent>, on: Boolean, timeZoneId: String): RemoteState {
        val rows = events.toJson { e ->
            if (e.allDay) jsonOf("title" to e.title.trim().take(60), "allday" to true, "date" to e.date)
            else jsonOf("title" to e.title.trim().take(60), "start" to e.start, "zone" to timeZoneId)
        }
        return state(call("agenda", jsonOf("on" to on, "list" to rows)))
    }

    override suspend fun control(args: JSONObject): RemoteState = state(call("control", args))

    override suspend fun unlink() { call("unlink", timeoutSec = 8.0) }

    override suspend fun forget() {
        val r = call("forget", timeoutSec = 15.0)
        if (!r.bool("forgotten")) throw BridgeError.Refused("NOCTIS didn’t confirm.")
    }

    override suspend fun night(op: String, startSeconds: Long?): JSONObject =
        call(op, if (startSeconds == null) JSONObject() else jsonOf("start" to startSeconds))

    companion object { const val RELAY_LIMIT = 4096 }
}
