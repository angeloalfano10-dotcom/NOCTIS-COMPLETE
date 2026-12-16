package tech.offhours.noctis.ui

import tech.offhours.noctis.data.CalendarEvent
import tech.offhours.noctis.data.Morning
import java.time.LocalDate
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Words and times the screens share. */
object Words {
    fun greeting(at: ZonedDateTime): String = when (at.hour) {
        in 5..11 -> "Good morning"
        in 12..17 -> "Good afternoon"
        in 18..21 -> "Good evening"
        else -> "Good night"
    }

    /** "It’s 21:14. Good evening.", like the site's hero line. */
    fun nowLine(at: ZonedDateTime): String {
        val part = when (at.hour) { in 5..11 -> "Good morning."; in 12..17 -> "Good afternoon."; in 18..21 -> "Good evening."; else -> "Time to wind down." }
        return "It’s " + String.format(Locale.US, "%02d:%02d", at.hour, at.minute) + ". " + part
    }

    /** "2026-12-13", the day after [at]: how calendar events say which day they are on. */
    fun tomorrowKey(at: ZonedDateTime): String = at.toLocalDate().plusDays(1).toString()

    /** The first thing tomorrow: a timed event before an all-day one. */
    fun firstEvent(day: String, events: List<CalendarEvent>): CalendarEvent? =
        events.firstOrNull { it.date == day && !it.allDay } ?: events.firstOrNull { it.date == day }

    /** "Today", "Tomorrow", or "Mon 14 Dec", for an event's date (as "YYYY-MM-DD"). */
    fun dayLabel(key: String, at: ZonedDateTime): String {
        val today = at.toLocalDate()
        val d = runCatching { LocalDate.parse(key) }.getOrNull() ?: return key
        return when (d) { today -> "Today"; today.plusDays(1) -> "Tomorrow"; else -> d.format(DateTimeFormatter.ofPattern("EEE d MMM", Locale.UK)) }
    }

    fun degrees(n: Int) = "$n°"

    /** The line under the forecast: "High 18°, low 11°, 40% chance of rain". */
    fun weatherDetail(m: Morning) = "High ${degrees(m.high)}, low ${degrees(m.low)}" + if (m.rainChance >= 20) ", ${m.rainChance}% chance of rain" else ""

    fun clock(h: Int, min: Int, is24: Boolean): String =
        if (is24) String.format(Locale.US, "%02d:%02d", h, min)
        else String.format(Locale.US, "%d:%02d %s", if (h % 12 == 0) 12 else h % 12, min, if (h < 12) "AM" else "PM")

    fun time(ms: Long, zone: java.time.ZoneId, is24: Boolean): String {
        val z = java.time.Instant.ofEpochMilli(ms).atZone(zone)
        return clock(z.hour, z.minute, is24)
    }

    /** "Just now", "2 min ago" under an hour; after that the clock time. */
    fun ago(ms: Long, now: Long, is24: Boolean, zone: java.time.ZoneId): String {
        val s = (now - ms) / 1000
        return when { s < 60 -> "just now"; s < 3600 -> "${s / 60} min ago"; else -> "at " + time(ms, zone, is24) }
    }
}

/** Things to say to NOCTIS, shown on Tonight and in the NOCTIS tab. */
object TrySaying {
    val all = listOf(
        "Add dinner with Sam on Saturday at eight.", "Move my dentist to Friday at ten.", "Tell Maya I’m running ten minutes late.",
        "Wake me at 6:30 on weekdays.", "What’s first tomorrow?", "Talk to me more calmly.")
}
