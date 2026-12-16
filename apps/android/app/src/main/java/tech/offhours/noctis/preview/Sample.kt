package tech.offhours.noctis.preview

import android.app.Activity
import kotlinx.coroutines.CoroutineScope
import org.json.JSONObject
import tech.offhours.noctis.AppModel
import tech.offhours.noctis.data.*
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Base64

/** "Look around with sample data": the whole app on invented people (Sam, Maya, Dad), with nothing sent and nothing saved. App
 *  Review uses it too, because a reviewer has no NOCTIS in hand. It runs the real model against these stand-ins. */
object Sample {
    val link = Link("0123456789abcdef0123456789abcdef", ByteArray(32) { it.toByte() }, "NOCTIS", System.currentTimeMillis() - 3 * 86_400_000L)

    fun model(scope: CoroutineScope, now: () -> Long = System::currentTimeMillis, zone: ZoneId = ZoneId.systemDefault(),
              nights: Boolean = true): AppModel {
        val local = LocalData(
            guest = true, onboarded = true, ai = AiSettings("Sam", "Warm", "Emily", "brief", "I like quiet mornings and strong tea."),
            contacts = listOf(Contact("Maya", "maya@example.com"), Contact("Dad", "dad@example.com")),
            place = Place("Limassol", "Limassol, Cyprus", 34.68, 33.04), sharingAllowedAt = now())
        val today = Instant.ofEpochMilli(now()).atZone(zone).toLocalDate()
        return AppModel(scope, SampleAccount, MemoryLocalStore(local), MemorySecretStore(link),
            MemoryNightStore(if (nights) SampleSleep.week(today, zone) else emptyList()),
            SampleWeather, SampleProvider(now, zone), now, { zone }, preview = true)
    }

    fun state(now: Long, zone: ZoneId): RemoteState {
        val z = Instant.ofEpochMilli(now).atZone(zone)
        return RemoteState(
            board = "NOCTIS", assistant = true, calendar = Conn(true, true, "sam@example.com"), gmail = Conn(true, true, "sam@example.com"),
            settings = AiSettings("Sam", "Warm", "Emily", "brief", "I like quiet mornings and strong tea."),
            contacts = listOf(Contact("Maya", "maya@example.com"), Contact("Dad", "dad@example.com")),
            notes = listOf(Note("Maya", "Running ten minutes late", "11 Dec 18:40"), Note("Dad", "Sunday lunch?", "9 Dec 12:05")),
            now = String.format("%04d-%02d-%02d %02d:%02d", z.year, z.monthValue, z.dayOfMonth, z.hour, z.minute),
            alarms = listOf(DeviceAlarm("a1", 6, 45, listOf(1, 2, 3, 4, 5), 30, true, tone = 0),
                DeviceAlarm("a2", 9, 0, listOf(6, 7), 0, false, tone = 1)),
            revision = 1, bedside = true)
    }
}

object SampleAccount : AccountService {
    override val configured = true
    override fun current(): Person? = null
    override suspend fun google(activity: Activity): Person = throw Cancelled()
    override suspend fun signIn(email: String, password: String): Person = throw Cancelled()
    override suspend fun create(name: String, email: String, password: String): Person = throw Cancelled()
    override suspend fun resetPassword(email: String) {}
    override suspend fun sendVerification() {}
    override suspend fun reload(): Person? = null
    override suspend fun rename(name: String) {}
    override suspend fun signOut() {}
    override suspend fun delete() {}
}

object SampleWeather : WeatherService {
    override suspend fun search(q: String) = listOf(Place("Limassol", "Limassol, Cyprus", 34.68, 33.04), Place("London", "England, United Kingdom", 51.5, -0.12))
        .filter { q.isBlank() || it.name.contains(q.trim(), ignoreCase = true) }
    override suspend fun guess(zoneId: String): Place? = null
    override suspend fun tomorrow(p: Place) = Morning(p.name, 14, "Partly cloudy", 18, 11, 20)
}

class MemoryLocalStore(private var data: LocalData = LocalData()) : LocalStore {
    override suspend fun load() = data
    override suspend fun save(data: LocalData) { this.data = data }
    override suspend fun clear() { data = LocalData() }
}

class MemorySecretStore(private var link: Link? = null) : SecretStore {
    override fun loadLink() = link
    override fun saveLink(link: Link) { this.link = link }
    override fun clearLink() { link = null }
}

class SampleProvider(private val now: () -> Long, private val zone: ZoneId) : BridgeProvider {
    private val bridge = SampleBridge(now, zone)
    override suspend fun pair(code: String): Link = Sample.link
    override fun bridge(link: Link): BridgeApi = bridge
}

/** A NOCTIS that lives in memory. */
class SampleBridge(private val now: () -> Long, private val zone: ZoneId) : BridgeApi {
    private var state = Sample.state(now(), zone)

    override suspend fun hello(who: Person?) = state.copy(now = Sample.state(now(), zone).now)
    override suspend fun settings(settings: AiSettings) = state.copy(settings = settings).also { state = it }
    override suspend fun contacts(list: List<Contact>) = state.copy(contacts = Contact.cleaned(list)).also { state = it }
    override suspend fun connect(toolkit: Toolkit): ConnectResult = ConnectResult.Connected(state)
    override suspend fun disconnect(toolkit: Toolkit) = state.also { }
    override suspend fun events(days: Int): List<CalendarEvent> {
        val d = Instant.ofEpochMilli(now()).atZone(zone).toLocalDate()
        fun day(n: Long) = d.plusDays(n).toString()
        return listOf(CalendarEvent("Coffee with Maya", day(1) + " 08:30", false), CalendarEvent("Dentist", day(2) + " 14:00", false),
            CalendarEvent("Dad’s birthday", day(4) + " 00:00", true))
    }
    override suspend fun alarms(list: List<DeviceAlarm>, revision: Int?) =
        state.copy(alarms = list, revision = (state.revision ?: 0) + 1).also { state = it }
    override suspend fun unlink() {}
    override suspend fun forget() {}

    override suspend fun night(op: String, startSeconds: Long?): JSONObject {
        if (op == "start") return JSONObject().put("start", now() / 1000)
        // A seven-hour night of invented readings, one byte per 30 seconds.
        val begin = startSeconds ?: (now() / 1000)
        val night = SampleSleep.night(LocalDate.now(zone), zone)
        val bytes = ByteArray(840) { i ->
            val e = night.epochs.getOrNull(i)
            if (e == null) 0xFF.toByte() else ((((e.level / 2).toInt().coerceIn(0, 15)) shl 4) or e.movements.coerceIn(0, 15)).toByte()
        }
        return JSONObject().put("start", begin).put("wake", begin + 6 * 3600 + 48 * 60).put("data", Base64.getEncoder().encodeToString(bytes))
    }
}
