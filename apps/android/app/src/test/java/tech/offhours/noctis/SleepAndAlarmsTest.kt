package tech.offhours.noctis

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import tech.offhours.noctis.data.*
import tech.offhours.noctis.ui.Words
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Base64

class SleepAndAlarmsTest {
    private val utc = ZoneId.of("UTC")
    private fun night(minutes: Int, startMs: Long = 0, shape: (Int) -> SleepEpoch) =
        (0 until minutes * 2).map { i -> shape(i).copy(start = startMs + i * SleepEpoch.MS) }

    @Test fun aStillRoomRemainsQuietWithoutInferringCycles() {
        val n = SleepNight(start = 0, end = 8 * 3_600_000L, epochs = night(480) { SleepEpoch(0, 3.0) })
        assertEquals(8 * 3600L, n.quietSeconds)
        assertEquals(n.quietSeconds, n.longestQuietSeconds)
        assertEquals(0L, n.activeSeconds)
        assertEquals(100, n.coveragePercent)
        assertTrue(n.comparable)
        assertEquals(RoomState.Quiet, n.runs.single().state)
    }

    @Test fun noisyIsObservedAndMissingIsNotQuiet() {
        val n = SleepNight(start = 0, end = 3_600_000, epochs = night(60) { SleepEpoch(0, 10.0, 0) })
        assertTrue(n.hasReadings); assertTrue(n.comparable)
        assertEquals(3600L, n.activeSeconds); assertEquals(0L, n.quietSeconds)
        assertEquals(0L, SleepTrend.averageQuiet(listOf(n)))
        val empty = SleepNight(start = 0, end = 3_600_000, epochs = emptyList())
        assertFalse(empty.hasReadings); assertEquals(3600L, empty.missingSeconds)
        assertEquals(0L, empty.quietSeconds); assertEquals(0, empty.coveragePercent)
        assertNull(SleepTrend.averageQuiet(listOf(empty)))
    }

    @Test fun aMissingSlotSplitsQuietAndNoisyDuplicatesWin() {
        val samples = listOf(SleepEpoch(0), SleepEpoch(0), SleepEpoch(60_000),
            SleepEpoch(90_000, 1.0, 2), SleepEpoch(90_000), SleepEpoch(120_000, 10.0),
            SleepEpoch(150_000), SleepEpoch(-30_000), SleepEpoch(300_000))
        val n = SleepNight(start = 0, end = 167_000, epochs = samples)
        assertEquals(5, n.epochs.size)
        assertEquals(77L, n.quietSeconds); assertEquals(30L, n.longestQuietSeconds)
        assertEquals(60L, n.activeSeconds); assertEquals(30L, n.missingSeconds)
        assertEquals(82, n.coveragePercent); assertEquals(2L, n.bursts)
        assertEquals(167_000L, n.runs.last().end)
        assertEquals(n.trackedSeconds, n.quietSeconds + n.activeSeconds + n.missingSeconds)
        assertEquals("30 s", roomDuration(n.missingSeconds))
    }

    @Test fun compareOnlyThirtyObservedMinutesAndAtLeastEightyPercentCoverage() {
        fun make(total: Int, have: Int) = SleepNight(start = 0, end = total * 60_000L, epochs = night(have) { SleepEpoch(0) })
        assertFalse(make(60, 9).hasReadings)
        assertTrue(make(60, 10).hasReadings)
        assertFalse(make(29, 29).comparable)
        assertTrue(make(30, 30).comparable)
        assertFalse(make(50, 39).comparable)
        assertTrue(make(50, 40).comparable)
        assertEquals(40 * 60L, SleepTrend.averageQuiet(listOf(make(50, 40), make(50, 39))))
    }

    @Test fun cachedNightsRecomputeFromObservedSlots() {
        val n = SampleSleep.night(LocalDate.of(2026, 12, 13), utc)
        assertTrue(n.hasReadings)
        assertTrue(n.quietSeconds > 5 * 3600)
        n.runs.zipWithNext().forEach { (a, b) -> assertEquals(a.end, b.start); assertNotEquals(a.state, b.state) }
        val text = n.json().toString()
        assertFalse(text.contains("\"stages\""))
        assertTrue(text.length < 60_000)
        val back = SleepNight.from(JSONObject(text))!!
        assertEquals(n.states, back.states)
        assertEquals(n.quietSeconds, back.quietSeconds)
    }

