package tech.offhours.noctis

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import org.junit.After
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import tech.offhours.noctis.data.*
import tech.offhours.noctis.preview.*
import java.time.ZoneId

/** The real model, run on in-memory stand-ins for the phone's storage and for NOCTIS. */
@OptIn(ExperimentalCoroutinesApi::class)
class ModelTest {
    // advanceUntilIdle ignores background work, so the model gets a scope of its own on the test clock, cancelled after each test.
    private val scopes = mutableListOf<CoroutineScope>()
    private fun TestScope.appScope(): CoroutineScope = CoroutineScope(StandardTestDispatcher(testScheduler) + SupervisorJob()).also { scopes += it }
    @After fun cleanup() { scopes.forEach { it.cancel() } }

    private val zone = ZoneId.of("UTC")
    private val noon = java.time.ZonedDateTime.of(2026, 12, 14, 21, 30, 0, 0, zone).toInstant().toEpochMilli()

    @Test fun theSampleOwnerLandsOnlineWithAlarmsEventsAndAForecast() = runTest {
        val scope = appScope()
        val m = Sample.model(scope, { noon }, zone)
        m.start(); advanceUntilIdle()
        val ui = m.ui.value
        assertTrue(ui.loaded); assertEquals(Gate.Main, ui.gate); assertTrue(ui.linked)
        assertEquals(Reach.Online, ui.reach)
        assertEquals(2, ui.alarms?.size)
        assertNotNull(ui.events); assertEquals(WeatherState.Ready, ui.weather)
        assertNotNull(ui.nextAlarm(m.clockNow()))
        assertEquals(7, ui.nights.size)
    }

    @Test fun alarmsGoToNoctisAndComeBack() = runTest {
        val scope = appScope()
        val m = Sample.model(scope, { noon }, zone)
        m.start(); advanceUntilIdle()
        val added = m.ui.value.alarms!! + DeviceAlarm("a9", 7, 15, listOf(1, 2, 3), 20, true, tone = 1)
        var ok = false
        scope.launch { ok = m.saveAlarms(added) }
        advanceUntilIdle()
        assertTrue(ok); assertEquals(3, m.ui.value.alarms!!.size)
    }

    @Test fun aNightIsStartedOnNoctisAndReadBackInTheMorning() = runTest {
        val scope = appScope()
        val m = Sample.model(scope, { noon }, zone, nights = false)
        m.start(); advanceUntilIdle()
        scope.launch { m.startSleep() }; advanceUntilIdle()
        assertEquals(SleepState.Tracking, m.ui.value.sleep.state)
        scope.launch { m.wakeUp() }; advanceUntilIdle()
        val s = m.ui.value.sleep
        assertEquals(SleepState.Morning, s.state)
        assertNotNull(s.finished); assertTrue(s.finished!!.hasReadings)
        m.closeMorning()
        assertEquals(SleepState.Idle, m.ui.value.sleep.state)
    }

    @Test fun aRecoveredUnlinkedNightShowsAnErrorAndStaysAvailable() = runTest {
        val nights = MemoryNightStore().apply { saveCurrent(SleepNight(start = noon, end = noon, epochs = emptyList())) }
        val m = AppModel(appScope(), SampleAccount, MemoryLocalStore(LocalData(guest = true, onboarded = true)),
            MemorySecretStore(), nights, SampleWeather, SampleProvider({ noon }, zone), { noon }, { zone })
        m.start(); advanceUntilIdle()
        m.wakeUp()
        assertEquals(SleepState.Tracking, m.ui.value.sleep.state)
        assertNotNull(m.ui.value.sleep.syncError)
        assertFalse(m.ui.value.sleep.syncing)
        assertNotNull(nights.loadCurrent())
        assertNull(m.ui.value.sleep.finished)
    }

    @Test fun aMissingReportCanBeRetriedAndDuplicateFinishesAreIgnored() = runTest {
        val scope = appScope()
        val delegate = SampleBridge({ noon }, zone)
        var finishes = 0
        val fake = object : BridgeApi by delegate {
            override suspend fun night(op: String, startSeconds: Long?): JSONObject {
                if (op == "finish") {
                    finishes++
                    kotlinx.coroutines.delay(100)
                    if (finishes == 1) return JSONObject().put("start", startSeconds)
                }
                return delegate.night(op, startSeconds)
            }
        }
        val provider = object : BridgeProvider by SampleProvider({ noon }, zone) {
            override fun bridge(link: Link): BridgeApi = fake
        }
        val local = LocalData(guest = true, onboarded = true, sharingAllowedAt = noon)
        val m = AppModel(scope, SampleAccount, MemoryLocalStore(local), MemorySecretStore(Sample.link),
            MemoryNightStore(), SampleWeather, provider, { noon }, { zone })
        m.start(); advanceUntilIdle()
        m.startSleep()
        repeat(2) { scope.launch { m.wakeUp() } }
        advanceUntilIdle()
        assertEquals(1, finishes)
        assertNotNull(m.ui.value.sleep.syncError)
        assertEquals(SleepState.Tracking, m.ui.value.sleep.state)
        assertNull(m.ui.value.sleep.finished)
        assertTrue(m.ui.value.nights.isEmpty())
        m.wakeUp()
        assertEquals(2, finishes)
        assertEquals(SleepState.Morning, m.ui.value.sleep.state)
        assertEquals(1, m.ui.value.nights.size)
        assertNull(m.ui.value.sleep.syncError)
    }

