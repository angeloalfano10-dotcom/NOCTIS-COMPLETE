package tech.offhours.noctis.data

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Base64
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToInt

// Numeric readings from the bedside microphone, not evidence of sleep or wakefulness.
enum class RoomState { Quiet, Active, Missing }

data class SleepEpoch(
    val start: Long,
    /** Decibels above the clock's room baseline, not a calibrated sound-pressure measurement. */
    val level: Double = 0.0,
    val movements: Int = 0,
) {
    /** Match iOS: only low level AND no short bursts counts as observed quiet. */
    val quiet: Boolean get() = movements == 0 && level < QUIET_DB

    companion object {
        const val SECONDS = 30L
        const val MS = SECONDS * 1000
        const val QUIET_DB = 10.0
        const val MAX_SLOTS = 1920
    }
}

/** Each entry remains tied to its clock time. Never splice across a gap or count a duplicate twice. */
class SleepNight(
    val id: String = UUID.randomUUID().toString(),
    val start: Long,
    val end: Long,
    epochs: List<SleepEpoch>,
    val lightWake: Long? = null,
    val sample: Boolean = false,
) {
    val trackedSeconds = ((end - start) / 1000L).coerceIn(0, SleepEpoch.MAX_SLOTS * SleepEpoch.SECONDS)
    private val slotCount = ((trackedSeconds + SleepEpoch.SECONDS - 1) / SleepEpoch.SECONDS).toInt()
    // Legacy caches can contain out-of-order or duplicate samples. Retain the strongest
    // evidence of activity in a slot, never turn an invalid or absent value into quiet.
    private val samples = arrayOfNulls<SleepEpoch>(slotCount).also { slots ->
        for (e in epochs) {
            if (e.start !in start until end || !e.level.isFinite() || e.level < 0 || e.movements < 0) continue
            val index = ((e.start - start) / SleepEpoch.MS).toInt()
            if (index !in slots.indices) continue
            val prev = slots[index]
            slots[index] = SleepEpoch(start + index * SleepEpoch.MS,
                maxOf(e.level, prev?.level ?: 0.0), maxOf(e.movements, prev?.movements ?: 0))
        }
    }
    val epochs = samples.filterNotNull()
    val states = samples.map { when { it == null -> RoomState.Missing; it.quiet -> RoomState.Quiet; else -> RoomState.Active } }
    private fun slotSeconds(i: Int) = minOf(SleepEpoch.SECONDS, trackedSeconds - i * SleepEpoch.SECONDS)
    private fun seconds(state: RoomState): Long = states.indices.sumOf { if (states[it] == state) slotSeconds(it) else 0L }
    val quietSeconds = seconds(RoomState.Quiet)
    val activeSeconds = seconds(RoomState.Active)
    val observedSeconds = quietSeconds + activeSeconds
    val missingSeconds = trackedSeconds - observedSeconds
    val coveragePercent = if (trackedSeconds == 0L) 0 else (100 * observedSeconds / trackedSeconds).toInt()
    val bursts = this.epochs.sumOf { it.movements.toLong() }
    val hasReadings = observedSeconds >= 10 * 60
    /** A product rule for comparisons, not a confidence score or medical threshold. */
    val comparable = observedSeconds >= 30 * 60 && coveragePercent >= 80

    val longestQuietSeconds: Long = run {
        var streak = 0L
        var longest = 0L
        for (i in states.indices) {
            streak = if (states[i] == RoomState.Quiet) streak + slotSeconds(i) else 0L
            longest = maxOf(longest, streak)
        }
        longest
    }

    data class Run(val state: RoomState, val start: Long, val end: Long)
    val runs: List<Run> by lazy {
        val result = ArrayList<Run>()
        for ((i, state) in states.withIndex()) {
            val from = start + i * SleepEpoch.MS
            val to = from + slotSeconds(i) * 1000
            val previous = result.lastOrNull()
            if (previous?.state == state) result[result.lastIndex] = previous.copy(end = to)
            else result.add(Run(state, from, to))
        }
        result
    }

    /** The day the night belongs to: the morning it ended. */
    fun wakeDay(zone: ZoneId = ZoneId.systemDefault()): LocalDate = Instant.ofEpochMilli(end).atZone(zone).toLocalDate()

    /** "Last night", "Friday night", "Monday 7 December". */
    fun title(now: ZonedDateTime): String {
        val morning = wakeDay(now.zone)
        val days = java.time.temporal.ChronoUnit.DAYS.between(morning, now.toLocalDate())
        val evening = morning.minusDays(1)
        val weekday = evening.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, Locale.getDefault())
        return when {
            days <= 0 -> "Last night"
            days < 7 -> "$weekday night"
            else -> "$weekday ${evening.dayOfMonth} ${evening.month.getDisplayName(java.time.format.TextStyle.FULL, Locale.getDefault())}"
        }
    }

    fun json(): JSONObject = jsonOf(
        "id" to id, "start" to start, "end" to end,
        "epochs" to epochs.toJson { JSONArray().put((it.start - start) / 1000).put((it.level * 10).roundToInt() / 10.0).put(it.movements) },
        "lightWake" to lightWake, "sample" to (if (sample) true else null))

    companion object {
        fun from(j: JSONObject): SleepNight? = try {
            val start = j.getLong("start")
            val epochs = j.getJSONArray("epochs").let { a ->
                (0 until a.length()).map { val e = a.getJSONArray(it); SleepEpoch(start + e.getLong(0) * 1000, e.getDouble(1), e.getInt(2)) }
            }
            SleepNight(j.getString("id"), start, j.getLong("end"), epochs, if (j.has("lightWake") && !j.isNull("lightWake")) j.getLong("lightWake") else null, j.bool("sample"))
        } catch (e: Exception) { null }

        /** One night from NOCTIS's report: one byte per 30 seconds, upper nibble the level in 2 dB steps, lower nibble the
         *  bursts, FF a missing reading. Null when the report isn't the one asked for. */
        fun decode(reply: JSONObject, id: String, startSeconds: Long): SleepNight? {
            if (reply.optDouble("start", -1.0) != startSeconds.toDouble()) return null
            val text = reply.opt("data") as? String ?: return null
            if (text.length > SleepEpoch.MAX_SLOTS * 4 / 3) return null
            val bytes = try { Base64.getDecoder().decode(text) } catch (e: Exception) { return null }
            if (bytes.size > SleepEpoch.MAX_SLOTS) return null
            val startMs = startSeconds * 1000
            val epochs = bytes.withIndex().mapNotNull { (i, b) ->
                val v = b.toInt() and 0xFF
                if (v == 255) null else SleepEpoch(startMs + i * SleepEpoch.MS, (v shr 4) * 2.0, v and 15)
            }
            val end = startMs + bytes.size * SleepEpoch.MS
            val wake = reply.doubleOrNull("wake")?.takeIf { it > 0 }?.let { (it * 1000).toLong() }
            return SleepNight(id, startMs, end, epochs, wake?.takeIf { it in startMs..end })
        }
    }
}

