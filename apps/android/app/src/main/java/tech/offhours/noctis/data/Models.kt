package tech.offhours.noctis.data

import org.json.JSONArray
import org.json.JSONObject

// ---------------------------------------------------------------- the assistant's settings

/** How the assistant talks and what it knows. The names match the firmware and the bridge. */
data class AiSettings(
    val nickname: String = "",
    val personality: String = "Warm",
    val voice: String = "Emily",
    val length: String = "brief",
    val about: String = "",
) {
    /** What goes on the wire. Too-long text is cut where the bridge would cut it anyway. */
    fun json(): JSONObject = jsonOf(
        "nickname" to nickname.trim().take(NICKNAME_LIMIT), "personality" to personality, "voice" to voice,
        "length" to length, "about" to about.trim().take(ABOUT_LIMIT))

    companion object {
        const val NICKNAME_LIMIT = 40
        const val ABOUT_LIMIT = 500
        val PERSONALITIES = listOf("Warm", "Calm", "Professional")
        val VOICES = listOf("Emily", "Smith", "Sarah", "Dryw", "Skye", "Alvin")
        val LENGTHS = listOf("brief", "short", "detail")
        fun lengthTitle(l: String) = when (l) { "brief" -> "One sentence"; "short" -> "Short"; else -> "More detail" }

        /** Reads what the bridge reports. A value it doesn't know becomes the default. */
        fun from(j: JSONObject?) = AiSettings(
            nickname = j.str("nickname"),
            personality = j.str("personality").takeIf { it in PERSONALITIES } ?: "Warm",
            voice = j.str("voice").takeIf { it in VOICES } ?: "Emily",
            length = j.str("length").takeIf { it in LENGTHS } ?: "brief",
            about = j.str("about"))
    }
}

// ---------------------------------------------------------------- people NOCTIS may email

data class Contact(val name: String, val email: String) {
    fun json(): JSONObject = jsonOf("name" to name, "email" to email)

    companion object {
        const val LIMIT = 12
        const val NAME_LIMIT = 40
        const val EMAIL_LIMIT = 120

        /** The same rule as the bridge: one @, something either side, and a dot in the domain. */
        fun isValidEmail(s: String): Boolean {
            val t = s.trim()
            if (t.isEmpty() || t.length > EMAIL_LIMIT || t.any { it.isWhitespace() }) return false
            val parts = t.split('@')
            if (parts.size != 2 || parts[0].isEmpty() || parts[1].isEmpty()) return false
            val d = parts[1]
            return d.contains('.') && !d.startsWith('.') && !d.endsWith('.')
        }

        fun list(a: JSONArray?): List<Contact> = a.objects().map { Contact(it.str("name"), it.str("email")) }
            .filter { it.name.isNotBlank() && it.email.isNotBlank() }

        /** What the bridge will keep: cut to its limits, no repeats by name, at most twelve. */
        fun cleaned(list: List<Contact>): List<Contact> {
            val out = ArrayList<Contact>()
            for (c in list) {
                val name = c.name.trim().take(NAME_LIMIT)
                val email = c.email.trim().take(EMAIL_LIMIT)
                if (name.isEmpty() || !isValidEmail(email)) continue
                if (out.any { it.name.lowercase() == name.lowercase() }) continue
                out.add(Contact(name, email))
                if (out.size == LIMIT) break
            }
            return out
        }
    }
}

data class Place(val name: String, val detail: String, val lat: Double, val lon: Double) {
    fun json(): JSONObject = jsonOf("name" to name, "detail" to detail, "lat" to lat, "lon" to lon)
    companion object {
        fun from(j: JSONObject?) = if (j == null) null else Place(j.str("name"), j.str("detail"), j.optDouble("lat"), j.optDouble("lon"))
    }
}

// ---------------------------------------------------------------- the link to one NOCTIS

