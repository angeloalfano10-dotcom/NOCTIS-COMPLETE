package tech.offhours.noctis

import android.app.Activity
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import tech.offhours.noctis.data.*
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.atomic.AtomicBoolean

enum class Reach { Unlinked, Checking, Online, Offline }
enum class Gate { Welcome, Setup, Main }
enum class WeatherState { Loading, Ready, NoPlace, Unavailable }
enum class SleepState { Idle, Tracking, Morning }

sealed interface Pairing { data object Idle : Pairing; data object Working : Pairing; data class Failed(val text: String) : Pairing }
sealed interface DeleteOutcome { data object Done : DeleteOutcome; data class Failed(val text: String) : DeleteOutcome }

/** What the owner is told after a change. */
object Say {
    const val SETTINGS_SAVED = "Saved. NOCTIS uses it from the next conversation"
    const val SAVED_ON_PHONE = "Saved on this phone"
    const val SAVED_FOR_LATER = "Saved. It reaches NOCTIS when it’s back online"
    const val PEOPLE_UPDATED = "People updated"
    const val UNLINKED = "NOCTIS unlinked"
    const val UNLINKED_HERE = "Unlinked on this phone"
    const val LINKED = "NOCTIS linked"
    const val FORGOTTEN = "NOCTIS forgot this phone. Link it again."
    const val SHARING_OFF = "Sharing turned off. NOCTIS is unlinked"
    const val SHARING_OFF_KEPT = "Sharing turned off. NOCTIS couldn’t be reached, so it still has what you told it"
    const val AGREE_FIRST = "Agree to sharing first, then enter the code."
    const val ALARMS_SET = "Alarms set on NOCTIS"
    const val NO_ANSWER = "NOCTIS didn’t answer. Check it’s plugged in and on Wi-Fi. Saved alarms still ring on the device."
    const val ALARMS_NOT_YET = "This NOCTIS can’t take alarms from the phone yet. Set them on its face or by voice."
    const val PREVIEW = "Sample data. Nothing is sent or saved."
}

/** The night on this phone: nothing running, NOCTIS tracking, or the morning report showing. */
data class SleepUi(
    val state: SleepState = SleepState.Idle,
    /** UTC milliseconds the night began on NOCTIS. */
    val started: Long? = null,
    val syncing: Boolean = false,
    val syncError: String? = null,
    val finished: SleepNight? = null,
    val finishedTooShort: Boolean = false,
    val lightWake: Long? = null,
)

data class Ui(
    val loaded: Boolean = false,
    val person: Person? = null,
    val local: LocalData = LocalData(),
    val link: Link? = null,
    val remote: RemoteState? = null,
    val reach: Reach = Reach.Unlinked,
    val reachNote: String? = null,
    val refreshing: Boolean = false,
    val morning: Morning? = null,
    val weather: WeatherState = WeatherState.Loading,
    val events: List<CalendarEvent>? = null,
    val pairing: Pairing = Pairing.Idle,
    val unlinking: Boolean = false,
    val deleting: Boolean = false,
    val toast: String? = null,
    val toastCount: Int = 0,
    val alarmsConfirmedAt: Long? = null,
    val savingAlarms: Boolean = false,
    val nights: List<SleepNight> = emptyList(),
    val sleep: SleepUi = SleepUi(),
    val signInReady: Boolean = false,
    val preview: Boolean = false,
    /** Edits NOCTIS's service said no to from this phone. They stay here and aren't promised to arrive later. */
    val refusedAi: Int? = null,
    val refusedContacts: Int? = null,
) {
    /** Signed-out users return to [Gate.Welcome] without clearing their device [link] or [LocalData.onboarded] flag,
     *  so signing back in resumes straight to [Gate.Main] without re-pairing. */
    val gate get() = when { person == null && !local.guest -> Gate.Welcome; local.onboarded -> Gate.Main; else -> Gate.Setup }
    val linked get() = link != null
    val name get() = local.ai.nickname.trim().ifEmpty { person?.firstName ?: "" }
    val boardName get() = link?.board?.trim().orEmpty().ifEmpty { "NOCTIS" }
    val hasPendingChanges get() = linked && ((local.aiPending && local.aiRevision != refusedAi) ||
        (local.contactsPending && local.contactsRevision != refusedContacts) || local.pendingAlarms != null)
    /** The service answers but the clock itself doesn't: linked and "online" says nothing about NOCTIS then. */
    val clockSilent get() = linked && reach == Reach.Online && remote?.boardOffline == true
    val sharingAllowed get() = local.sharingAllowedAt != null
    val alarms get() = remote?.alarms
    val eyesAsleep get() = reach == Reach.Offline || reach == Reach.Unlinked || clockSilent
    val latestNight get() = nights.firstOrNull()

    /** The alarm on NOCTIS that rings next, and when. */
    fun nextAlarm(at: ZonedDateTime) = alarms?.let { DeviceAlarm.nextRing(it, at) }
    val canStartSleep get() = remote?.bedside == true && remote.boardOffline != true
}