object SleepTrend {
    fun averageQuiet(nights: List<SleepNight>): Long? {
        val usable = nights.filter { it.comparable }
        return if (usable.isEmpty()) null else usable.sumOf { it.quietSeconds } / usable.size
    }
}

/** Never round a short sound burst or a single missing slot up to a whole minute. */
fun roomDuration(seconds: Long): String {
    val remainder = seconds % 60
    return when {
        remainder == 0L -> sleepDuration(seconds)
        seconds < 60 -> "$seconds s"
        else -> sleepDuration(seconds - remainder) + " $remainder s"
    }
}

/** "7 h 25 min", "45 min". */
fun sleepDuration(seconds: Long): String {
    val total = (seconds / 60.0).roundToInt()
    val h = total / 60
    val m = total % 60
    return when { h == 0 -> "$m min"; m == 0 -> "$h h"; else -> "$h h $m min" }
}

/** "7 h 04 min": minutes always two digits, so an average reads the same width every week. */
fun sleepDurationPadded(seconds: Long): String {
    val total = (seconds / 60.0).roundToInt()
    return if (total / 60 == 0) "${total % 60} min" else String.format(Locale.US, "%d h %02d min", total / 60, total % 60)
}

/** Invented nights, for the preview (Look around with sample data) and for tests. */
object SampleSleep {
    private class SplitMix64(var state: Long) {
        fun next(): Long {
            state += -0x61c8864680b583ebL
            var z = state
            z = (z xor (z ushr 30)) * -0x40a7b892e31b1a47L
            z = (z xor (z ushr 27)) * -0x6b2fb644ecceee15L
            return z xor (z ushr 31)
        }
        fun unit(): Double = (next() ushr 11).toDouble() / (1L shl 53).toDouble()
    }

    /** A sample room from 23:20 to 06:48 with short bursts, background noise and a quieter stretch. */
    fun night(endingOn: LocalDate, zone: ZoneId = ZoneId.systemDefault(), seed: Long = 7, shiftMinutes: Int = 0): SleepNight {
        val rng = SplitMix64(seed)
        val morning = endingOn.atStartOfDay(zone).toInstant().toEpochMilli()
        val start = morning - 40 * 60_000L + shiftMinutes * 60_000L
        val end = morning + (6 * 3600 + 48 * 60) * 1000L
        val count = ((end - start) / SleepEpoch.MS).toInt()
        val epochs = ArrayList<SleepEpoch>()
        for (i in 0 until count) {
            val t = start + i * SleepEpoch.MS
            val minute = i / 2.0
            var level = 2 + rng.unit() * 3
            var moves = 0
            if (minute < 18) moves = (rng.unit() * 4).toInt() + 1
            else {
                if (rng.unit() < 0.04) moves = 1
            }
            if (minute > 150 && minute < 205 && rng.unit() < 0.7) level += 8
            if (kotlin.math.abs(minute - 262) < 4) moves = 3
            if (minute > 444) moves = 2
            epochs.add(SleepEpoch(t, (level * 10).roundToInt() / 10.0, moves))
        }
        return SleepNight(String.format(Locale.US, "00000000-0000-0000-0000-%012x", seed), start, end, epochs.filter { it.start < end }, end, true)
    }

    fun week(endingOn: LocalDate, zone: ZoneId = ZoneId.systemDefault()): List<SleepNight> =
        (0 until 7).map { back -> night(endingOn.minusDays(back.toLong()), zone, 7L + back, listOf(0, 25, -15, 40, 10, -30, 55)[back]) }
}
