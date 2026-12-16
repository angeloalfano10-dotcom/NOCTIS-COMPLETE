package tech.offhours.noctis.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale

/** NOCTIS stores alarms, evaluates wake windows and rings independently of the phone.
 *
 *  On the wire (op `alarms`, and `alarms` in NOCTIS's state): `{"id":"a1","time":"06:30","days":[1,2,3,4,5],"window":30,"on":true}`.
 *  Days count from Monday (1) to Sunday (7); no days means once, at the next 06:30. */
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
    /** The `light` value NOCTIS keeps for this alarm. The app doesn't offer it; it is kept as NOCTIS has it. */
    val sunrise: Int? = null,
) {
    init {
        require(hour in 0..23 && minute in 0..59) { "bad time" }
    }

    fun json(): JSONObject {
        val o = jsonOf("id" to id, "time" to String.format(Locale.US, "%02d:%02d", hour, minute),
            "days" to JSONArray(days.sorted().distinct().filter { it in 1..7 }), "window" to window.coerceIn(0, 60), "on" to on)
        tone?.let { o.put("tone", it) }
        sunrise?.let { o.put("light", it) }
        return o
    }

    /** The next time it rings after [now], null when it is off. */
    fun next(now: ZonedDateTime): ZonedDateTime? {
        if (!on) return null
        val tz = zone?.let { runCatching { ZoneId.of(it) }.getOrNull() } ?: now.zone
        val local = now.withZoneSameInstant(tz)
        val d = date
        if (days.isEmpty() && d != null && d.length == 8) {
            val day = runCatching { LocalDate.of(d.take(4).toInt(), d.substring(4, 6).toInt(), d.takeLast(2).toInt()) }.getOrNull() ?: return null
            val at = ZonedDateTime.of(LocalDateTime.of(day, java.time.LocalTime.of(hour, minute)), tz)
            return if (at.isAfter(now)) at else null
        }
        for (ahead in 0..14) {
            val day = local.toLocalDate().plusDays(ahead.toLong())
            val at = ZonedDateTime.of(LocalDateTime.of(day, java.time.LocalTime.of(hour, minute)), tz)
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
        val LIGHTS = listOf(0, 5, 10, 20)
        val WINDOWS = listOf(0, 10, 20, 30, 45)
        const val LIMIT = 8

        fun newId(): String = "a" + (java.util.Random().nextInt(Int.MAX_VALUE - 1) + 1).toString(36)

        fun shortDay(d: Int) = listOf("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")[d.coerceIn(1, 7) - 1]
        fun longDay(d: Int): String = DayOfWeek.of(d.coerceIn(1, 7)).getDisplayName(java.time.format.TextStyle.FULL, Locale.getDefault())

        fun from(j: JSONObject): DeviceAlarm? {
            val parts = j.str("time").split(':')
            val id = j.str("id")
            val h = parts.getOrNull(0)?.toIntOrNull()
            val m = parts.getOrNull(1)?.toIntOrNull()
            if (id.isEmpty() || parts.size != 2 || h == null || m == null || h !in 0..23 || m !in 0..59) return null
            return DeviceAlarm(
                id = id, hour = h, minute = m, days = j.optJSONArray("days").ints().filter { it in 1..7 }.distinct().sorted(),
                window = (j.intOrNull("window") ?: 0).coerceIn(0, 60), on = j.bool("on", true),
                date = j.strOrNull("date"), omit = j.strOrNull("omit"),
                tone = j.intOrNull("tone")?.takeIf { it in TONES.indices }, sunrise = j.intOrNull("light")?.takeIf { it in LIGHTS })
        }

        fun list(a: JSONArray?): List<DeviceAlarm> = a.objects().mapNotNull { from(it) }

        /** The alarm that rings next of a list, and when. */
        fun nextRing(alarms: List<DeviceAlarm>, now: ZonedDateTime): Pair<DeviceAlarm, ZonedDateTime>? =
            alarms.mapNotNull { a -> a.next(now)?.let { a to it } }.minByOrNull { it.second }
    }
}