    @Test fun malformedReportsCannotBecomeSuccessfulEmptyNights() {
        val start = 1234L
        val reply = JSONObject().put("start", start)
        assertNull(SleepNight.decode(reply, "x", start))
        assertNull(SleepNight.decode(reply.put("data", "???"), "x", start))
        assertNull(SleepNight.decode(reply.put("data", Base64.getEncoder().encodeToString(ByteArray(1921))), "x", start))
        assertNull(SleepNight.decode(reply.put("data", "AA=="), "x", start + 1))
        val slots = ByteArray(1920) { 0xFF.toByte() }
        val blank = SleepNight.decode(reply.put("data", Base64.getEncoder().encodeToString(slots)), "x", start)!!
        assertEquals(16 * 3600L, blank.missingSeconds)
        assertFalse(blank.hasReadings)
    }

    @Test fun theBoardsBytesBecomeSlicesAndGapsAreDropped() {
        // upper nibble: level in 2 dB steps, lower: bursts, FF: missing
        val bytes = byteArrayOf(0x32, 0x00, 0xFF.toByte(), 0x51)
        val reply = JSONObject().put("data", Base64.getEncoder().encodeToString(bytes)).put("start", 1_000_000).put("wake", 1_000_000 + 60)
        val n = SleepNight.decode(reply, "x", 1_000_000)!!
        assertEquals(3, n.epochs.size)
        assertEquals(listOf(RoomState.Active, RoomState.Quiet, RoomState.Missing, RoomState.Active), n.states)
        assertEquals(75, n.coveragePercent); assertEquals(30L, n.quietSeconds)
        assertEquals(30L, n.missingSeconds); assertEquals(60L, n.activeSeconds)
        assertEquals(6.0, n.epochs[0].level, 0.0); assertEquals(2, n.epochs[0].movements)
        assertEquals(10.0, n.epochs[2].level, 0.0); assertEquals(1, n.epochs[2].movements)
        assertEquals("the missing slice leaves a gap, not a quiet one", 1_000_000_000L + 3 * SleepEpoch.MS, n.epochs[2].start)
        assertEquals(1_000_000_000L + 4 * SleepEpoch.MS, n.end)
    }

    // ---------------------------------------------------------------- alarms

    private fun at(y: Int, mo: Int, d: Int, h: Int, mi: Int) = ZonedDateTime.of(y, mo, d, h, mi, 0, 0, utc)

    @Test fun weekdayAlarmsSkipTheWeekend() {
        val a = DeviceAlarm("a1", 6, 30, listOf(1, 2, 3, 4, 5), 30, true)
        val friEvening = at(2026, 12, 11, 22, 0)       // Friday 11 Dec 2026
        assertEquals(at(2026, 12, 14, 6, 30), a.next(friEvening))
        assertEquals(at(2026, 12, 11, 6, 30), a.next(at(2026, 12, 10, 23, 0)))
    }

    @Test fun anAlarmThatIsOffNeverRings() = assertNull(DeviceAlarm("a1", 6, 30, on = false).next(at(2026, 12, 11, 22, 0)))

    @Test fun theNextOfSeveral() {
        val list = listOf(DeviceAlarm("a1", 6, 30, listOf(1, 2, 3, 4, 5)), DeviceAlarm("a2", 9, 0, listOf(6, 7), 0))
        val (alarm, time) = DeviceAlarm.nextRing(list, at(2026, 12, 11, 22, 0))!!       // Friday night: Saturday 09:00 comes first
        assertEquals("a2", alarm.id); assertEquals(at(2026, 12, 12, 9, 0), time)
    }

    @Test fun onTheWire() {
        val j = DeviceAlarm("a1", 6, 5, listOf(5, 1, 1, 9), 30, true, tone = 2).json()
        assertEquals("06:05", j.getString("time"))
        assertEquals(listOf(1, 5), (0 until j.getJSONArray("days").length()).map { j.getJSONArray("days").getInt(it) })
        assertEquals(30, j.getInt("window")); assertEquals(2, j.getInt("tone")); assertTrue(j.getBoolean("on"))
        val back = DeviceAlarm.from(j)!!
        assertEquals(6, back.hour); assertEquals(5, back.minute); assertEquals(listOf(1, 5), back.days)
    }

    @Test fun clockOnlyToneIsNeverReplacedByATimeEdit() {
        for (id in listOf(null, 12)) {
            val raw = DeviceAlarm("a1", 6, 30).json()
            if (id != null) raw.put("tone", id)
            val a = DeviceAlarm.from(raw)!!.copy(minute = 45)
            assertEquals(id, a.tone)                       // a melody chosen on NOCTIS is sent back unchanged
            assertEquals(id != null, a.json().has("tone"))
            assertEquals("06:45", a.json().getString("time"))
            assertEquals(0, a.copy(tone = 0).json().getInt("tone"))
        }
    }

