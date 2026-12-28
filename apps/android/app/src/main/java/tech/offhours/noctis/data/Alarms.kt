package tech.offhours.noctis.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale

/** NOCTIS stores alarms, evaluates wake windows and rings independently of the phone.
 *
 *  On the wire (op `alarms`, and `alarms` in NOCTIS's state): `{"id":"a1","time":"06:30","days":[1,2,3,4,5],"window":30,"on":true}`.
 *  Days count from Monday (1) to Sunday (7); no days means once, at the next 06:30 or `date`. */
data class DeviceAlarm(
    val id: String = newId(),
    val hour: Int = 7,
    val minute: Int = 0,
    /** The days it rings, 1 Monday to 7 Sunday, in order. Empty: once. */
    val days: List<Int> = listOf(1, 2, 3, 4, 5),
    /** Minutes before the time when a sound may trigger the alarm. 0: exactly at the time. */
    val window: Int = 30,
    val on: Boolean = true,
    val date: String? = null,
    val omit: String? = null,
    val zone: String? = null,
    val tone: Int? = null,
    /** Legacy `light` value decoded harmlessly from older JSON; no UI picker or outgoing default. */
    val sunrise: Int? = null,
) {
    init {
        require(hour in 0..23 && minute in 0..59) { "bad time" }
    }

    private fun normalizedWindow(): Int {
        val clamped = window.coerceIn(0, 45)
        return if (clamped in WINDOWS) clamped else WINDOWS.minByOrNull { kotlin.math.abs(it - clamped) } ?: 0
    }

    /** The same alarm, able to ring: NOCTIS refuses a whole list when a one-time alarm's date is over. */
    fun movedOn(now: ZonedDateTime): DeviceAlarm =
        if (on && days.isEmpty() && date != null && next(now) == null) copy(date = null, omit = null) else this

    fun json(): JSONObject {
        val o = jsonOf("id" to id, "time" to String.format(Locale.US, "%02d:%02d", hour, minute),
            "days" to JSONArray(days.sorted().distinct().filter { it in 1..7 }), "window" to normalizedWindow(), "on" to on)
        if (days.isEmpty() && date != null && DATE_KEY_REGEX.matches(date)) {
            o.put("date", date)
            date.toIntOrNull()?.let { o.put("targetDate", it) }
        }
        if (omit != null && DATE_KEY_REGEX.matches(omit)) o.put("omit", omit)
        zone?.takeIf { it.isNotBlank() }?.let { o.put("zone", it) }
        tone?.takeIf { it in ALL_TONES.indices }?.let { o.put("tone", it) }
        return o
    }

    /** Resolves a local date & time in [tz] cleanly across DST gaps and overlaps. */
    private fun resolveZoned(day: LocalDate, tz: ZoneId): ZonedDateTime {
        val ldt = LocalDateTime.of(day, LocalTime.of(hour, minute))
        val offsets = tz.rules.getValidOffsets(ldt)
        return if (offsets.size > 1) {
            ZonedDateTime.ofLocal(ldt, tz, offsets.first())
        } else {
            ZonedDateTime.ofLocal(ldt, tz, null)
        }
    }

    /** Resolves this alarm's time zone, falling back to [defaultZone]. */
    fun resolvedZone(defaultZone: ZoneId): ZoneId =
        zone?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: defaultZone

    /** The `YYYYMMDD` key for the next scheduled occurrence (ignoring [omit]), so the UI can toggle Skip Once. */
    fun nextOccurrenceDateKey(now: ZonedDateTime): String? {
        val nextAt = copy(on = true, omit = null).next(now) ?: return null
        val localDay = nextAt.withZoneSameInstant(resolvedZone(now.zone)).toLocalDate()
        return dateKey(localDay)
    }

    /** True while the next scheduled ring of this alarm is the one being skipped. */
    fun isSkipped(now: ZonedDateTime): Boolean =
        on && omit != null && omit == nextOccurrenceDateKey(now)

    /** Whether NOCTIS can skip this alarm once: one ring at a time, only the very next one, and only a repeating alarm. */
    fun canSkip(among: List<DeviceAlarm>, now: ZonedDateTime): Boolean {
        if (!on || days.isEmpty()) return false
        val at = copy(omit = null).next(now) ?: return false
        val others = among.filter { it.id != id && it.on }
        if (others.any { it.isSkipped(now) }) return false
        val first = nextRing(others, now) ?: return true
        return at.isBefore(first.second)
    }

    /** The next time it rings after [now], null when it is off or skipped. */
    fun next(now: ZonedDateTime): ZonedDateTime? {
        if (!on) return null
        val tz = zone?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: now.zone
        val local = now.withZoneSameInstant(tz)
        val d = date
        if (days.isEmpty() && d != null && DATE_KEY_REGEX.matches(d)) {
            if (omit == d) return null
            val day = runCatching { LocalDate.of(d.take(4).toInt(), d.substring(4, 6).toInt(), d.takeLast(2).toInt()) }.getOrNull() ?: return null
            val at = resolveZoned(day, tz)
            return if (at.isAfter(now)) at else null
        }
        for (ahead in 0..14) {
            val day = local.toLocalDate().plusDays(ahead.toLong())
            val at = resolveZoned(day, tz)
            if (!at.isAfter(now)) continue
            if (omit != null && String.format(Locale.US, "%04d%02d%02d", day.year, day.monthValue, day.dayOfMonth) == omit) continue
            if (days.isEmpty() || day.dayOfWeek.value in days) return at
        }
        return null
    }

    /** "Every day", "Weekdays", "Weekends", "Once", or the days: "Mon, Wed, Fri". */
    val daysText: String get() = when (days) {
        emptyList<Int>() -> "Once"
        listOf(1, 2, 3, 4, 5, 6, 7) -> "Every day"
        listOf(1, 2, 3, 4, 5) -> "Weekdays"
        listOf(6, 7) -> "Weekends"
        else -> days.joinToString(", ") { shortDay(it) }
    }

    val windowText get() = if (window == 0) "Exactly at the time" else "Up to $window min early if NOCTIS hears stirring"

    companion object {
        val TONES = listOf("Chimes", "Birds", "Rain", "Waves")
        val ALL_TONES = listOf(
            "Chimes", "Birds", "Rain", "Waves",
            "First Light", "Porcelain Waltz", "East Window", "Orbit",
            "Daybreak Run", "Terracotta", "Open Road", "River Lanterns", "Amber Courtyard",
        )
        val LIGHTS = listOf(0, 5, 10, 20)
        val WINDOWS = listOf(0, 10, 20, 30, 45)
        private val DATE_KEY_REGEX = Regex("^\\d{8}$")
        const val LIMIT = 8

        fun newId(): String = "a" + (java.util.Random().nextInt(Int.MAX_VALUE - 1) + 1).toString(36)

        fun shortDay(d: Int) = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")[d.coerceIn(1, 7) - 1]
        fun longDay(d: Int): String = DayOfWeek.of(d.coerceIn(1, 7)).getDisplayName(java.time.format.TextStyle.FULL, Locale.getDefault())

        fun dateKey(day: LocalDate): String =
            String.format(Locale.US, "%04d%02d%02d", day.year, day.monthValue, day.dayOfMonth)

        /** Formats a `YYYYMMDD` alarm date key as plain words ("Today", "Tomorrow", or "Mon 14 Dec"). */
        fun friendlyDateKey(key: String, now: ZonedDateTime, zone: ZoneId = now.zone): String {
            if (!DATE_KEY_REGEX.matches(key)) return key
            val day = runCatching {
                LocalDate.of(key.take(4).toInt(), key.substring(4, 6).toInt(), key.takeLast(2).toInt())
            }.getOrNull() ?: return key
            val today = now.withZoneSameInstant(zone).toLocalDate()
            return when (day) {
                today -> "Today"
                today.plusDays(1) -> "Tomorrow"
                else -> day.format(java.time.format.DateTimeFormatter.ofPattern("EEE d MMM", Locale.UK))
            }
        }

        private fun snapWindow(raw: Int): Int {
            val clamped = raw.coerceIn(0, 45)
            return if (clamped in WINDOWS) clamped else WINDOWS.minByOrNull { kotlin.math.abs(it - clamped) } ?: 0
        }

        fun from(j: JSONObject): DeviceAlarm? {
            val parts = j.str("time").split(':')
            val id = j.str("id")
            val h = parts.getOrNull(0)?.toIntOrNull()
            val m = parts.getOrNull(1)?.toIntOrNull()
            if (id.isEmpty() || parts.size != 2 || h == null || m == null || h !in 0..23 || m !in 0..59) return null
            return DeviceAlarm(
                id = id, hour = h, minute = m, days = j.optJSONArray("days").ints().filter { it in 1..7 }.distinct().sorted(),
                window = snapWindow(j.intOrNull("window") ?: 0), on = j.bool("on", true),
                date = j.strOrNull("date")?.takeIf { DATE_KEY_REGEX.matches(it) },
                omit = j.strOrNull("omit")?.takeIf { DATE_KEY_REGEX.matches(it) },
                zone = j.strOrNull("zone")?.trim()?.ifEmpty { null },
                tone = j.intOrNull("tone")?.takeIf { it in ALL_TONES.indices },
                sunrise = j.intOrNull("light")?.takeIf { it in LIGHTS })
        }

        fun list(a: JSONArray?): List<DeviceAlarm> = a.objects().mapNotNull { from(it) }

        /** The alarm that rings next of a list, and when. */
        fun nextRing(alarms: List<DeviceAlarm>, now: ZonedDateTime): Pair<DeviceAlarm, ZonedDateTime>? =
            alarms.mapNotNull { a -> a.next(now)?.let { a to it } }.minByOrNull { it.second }
    }
}