/** Everything the screens show and do. The slow work (talking to NOCTIS, the forecast) happens in jobs the model owns, never in a
 *  screen: leaving a screen can't cancel it and strand the app on "Checking". */
class AppModel(
    private val scope: CoroutineScope,
    val account: AccountService,
    private val store: LocalStore,
    private val secrets: SecretStore,
    private val nightStore: NightStore,
    private val weatherService: WeatherService,
    private val bridges: BridgeProvider,
    private val now: () -> Long = System::currentTimeMillis,
    private val zone: () -> ZoneId = { ZoneId.systemDefault() },
    private val toastMs: Long = 2600,
    private val refreshIntervalMs: Long = 15_000,
    val preview: Boolean = false,
) {
    private val _ui = MutableStateFlow(Ui(preview = preview))
    val ui: StateFlow<Ui> = _ui
    private val cur get() = _ui.value
    private fun upd(f: Ui.() -> Ui) = _ui.update { it.f() }

    fun clockNow(): ZonedDateTime = Instant.ofEpochMilli(now()).atZone(zone())

    private var refreshJob: Job? = null
    private var refreshAgain = false
    private var lastRefresh: Long? = null
    private var pairJob: Job? = null
    private var toastJob: Job? = null
    private var contactRunning = false
    private var contactAgain: Mode? = null
    private var pendingToast: String? = null
    private val saver = Channel<LocalData>(Channel.CONFLATED)
    private val started = AtomicBoolean(false)

    private enum class Mode { Flush, Full }

    // ---------------------------------------------------------------- starting

    /** Loads what the phone keeps, then looks at NOCTIS and the weather. Safe to call more than once. */
    fun start() {
        if (!started.compareAndSet(false, true)) return
        scope.launch {
            val local = store.load()
            val link = secrets.loadLink()
            val nights = nightStore.loadNights().sortedByDescending { it.start }
            val person = account.current()
            upd { copy(local = local, link = link, person = person, nights = nights, signInReady = account.configured,
                reach = if (link == null) Reach.Unlinked else Reach.Checking, loaded = true) }
            person?.let { defaultNickname(it) }
            recoverNight()
            launch { for (d in saver) store.save(d) }
            refresh(force = true)
            if (person != null) account.reload()?.let { fresh -> upd { copy(person = fresh) } }
        }
    }

    private fun mutate(f: LocalData.() -> LocalData) {
        val next = cur.local.f()
        if (next == cur.local) return
        upd { copy(local = next) }
        saver.trySend(next)
    }

    // ---------------------------------------------------------------- toasts

    fun say(text: String) {
        toastJob?.cancel()
        upd { copy(toast = text, toastCount = toastCount + 1) }
        toastJob = scope.launch { delay(toastMs); upd { copy(toast = null) } }
    }

    fun dismissToast() { toastJob?.cancel(); upd { copy(toast = null) } }

    // ---------------------------------------------------------------- the account

    fun signedIn(p: Person) {
        upd { copy(person = p) }
        mutate { copy(guest = false) }
        defaultNickname(p)
        refresh(force = true)
    }

    /** What NOCTIS calls the owner starts as their first name. That is a default, not a change to send. */
    private fun defaultNickname(p: Person) {
        if (cur.local.ai.nickname.isBlank()) mutate { copy(ai = ai.copy(nickname = p.firstName)) }
    }

    suspend fun signInWithGoogle(activity: Activity): Person = account.google(activity).also { signedIn(it) }
    suspend fun signIn(email: String, password: String): Person = account.signIn(email, password).also { signedIn(it) }
    suspend fun createAccount(name: String, email: String, password: String): Person = account.create(name, email, password).also { signedIn(it) }
    fun continueAsGuest() = mutate { copy(guest = true) }
    suspend fun reloadPerson() { account.reload()?.let { fresh -> upd { copy(person = fresh) } } }

    suspend fun rename(newName: String) {
        account.rename(newName)
        reloadPerson()
    }

    suspend fun signOut() {
        account.signOut()
        upd { copy(person = null) }
        mutate { copy(guest = false) }
    }

    /** Deletes everything safely: deletes the account FIRST so a recent-login requirement never leaves an erased device
     *  with an intact account, then asks NOCTIS to forget this phone, then clears the phone. */
    suspend fun deleteEverything(): DeleteOutcome {
        if (cur.deleting) return DeleteOutcome.Failed("")
        upd { copy(deleting = true) }
        try {
            if (cur.person != null) {                              // 1. the account (verifies recent sign-in before wipe)
                try { account.delete() } catch (e: CancellationException) { throw e } catch (e: Exception) {
                    return DeleteOutcome.Failed(Account.explain(e))
                }
            }
            val l = cur.link
            if (l != null) {                                       // 2. NOCTIS forgets this phone and what it was told
                refreshJob?.cancel()
                val bridge = bridges.bridge(l)
                if (eraseAtNoctis(bridge) != Erased.Wiped) runCatching { bridge.unlink() }
                clearLink()
            }
            wipePhone()                                            // 3. this phone
            return DeleteOutcome.Done
        } finally {
            upd { copy(deleting = false) }
        }
    }

    private suspend fun wipePhone() {
        refreshJob?.cancel(); pairJob?.cancel(); toastJob?.cancel()
        store.clear(); secrets.clearLink(); nightStore.clear()
        upd { Ui(loaded = true, signInReady = account.configured, preview = preview) }
        lastRefresh = null; pendingToast = null
    }

    // ---------------------------------------------------------------- sharing with NOCTIS's services

    /** The owner agreed. Nothing is sent to NOCTIS before this. */
    fun allowSharing() { if (cur.local.sharingAllowedAt == null) mutate { copy(sharingAllowedAt = now()) } }

    /** The owner took the agreement back: NOCTIS is asked to forget what this phone told it, then unlinked. Everything on this
     *  phone stays; linking again asks again. Gives back whether NOCTIS could be asked to forget. */
    suspend fun withdrawSharing(): Boolean {
        if (cur.unlinking) return false
        upd { copy(unlinking = true) }
        var forgot = true
        cur.link?.let { l ->
            refreshJob?.cancel()
            val bridge = bridges.bridge(l)
            val erased = eraseAtNoctis(bridge)
            forgot = erased != Erased.NotReached
            mutate { copy(pendingErase = !forgot) }
            if (erased != Erased.Wiped) runCatching { bridge.unlink() }
            clearLink()
        }
        mutate { copy(sharingAllowedAt = null) }
        upd { copy(unlinking = false) }
        say(if (forgot) Say.SHARING_OFF else Say.SHARING_OFF_KEPT)
        return forgot
    }

    private enum class Erased { Wiped, Cleared, NotReached }

    /** Always attempts `forget()` over the relay regardless of stale cached [Reach.Offline]. A service that doesn't know
     *  `forget` yet gets the older requests instead (Cleared). Gives up after a few seconds (NotReached). */
    private suspend fun eraseAtNoctis(bridge: BridgeApi): Erased {
        val wiped = withTimeoutOrNull(15_000) { try { bridge.forget(); true } catch (e: BridgeError) { false } }
        if (wiped == true) return Erased.Wiped
        return if (clearAtNoctis(bridge)) Erased.Cleared else Erased.NotReached
    }

    private suspend fun clearAtNoctis(bridge: BridgeApi): Boolean {
        val ai = cur.local.ai.copy(nickname = "", about = "")
        val calendarLinked = cur.remote?.calendar?.linked == true
        val gmailLinked = cur.remote?.gmail?.linked == true
        val nobody = Person("", "", "", false, false)
        return withTimeoutOrNull(15_000) {
            suspend fun <T> ok(f: suspend () -> T) = try { f(); true } catch (e: BridgeError) { false }
            val named = ok { bridge.hello(nobody) }
            val told = ok { bridge.settings(ai) }
            val listed = ok { bridge.contacts(emptyList()) }
            val calendar = if (calendarLinked) ok { bridge.disconnect(Toolkit.Calendar) } else true
            val gmail = if (gmailLinked) ok { bridge.disconnect(Toolkit.Gmail) } else true
            named && told && listed && calendar && gmail
        } ?: false
    }

    // ---------------------------------------------------------------- linking NOCTIS

    /** Links with the six-digit code. The work runs here, not in the screen, so it finishes whatever the screen does. */
    fun pair(code: String) {
        if (cur.pairing == Pairing.Working) return
        if (!cur.sharingAllowed) { upd { copy(pairing = Pairing.Failed(Say.AGREE_FIRST)) }; return }
        upd { copy(pairing = Pairing.Working, reachNote = null) }
        pairJob = scope.launch {
            try {
                val new = bridges.pair(code)
                secrets.saveLink(new)
                upd { copy(link = new, remote = null, events = null) }
                // Settings the owner already chose on this phone go to NOCTIS. A phone that never had any takes NOCTIS's.
                mutate { copy(aiRevision = if (aiRevision > 0) aiRevision + 1 else aiRevision,
                    contactsRevision = if (contactsRevision > 0) contactsRevision + 1 else contactsRevision) }
                upd { copy(reach = Reach.Checking, pairing = Pairing.Idle) }
                say(Say.LINKED)
                launch { contact(Mode.Full) }
            } catch (e: CancellationException) {
                upd { copy(pairing = Pairing.Idle) }
                throw e
            } catch (e: BridgeError) {
                upd { copy(pairing = Pairing.Failed(e.text)) }
            } catch (e: Exception) {
                upd { copy(pairing = Pairing.Failed("Couldn’t save the link on this phone. Try again.")) }
            }
        }
    }

    fun dismissPairingError() { if (cur.pairing is Pairing.Failed) upd { copy(pairing = Pairing.Idle) } }

    /** Unlinks NOCTIS. NOCTIS is told if it answers within a few seconds; this phone forgets it either way. */
    suspend fun unlink() {
        val l = cur.link ?: return
        if (cur.unlinking) return
        upd { copy(unlinking = true) }
        refreshJob?.cancel()
        val confirmed = try { bridges.bridge(l).unlink(); true } catch (e: BridgeError) { false }
        clearLink()
        upd { copy(unlinking = false) }
        say(if (confirmed) Say.UNLINKED else Say.UNLINKED_HERE)
    }

    private fun clearLink() {
        if (refreshJob?.isActive == true) { refreshJob?.cancel(); refreshAgain = true }
        secrets.clearLink()
        upd { copy(link = null, remote = null, events = null, reach = Reach.Unlinked, reachNote = null) }
        mutate { copy(aiRevision = aiSentRevision, contactsRevision = contactsSentRevision, pendingAlarms = null, pendingAlarmsBaseRevision = null) }   // nothing waits for a NOCTIS that isn't linked
    }

    private fun forget() {
        clearLink()
        upd { copy(reachNote = Say.FORGOTTEN) }
    }

    // ---------------------------------------------------------------- looking at NOCTIS and the weather

    /** Asks NOCTIS for its state and the next week of events, and the forecast. Many calls become one, and a call that comes while
     *  one is running runs once more after it. Calls close together are skipped unless [force]. */
    fun refresh(force: Boolean = false) {
        if (!cur.loaded) return
        if (refreshJob?.isActive == true) { if (force) refreshAgain = true; return }
        val last = lastRefresh
        if (!force && last != null && now() - last < refreshIntervalMs) return
        lastRefresh = now()
        refreshJob = scope.launch {
            val forecast = launch { loadWeather() }
            contact(Mode.Full)
            forecast.join()
            if (refreshAgain) { refreshAgain = false; scope.launch { refresh(force = true) } }
        }
    }

    fun appBecameActive() = refresh()

    /** The phone's connection came back: try again at once if NOCTIS was out of reach. */
    fun connectionChanged(online: Boolean) {
        if (!online || !cur.loaded) return
        if (cur.reach == Reach.Offline || cur.hasPendingChanges || cur.weather == WeatherState.Unavailable) refresh(force = true)
    }

    private suspend fun contact(mode: Mode) {
        if (cur.link == null) return
        if (contactRunning) { contactAgain = maxOf(contactAgain ?: Mode.Flush, mode); return }
        contactRunning = true
        upd { copy(refreshing = true) }
        try {
            var next: Mode? = mode
            while (next != null && cur.link != null) {
                contactAgain = null
                contactOnce(next)
                next = contactAgain
            }
        } finally {
            contactRunning = false
            upd { copy(refreshing = false) }
        }
    }

    private suspend fun contactOnce(mode: Mode) {
        val start = cur.link ?: return
        val bridge = bridges.bridge(start)
        fun same() = cur.link?.channel == start.channel

        if (mode == Mode.Full) {
            if (cur.reach != Reach.Online) upd { copy(reach = Reach.Checking) }
            try {
                val state = bridge.helloFresh(cur.person)
                if (!same()) return
                adopt(state)
                upd { copy(reach = Reach.Online, reachNote = null) }
            } catch (e: CancellationException) {
                if (same() && cur.reach == Reach.Checking) upd { copy(reach = Reach.Offline) }
                throw e
            } catch (e: BridgeError) {
                if (!same()) return
                if (e == BridgeError.Forgotten) forget() else upd { copy(reach = Reach.Offline, reachNote = e.text) }
                finishToast()
                return
            }
        }

        try {
            sendPending(bridge, start.channel)
            if (!same()) return
            if (cur.reach != Reach.Online) upd { copy(reach = Reach.Online, reachNote = null) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: BridgeError) {
            if (!same()) return
            if (e == BridgeError.Forgotten) { forget(); return }
            if (e.temporary) upd { copy(reach = Reach.Offline, reachNote = e.text) } else { say(e.text); pendingToast = null }
        }
        finishToast()

        if (mode == Mode.Full) loadEvents(bridge, start.channel)
    }

    /** Says what the last save came to: done, or kept for when NOCTIS can be reached. */
    private fun finishToast() {
        val text = pendingToast ?: return
        pendingToast = null
        say(if (cur.hasPendingChanges) Say.SAVED_FOR_LATER else text)
    }

    /** Sends settings and people that changed while NOCTIS couldn't be reached. An edit made while one is on its way stays pending
     *  (its revision is newer) and goes next. */
    private suspend fun sendPending(bridge: BridgeApi, channel: String) {
        var rounds = 0
        while (rounds < 5 && cur.link?.channel == channel) {
            rounds++
            val local = cur.local
            if (local.aiPending && local.aiRevision != cur.refusedAi) {
                val state = try { bridge.settings(local.ai) } catch (e: BridgeError) {
                    if (e !is BridgeError.Refused) throw e
                    upd { copy(refusedAi = local.aiRevision) }; say(e.text); pendingToast = null; continue
                }
                if (cur.link?.channel != channel) return
                mutate { copy(aiSentRevision = local.aiRevision) }
                adopt(state)
            } else if (local.contactsPending && local.contactsRevision != cur.refusedContacts) {
                val state = try { bridge.contacts(local.contacts) } catch (e: BridgeError) {
                    if (e !is BridgeError.Refused) throw e
                    upd { copy(refusedContacts = local.contactsRevision) }; say(e.text); pendingToast = null; continue
                }
                if (cur.link?.channel != channel) return
                mutate { copy(contactsSentRevision = local.contactsRevision) }
                adopt(state)
            } else if (local.pendingAlarms != null) {
                val queued = local.pendingAlarms
                val baseRevision = local.pendingAlarmsBaseRevision
                val state = try {
                    bridge.alarms(queued, baseRevision)
                } catch (e: BridgeError) {
                    if (e is BridgeError.Refused && e.dropsAlarmList) {
                        mutate { copy(pendingAlarms = null, pendingAlarmsBaseRevision = null) }
                        if (isRevisionConflict(e)) {
                            throw BridgeError.Refused("Queued alarm changes conflicted with edits on NOCTIS and were cleared. Review your alarms.")
                        }
                    }
                    throw e
                }
                if (cur.link?.channel != channel) return
                if (!state.boardOffline) {
                    mutate { copy(pendingAlarms = null, pendingAlarmsBaseRevision = null) }
                    adopt(state)
                } else return
            } else return
        }
    }

    private fun isRevisionConflict(error: BridgeError): Boolean {
        if (error !is BridgeError.Refused) return false
        val lower = error.text.lowercase()
        return "revision" in lower || "stale" in lower || "conflict" in lower || "refresh" in lower
    }

    /** Takes NOCTIS's state. Settings changed by voice ("be calmer") come back to the app this way, unless the owner has changes
     *  of their own still on their way. */
    private fun adopt(fresh: RemoteState) {
        // A silent clock sends no alarms: keep showing the last ones it did send.
        val before = cur.remote
        val state = if (fresh.boardOffline && fresh.alarms == null && before?.alarms != null)
            fresh.copy(alarms = before.alarms, revision = before.revision, bedside = before.bedside) else fresh
        upd { copy(remote = state, alarmsConfirmedAt = if (state.bedside && !state.boardOffline) now() else alarmsConfirmedAt) }
        mutate {
            var next = this
            if (!aiPending && state.settings != null) {
                var s = state.settings
                val mine = ai.nickname
                if (s.nickname.isBlank()) {
                    s = s.copy(nickname = mine)
                    if (mine.isNotBlank()) next = next.copy(ai = s, aiRevision = aiRevision + 1)   // NOCTIS doesn't know their name yet: tell it
                }
                next = next.copy(ai = s)
            }
            if (!contactsPending) next = next.copy(contacts = state.contacts)
            next
        }
        cur.link?.let { l ->
            if (state.board.isNotBlank() && l.board != state.board) {
                val renamed = l.copy(board = state.board)
                runCatching { secrets.saveLink(renamed) }
                upd { copy(link = renamed) }
            }
        }
        if (!state.calendar.linked) upd { copy(events = null) }
        receiveBoardNight(state)
    }

    private suspend fun loadEvents(bridge: BridgeApi, channel: String) {
        if (cur.remote?.calendar?.linked != true) { upd { copy(events = null) }; return }
        try {
            val list = bridge.events(7)
            if (cur.link?.channel == channel) upd { copy(events = list) }
        } catch (e: BridgeError) { /* keep the last list */ }
    }

    // ---------------------------------------------------------------- the assistant and its people

    fun fits(ai: AiSettings) = WireBudget.fits(ai, cur.local.contacts)
    fun fits(contacts: List<Contact>) = WireBudget.fits(cur.local.ai, contacts)

    /** Keeps the settings on the phone and sends them to NOCTIS when it can be reached. False, with nothing changed, when it is
     *  more than NOCTIS can keep. */
    fun saveAi(ai: AiSettings, confirm: String? = Say.SETTINGS_SAVED): Boolean {
        if (!fits(ai)) { say(WireBudget.TOO_MUCH); return false }
        mutate { copy(ai = ai, aiRevision = aiRevision + 1) }
        saved(confirm)
        return true
    }

    fun saveContacts(list: List<Contact>): Boolean {
        val cleaned = Contact.cleaned(list)
        if (!WireBudget.fits(cur.local.ai, cleaned)) { say(WireBudget.TOO_MUCH); return false }
        mutate { copy(contacts = cleaned, contactsRevision = contactsRevision + 1) }
        saved(Say.PEOPLE_UPDATED)
        return true
    }

    private fun saved(confirm: String?) {
        if (!cur.linked) { if (confirm != null) say(Say.SAVED_ON_PHONE); return }
        pendingToast = confirm
        scope.launch { contact(Mode.Flush) }
    }

    // ---------------------------------------------------------------- Google Calendar and Gmail

    /** The sign-in link for Google, to open in a browser tab. Null when NOCTIS says it is connected already. */
    suspend fun connectionLink(toolkit: Toolkit): String? {
        val l = cur.link ?: throw BridgeError.NotLinked
        return when (val r = bridges.bridge(l).connect(toolkit)) {
            is ConnectResult.Link -> r.url
            is ConnectResult.Connected -> { adopt(r.state); null }
        }
    }

    suspend fun disconnect(toolkit: Toolkit) {
        val l = cur.link ?: throw BridgeError.NotLinked
        adopt(bridges.bridge(l).disconnect(toolkit))
        if (toolkit == Toolkit.Calendar) upd { copy(events = null) }
    }

    // ---------------------------------------------------------------- alarms on NOCTIS

    /** Sends the whole list of alarms to NOCTIS, which keeps and rings them. They are never kept only on the phone: an alarm that
     *  didn't reach NOCTIS wouldn't ring, so a failure says so and changes nothing. */
    suspend fun saveAlarms(list: List<DeviceAlarm>): Boolean {
        val l = cur.link ?: run { say(BridgeError.NotLinked.text); return false }
        // A clock that isn't answering sends no alarms at all, which is not the same as one too old to take them.
        if (cur.alarms == null) { say(if (cur.remote?.boardOffline == true) Say.NO_ANSWER else Say.ALARMS_NOT_YET); return false }
        if (cur.savingAlarms || list.size > DeviceAlarm.LIMIT) return false
        upd { copy(savingAlarms = true) }
        val baseRevision = cur.remote?.revision
        try {
            val state = bridges.bridge(l).alarms(list, baseRevision)
            if (cur.link?.channel != l.channel) return false
            mutate { copy(pendingAlarms = null, pendingAlarmsBaseRevision = null) }
            adopt(state)
            say(Say.ALARMS_SET)
            return true
        } catch (e: BridgeError) {
            if (e == BridgeError.Forgotten) forget()
            else {
                if (e.temporary || cur.reach == Reach.Offline) mutate { copy(pendingAlarms = list, pendingAlarmsBaseRevision = baseRevision) }
                // A list kept for later must say so: it will change the alarms when NOCTIS answers.
                say(if (e.temporary) "${e.text} ${Say.SAVED_FOR_LATER}" else e.text)
                val msg = e.text.lowercase()
                if ("refresh" in msg || "validate" in msg || "syncing" in msg || "confirm" in msg) {
                    refresh(force = true)
                }
            }
            return false
        } finally {
            upd { copy(savingAlarms = false) }
        }
    }

    suspend fun wakeNow(alarmId: String): Boolean {
        val l = cur.link ?: return false
        return try {
            bridges.bridge(l).wake(alarmId)
            true
        } catch (e: BridgeError) { false }
    }

    suspend fun control(args: JSONObject): Boolean {
        val l = cur.link ?: return false
        return try {
            val state = bridges.bridge(l).control(args)
            if (cur.link?.channel == l.channel) adopt(state)
            true
        } catch (e: BridgeError) {
            if (e == BridgeError.Forgotten) forget() else say(e.text)
            false
        }
    }

    suspend fun sendAgenda(events: List<CalendarEvent>, on: Boolean): Boolean {
        val l = cur.link ?: return false
        return try {
            val state = bridges.bridge(l).agenda(events, on, zone().id)
            if (cur.link?.channel == l.channel) adopt(state)
            true
        } catch (e: BridgeError) { false }
    }

    // ---------------------------------------------------------------- sleep (NOCTIS listens, the phone shows)

    private fun saveProgress(night: SleepNight?) = runCatching { nightStore.saveCurrent(night) }

    /** A night that was being tracked when the app was closed is picked up again. */
    private fun recoverNight() {
        val night = nightStore.loadCurrent() ?: return
        if (night.epochs.isEmpty()) {
            upd { copy(sleep = SleepUi(SleepState.Tracking, started = night.start)) }
        } else {
            nightStore.saveCurrent(null)
        }
    }

    /** "Start sleep": NOCTIS starts its night and tells the phone when. */
    suspend fun startSleep() {
        val s = cur.sleep
        if (s.state != SleepState.Idle || s.syncing) return
        val l = cur.link ?: return
        upd { copy(sleep = sleep.copy(syncing = true, syncError = null)) }
        try {
            val reply = bridges.bridge(l).night("start")
            val stamp = reply.optLong("start", 0)
            if (stamp <= 0) throw BridgeError.Unreadable
            val begin = stamp * 1000
            saveProgress(SleepNight(start = begin, end = begin, epochs = emptyList()))
            upd { copy(sleep = SleepUi(SleepState.Tracking, started = begin)) }
        } catch (e: BridgeError) {
            upd { copy(sleep = sleep.copy(syncing = false, syncError = "Start wasn’t confirmed. Check NOCTIS and try again to resume.")) }
        }
    }

    /** "I'm up": fetches the night from NOCTIS and keeps it. */
    suspend fun wakeUp() {
        val s = cur.sleep
        val began = s.started
        if (s.state != SleepState.Tracking || s.syncing) return
        val l = cur.link
        if (l == null || began == null) {
            upd { copy(sleep = sleep.copy(syncError = "This phone isn’t linked. End the night on NOCTIS, then reconnect to collect the report.")) }
            return
        }
        upd { copy(sleep = sleep.copy(syncing = true, syncError = null)) }
        try {
            val reply = bridges.bridge(l).night("finish", began / 1000)
            if (cur.sleep.started != began || cur.sleep.state != SleepState.Tracking) return
            if (cur.link?.channel != l.channel) throw BridgeError.NotLinked
            val night = SleepNight.decode(reply, java.util.UUID.randomUUID().toString(), began / 1000) ?: throw BridgeError.Unreadable
            mutate { copy(nightReceipt = receipt(l, began)) }
            val tooShort = !night.hasReadings
            if (!tooShort) addNight(night)
            saveProgress(null)
            upd { copy(sleep = SleepUi(SleepState.Morning, finished = night, finishedTooShort = tooShort, lightWake = night.lightWake)) }
        } catch (e: BridgeError) {
            if (cur.sleep.started == began && cur.sleep.state == SleepState.Tracking) {
                upd { copy(sleep = sleep.copy(syncing = false, syncError = "No report yet. Check the clock and connection, then retry.")) }
            }
        } finally {
            if (cur.sleep.started == began && cur.sleep.syncing) upd { copy(sleep = sleep.copy(syncing = false)) }
        }
    }

    private fun receipt(l: Link, startMs: Long) = l.channel.takeLast(12) + ":" + startMs / 1000

    /** Leaves the morning summary. */
    fun closeMorning() {
        if (cur.sleep.state != SleepState.Morning) return
        upd { copy(sleep = SleepUi()) }
    }

    /** Gives up on the night without a report (NOCTIS keeps its numbers until the next night starts). */
    fun leaveReport() {
        if (cur.sleep.syncing) return
        // Remember this night, or the next look at NOCTIS would open it again.
        val l = cur.link
        val began = cur.sleep.started
        if (l != null && began != null) mutate { copy(nightReceipt = receipt(l, began)) }
        saveProgress(null)
        upd { copy(sleep = SleepUi()) }
    }

    /** Opens the morning summary for a night that is already kept. */
    fun showMorning(night: SleepNight) {
        if (cur.sleep.state != SleepState.Idle) return
        upd { copy(sleep = SleepUi(SleepState.Morning, finished = night)) }
    }

    /** A night started or finished on NOCTIS itself shows up here at the next look. Opening the phone never ends a night. */
    private fun receiveBoardNight(remote: RemoteState) {
        val s = cur.sleep
        val l = cur.link ?: return
        val begin = remote.night?.times(1000) ?: return
        if (s.syncing || s.state == SleepState.Morning) return
        if (s.state == SleepState.Idle) {
            if (cur.local.nightReceipt == receipt(l, begin) || cur.nights.any { it.start == begin }) return
            saveProgress(SleepNight(start = begin, end = begin, epochs = emptyList()))
            upd { copy(sleep = SleepUi(SleepState.Tracking, started = begin)) }
        }
        if (!remote.tracking && cur.sleep.started == begin) scope.launch { wakeUp() }
    }

    private fun addNight(night: SleepNight) {
        if (cur.preview) return
        val next = (listOf(night) + cur.nights.filter { it.id != night.id }).sortedByDescending { it.start }.take(KEEP_NIGHTS)
        upd { copy(nights = next) }
        runCatching { nightStore.saveNights(next) }
    }

    fun deleteNight(id: String) {
        val next = cur.nights.filter { it.id != id }
        upd { copy(nights = next) }
        if (!cur.preview) runCatching { nightStore.saveNights(next) }
    }

    /** Forgets every night (the owner asked). */
    fun eraseNights() {
        upd { copy(nights = emptyList(), sleep = SleepUi()) }
        nightStore.clear()
    }

    // ---------------------------------------------------------------- weather

    private suspend fun loadWeather() {
        val hadForecast = cur.morning != null
        if (!hadForecast) upd { copy(weather = WeatherState.Loading) }
        var place = cur.local.place
        if (place == null) {
            val guess = try { weatherService.guess(zone().id) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
            if (guess != null) mutate { if (this.place == null) copy(place = guess) else this }
            place = cur.local.place
        }
        val p = place ?: run { upd { copy(morning = null, weather = WeatherState.NoPlace) }; return }
        try {
            val m = weatherService.tomorrow(p)
            if (cur.local.place != p) return                      // another place was chosen meanwhile
            upd { copy(morning = m, weather = WeatherState.Ready) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (cur.local.place != p) return
            upd { copy(weather = if (hadForecast) WeatherState.Ready else WeatherState.Unavailable) }
        }
    }

    fun setPlace(p: Place) {
        mutate { copy(place = p) }
        upd { copy(morning = null, weather = WeatherState.Loading) }
        say("Weather for ${p.name}")
        scope.launch { loadWeather() }
    }

    suspend fun searchPlaces(q: String): List<Place> = weatherService.search(q)

    // ---------------------------------------------------------------- setup

    fun finishSetup() = mutate { copy(onboarded = true) }

    companion object { const val KEEP_NIGHTS = 90 }
}