    @Test fun aPastOneTimeAlarmMovesOnSoNoctisTakesIt() {
        val now = java.time.ZonedDateTime.of(2027, 1, 10, 9, 0, 0, 0, java.time.ZoneId.of("Europe/Nicosia"))
        val rang = DeviceAlarm("a1", 8, 0, emptyList(), date = "20270110")
        assertNull(rang.movedOn(now).date)
        assertEquals("20270111", rang.copy(date = "20270111").movedOn(now).date)
        assertEquals("20270110", rang.copy(on = false).movedOn(now).date)
    }

    @Test fun aBusyClockNeverDropsAQueuedAlarm() {
        for (busy in listOf("NOCTIS hasn't confirmed. Check its screen and refresh before trying again.", "NOCTIS is syncing. Try again in a moment."))
            assertTrue(tech.offhours.noctis.data.BridgeError.answered(busy).temporary)
        fun refused(t: String) = tech.offhours.noctis.data.BridgeError.answered(t) as tech.offhours.noctis.data.BridgeError.Refused
        assertFalse(refused("Close the screen on NOCTIS or dismiss the ringing alarm before saving.").dropsAlarmList)
        assertFalse(refused("Check the clock and time zone on NOCTIS.").dropsAlarmList)
        assertTrue(refused("NOCTIS could not validate or store these alarms.").dropsAlarmList)
    }

    @Test fun noAlarmsInTheStateMeansNoctisCantTakeThem() {
        assertNull(RemoteState.from(JSONObject("""{"board":"NOCTIS"}""")).alarms)
        assertNotNull(RemoteState.from(JSONObject("""{"board":"NOCTIS","alarms":[]}""")).alarms)
    }

    @Test fun nextUpcomingRecurringAlarmCanSkipAndUndo() {
        val now = at(2026, 12, 13, 21, 0)              // Sunday 13 Dec 2026 evening
        val monday = DeviceAlarm("a1", 6, 30, listOf(1, 2, 3, 4, 5))
        val weekend = DeviceAlarm("a2", 9, 0, listOf(6, 7))
        val once = DeviceAlarm("a3", 6, 0, emptyList())
        assertEquals("20261214", monday.nextOccurrenceDateKey(now))
        assertEquals("Tomorrow", DeviceAlarm.friendlyDateKey("20261214", now))
        assertTrue(monday.canSkip(listOf(monday, weekend), now))
        assertFalse(weekend.canSkip(listOf(monday, weekend), now))
        assertFalse(once.canSkip(listOf(once, monday), now))
        assertFalse(monday.canSkip(listOf(once, monday), now))

        val skippedMonday = monday.copy(omit = "20261214")
        assertTrue(skippedMonday.isSkipped(now))
        assertEquals(at(2026, 12, 15, 6, 30), skippedMonday.next(now))
        assertFalse(weekend.canSkip(listOf(skippedMonday, weekend), now))
    }

    @Test fun nightDisplayParsesZeroThroughThreeIncludingRedDim() {
        for (mode in 0..3) {
            assertEquals(mode, RemoteState.from(JSONObject("""{"board":"NOCTIS","display":$mode}""")).display)
        }
        assertNull(RemoteState.from(JSONObject("""{"board":"NOCTIS","display":4}""")).display)
        assertNull(RemoteState.from(JSONObject("""{"board":"NOCTIS"}""")).display)
    }

    @Test fun timesRead() {
        assertEquals("6:30 AM", Words.clock(6, 30, false)); assertEquals("18:05", Words.clock(18, 5, true))
        assertEquals("12:00 AM", Words.clock(0, 0, false))
        assertEquals("7 h 25 min", sleepDuration(7 * 3600 + 25 * 60L)); assertEquals("45 min", sleepDuration(45 * 60L))
    }
}

class WireBudgetTest {
    @Test fun unitsAreHowPythonWritesJson() {
        assertEquals(3, WireBudget.units("abc")); assertEquals(6, WireBudget.units("é")); assertEquals(24, WireBudget.units("γεια"))
        assertEquals(12, WireBudget.units("🌙")); assertEquals(9, WireBudget.units("a\"b\\c\n")); assertEquals(6, WireBudget.units("\u0001")); assertEquals(0, WireBudget.units(""))
    }
    @Test fun everydayContentFits() {
        val ai = AiSettings(nickname = "Angelo", about = "I like quiet mornings. ".repeat(21))
        val people = (1..12).map { Contact("Person $it", "person$it@example.com") }
        assertTrue(WireBudget.fits(ai, people)); assertTrue(WireBudget.used(ai, people) < WireBudget.LIMIT)
    }
    @Test fun fiveHundredLettersOfGreekDoNot() {
        assertFalse(WireBudget.fits(AiSettings(nickname = "Άγγελος", about = "α".repeat(500)), emptyList()))
        assertTrue(WireBudget.fits(AiSettings(nickname = "Άγγελος", about = "α".repeat(300)), emptyList()))
    }
}