/** The private, sealed channel to this owner's NOCTIS. Kept encrypted with a key in the Android Keystore. */
data class Link(val channel: String, val key: ByteArray, val board: String, val linkedAt: Long) {
    override fun equals(other: Any?) = other is Link && channel == other.channel && key.contentEquals(other.key) && board == other.board
    override fun hashCode() = channel.hashCode()
    fun json(): JSONObject = jsonOf("channel" to channel, "key" to Seal.encode(key), "board" to board, "at" to linkedAt)

    companion object {
        fun from(j: JSONObject?): Link? {
            if (j == null) return null
            val key = try { Seal.decode(j.str("key")) } catch (e: Exception) { return null }
            return Link(j.str("channel"), key, j.str("board"), j.optLong("at")).takeIf { it.channel.isNotEmpty() && key.isNotEmpty() }
        }
    }
}

// ---------------------------------------------------------------- what the bridge reports

/** One linked account at the bridge: Google Calendar or Gmail. */
data class Conn(val available: Boolean = false, val linked: Boolean = false, val account: String = "") {
    companion object { fun from(j: JSONObject?) = Conn(j.bool("available"), j.bool("linked"), j.str("account")) }
}

data class Note(val to: String, val subject: String, val at: String)

enum class Toolkit(val wire: String, val title: String) { Calendar("googlecalendar", "Google Calendar"), Gmail("gmail", "Gmail") }

/** What the bridge says about this NOCTIS. */
data class RemoteState(
    val board: String = "NOCTIS",
    val assistant: Boolean = true,
    val calendar: Conn = Conn(),
    val gmail: Conn = Conn(),
    val settings: AiSettings? = null,
    val contacts: List<Contact> = emptyList(),
    val notes: List<Note> = emptyList(),
    val now: String = "",
    val voiceConsole: Boolean = false,
    /** The alarms set on NOCTIS. Null when this NOCTIS can't take alarms from the phone yet (it doesn't send them). */
    val alarms: List<DeviceAlarm>? = null,
    val revision: Int? = null,
    val bedside: Boolean = false,
    val boardOffline: Boolean = false,
    /** UTC second a night began on NOCTIS, when one is running or waiting to be fetched. */
    val night: Long? = null,
    val tracking: Boolean = false,
    /** Night display mode on NOCTIS: 0 Eyes, 1 Dim clock, 2 Dark, 3 Red dim. */
    val display: Int? = null,
) {
    fun conn(t: Toolkit) = if (t == Toolkit.Calendar) calendar else gmail

    companion object {
        fun from(j: JSONObject): RemoteState {
            val zone = j.strOrNull("boardZone")
            val alarms = if (!j.has("alarms") || j.isNull("alarms")) null
            else DeviceAlarm.list(j.optJSONArray("alarms")).map { a -> if (zone != null) a.copy(zone = zone) else a }
            return RemoteState(
                board = j.str("board"), assistant = j.bool("assistant"),
                calendar = Conn.from(j.obj("calendar")), gmail = Conn.from(j.obj("gmail")),
                settings = j.obj("settings")?.let { AiSettings.from(it) },
                contacts = Contact.list(j.optJSONArray("contacts")),
                notes = j.optJSONArray("notes").objects().map { Note(it.str("to"), it.str("subject"), it.str("at")) },
                now = j.str("now"), voiceConsole = j.bool("voice_console"),
                alarms = alarms, revision = j.intOrNull("revision"), bedside = j.bool("bedside"),
                boardOffline = j.bool("boardOffline"),
                night = j.doubleOrNull("night")?.toLong(), tracking = j.bool("tracking"),
                display = j.intOrNull("display")?.takeIf { it in 0..3 })
        }
    }
}

/** "YYYY-MM-DD HH:MM" in the board's time zone; an all-day event is "YYYY-MM-DD 00:00". */
data class CalendarEvent(val title: String, val start: String, val allDay: Boolean) {
    val date get() = start.take(10)
    val time get() = if (allDay) "All day" else start.drop(11).take(5)
}

/** Tomorrow morning, from the forecast. */
data class Morning(val place: String, val tempAt7: Int, val words: String, val high: Int, val low: Int, val rainChance: Int)