    @Test fun peopleAreCleanedAndKept() = runTest {
        val scope = appScope()
        val m = Sample.model(scope, { noon }, zone)
        m.start(); advanceUntilIdle()
        assertTrue(m.saveContacts(listOf(Contact(" Maya ", "maya@example.com"), Contact("maya", "other@example.com"), Contact("Bad", "nope"))))
        advanceUntilIdle()
        assertEquals(listOf("Maya"), m.ui.value.local.contacts.map { it.name })
    }

    // ---------------------------------------------------------------- a phone with nothing linked, and a NOCTIS that doesn't answer

    @Test fun aNewPhoneShowsWelcomeThenSetupThenMain() = runTest {
        val scope = appScope()
        val m = AppModel(scope, SampleAccount, MemoryLocalStore(), MemorySecretStore(), MemoryNightStore(), SampleWeather, SampleProvider({ noon }, zone), { noon }, { zone })
        m.start(); advanceUntilIdle()
        assertEquals(Gate.Welcome, m.ui.value.gate)
        m.continueAsGuest(); advanceUntilIdle()
        assertEquals(Gate.Setup, m.ui.value.gate)
        m.finishSetup(); advanceUntilIdle()
        assertEquals(Gate.Main, m.ui.value.gate)
        assertEquals(Reach.Unlinked, m.ui.value.reach)
        assertTrue(m.ui.value.eyesAsleep)
    }

    @Test fun nothingIsSentUntilTheOwnerAgrees() = runTest {
        val scope = appScope()
        val m = AppModel(scope, SampleAccount, MemoryLocalStore(LocalData(guest = true, onboarded = true)), MemorySecretStore(), MemoryNightStore(), SampleWeather,
            SampleProvider({ noon }, zone), { noon }, { zone })
        m.start(); advanceUntilIdle()
        assertFalse(m.ui.value.sharingAllowed)
        m.pair("481293"); advanceUntilIdle()
        assertFalse("no code is tried before the owner agrees", m.ui.value.linked)
        m.allowSharing(); advanceUntilIdle()
        assertTrue(m.ui.value.sharingAllowed)
        m.pair("481293"); advanceUntilIdle()
        assertTrue(m.ui.value.linked)
    }

    @Test fun takingTheAgreementBackUnlinksAndForgets() = runTest {
        val scope = appScope()
        val m = Sample.model(scope, { noon }, zone)
        m.start(); advanceUntilIdle()
        scope.launch { m.withdrawSharing() }; advanceUntilIdle()
        assertFalse(m.ui.value.sharingAllowed); assertFalse(m.ui.value.linked)
    }

    @Test fun settingsChosenOfflineWaitForNoctis() = runTest {
        val scope = appScope()
        val m = Sample.model(scope, { noon }, zone)
        m.start(); advanceUntilIdle()
        assertTrue(m.saveAi(m.ui.value.local.ai.copy(nickname = "Sammy")))
        advanceUntilIdle()
        assertEquals("Sammy", m.ui.value.local.ai.nickname)
        assertFalse(m.ui.value.hasPendingChanges)
    }

    /** The service answers, the clock doesn't; and a phone that may not change settings must still get its alarms through. */
    private class Stubbed(private val inner: BridgeApi) : BridgeApi by inner {
        var silent = false
        var refuseSettings = false
        var sentAlarms: List<DeviceAlarm>? = null
        override suspend fun hello(who: Person?) = if (silent) RemoteState(boardOffline = true) else inner.hello(who)
        override suspend fun helloFresh(who: Person?) = hello(who)
        override suspend fun settings(settings: AiSettings) =
            if (refuseSettings) throw BridgeError.Refused("Owner access required.") else inner.settings(settings)
        override suspend fun alarms(list: List<DeviceAlarm>, revision: Int?): RemoteState { sentAlarms = list; return inner.alarms(list, revision) }
    }

    private fun TestScope.stubbed(local: LocalData, set: Stubbed.() -> Unit): Pair<AppModel, Stubbed> {
        val bridge = Stubbed(SampleBridge({ noon }, zone)).apply(set)
        val provider = object : BridgeProvider {
            override suspend fun pair(code: String) = Sample.link
            override fun bridge(link: Link): BridgeApi = bridge
        }
        val m = AppModel(appScope(), SampleAccount, MemoryLocalStore(local), MemorySecretStore(Sample.link), MemoryNightStore(),
            SampleWeather, provider, { noon }, { zone })
        m.start(); advanceUntilIdle()
        return m to bridge
    }

    @Test fun aSilentClockIsNotShownAsOnline() = runTest {
        val (m, _) = stubbed(LocalData(guest = true, onboarded = true, sharingAllowedAt = noon)) { silent = true }
        val ui = m.ui.value
        assertTrue(ui.clockSilent); assertTrue(ui.eyesAsleep); assertFalse(ui.canStartSleep)
        var ok = true
        val job = launch { ok = m.saveAlarms(listOf(DeviceAlarm("a1", 7, 0, emptyList(), 0, true))) }
        testScheduler.runCurrent()
        assertFalse(ok); assertEquals(Say.NO_ANSWER, m.ui.value.toast)
        job.cancel()
    }

    @Test fun aRefusedSettingDoesNotHoldBackAQueuedAlarm() = runTest {
        val alarm = DeviceAlarm("a1", 7, 0, emptyList(), 0, true)
        val (m, bridge) = stubbed(LocalData(guest = true, onboarded = true, sharingAllowedAt = noon, aiRevision = 2,
            pendingAlarms = listOf(alarm), pendingAlarmsBaseRevision = 1)) { refuseSettings = true }
        assertEquals(listOf(alarm), bridge.sentAlarms)
        assertNull(m.ui.value.local.pendingAlarms)
        assertFalse(m.ui.value.hasPendingChanges)
    }
}