// ---------------------------------------------------------------- the owner

data class Person(val uid: String, val name: String, val email: String, val verified: Boolean, val google: Boolean) {
    val firstName get() = name.trim().substringBefore(' ').ifEmpty { email.substringBefore('@').replaceFirstChar { it.uppercase() } }
    /** What the bridge is told about the owner at the first contact. */
    fun who(): JSONObject = jsonOf("name" to name.take(60), "email" to email.take(120))
}

// ---------------------------------------------------------------- what the app keeps on the phone

/** Everything except the link (which is encrypted apart). Changes made while NOCTIS can't be reached are marked by a
 *  revision: [aiRevision] goes up with every edit and [aiSentRevision] is the last one NOCTIS confirmed, so an edit made
 *  while an earlier one is still on its way is never lost. */
data class LocalData(
    val guest: Boolean = false,
    val onboarded: Boolean = false,
    val ai: AiSettings = AiSettings(),
    val aiRevision: Int = 0,
    val aiSentRevision: Int = 0,
    val contacts: List<Contact> = emptyList(),
    val contactsRevision: Int = 0,
    val contactsSentRevision: Int = 0,
    val place: Place? = null,
    /** When the owner agreed that what this phone sends NOCTIS may reach the services that power it (ms). Null: not agreed. */
    val sharingAllowedAt: Long? = null,
    /** The last night fetched from NOCTIS, "<channel tail>:<start>", so it is fetched once. */
    val nightReceipt: String = "",
    /** Queued alarm list waiting to retry when NOCTIS comes back online. */
    val pendingAlarms: List<DeviceAlarm>? = null,
    /** Alarm revision the clock had when [pendingAlarms] was queued, so reconnect never overwrites newer clock edits. */
    val pendingAlarmsBaseRevision: Int? = null,
    /** True when a previous `forget()` could not reach NOCTIS. */
    val pendingErase: Boolean = false,
) {
    val aiPending get() = aiRevision != aiSentRevision
    val contactsPending get() = contactsRevision != contactsSentRevision

    fun json(): String = jsonOf(
        "guest" to guest, "onboarded" to onboarded, "ai" to ai.json(), "aiRevision" to aiRevision, "aiSentRevision" to aiSentRevision,
        "contacts" to contacts.toJson { it.json() }, "contactsRevision" to contactsRevision,
        "contactsSentRevision" to contactsSentRevision, "place" to place?.json(), "sharingAllowedAt" to sharingAllowedAt,
        "nightReceipt" to nightReceipt,
        "pendingAlarms" to pendingAlarms?.toJson { it.json() },
        "pendingAlarmsBaseRevision" to pendingAlarmsBaseRevision,
        "pendingErase" to pendingErase).toString()

    companion object {
        fun from(s: String?): LocalData {
            if (s.isNullOrEmpty()) return LocalData()
            return try {
                val j = JSONObject(s)
                val queued = if (!j.has("pendingAlarms") || j.isNull("pendingAlarms")) null else DeviceAlarm.list(j.optJSONArray("pendingAlarms"))
                val queuedBaseRev = if (queued == null || !j.has("pendingAlarmsBaseRevision") || j.isNull("pendingAlarmsBaseRevision")) null else j.intOrNull("pendingAlarmsBaseRevision")
                LocalData(j.bool("guest"), j.bool("onboarded"), AiSettings.from(j.obj("ai")), j.optInt("aiRevision"),
                    j.optInt("aiSentRevision"), Contact.list(j.optJSONArray("contacts")), j.optInt("contactsRevision"),
                    j.optInt("contactsSentRevision"), Place.from(j.obj("place")),
                    if (j.isNull("sharingAllowedAt") || !j.has("sharingAllowedAt")) null else j.optLong("sharingAllowedAt"),
                    j.str("nightReceipt"), queued, queuedBaseRev, j.bool("pendingErase", false))
            } catch (e: Exception) { LocalData() }
        }
    }
}
