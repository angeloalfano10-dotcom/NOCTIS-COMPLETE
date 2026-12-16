package tech.offhours.noctis.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import org.json.JSONObject
import java.time.LocalDate
import kotlin.math.roundToInt

interface WeatherService {
    suspend fun search(q: String): List<Place>
    suspend fun guess(zoneId: String): Place?
    suspend fun tomorrow(p: Place): Morning
}

/** Tomorrow morning's weather, from Open-Meteo (no key, no account; only the place's coordinates are sent). */
object Weather : WeatherService {
    private fun get(url: okhttp3.HttpUrl): JSONObject {
        val req = Request.Builder().url(url).build()          // OkHttp sends no referrer
        NtfyRelay.DEFAULT_CLIENT.newCall(req).execute().use { r ->
            if (!r.isSuccessful) throw java.io.IOException("weather ${r.code}")
            return JSONObject(r.body.string())
        }
    }

    override suspend fun search(q: String): List<Place> = withContext(Dispatchers.IO) {
        if (q.isBlank()) return@withContext emptyList()
        val url = "https://geocoding-api.open-meteo.com/v1/search".toHttpUrl().newBuilder()
            .addQueryParameter("name", q.trim()).addQueryParameter("count", "6").addQueryParameter("language", "en").build()
        val a = get(url).optJSONArray("results") ?: return@withContext emptyList()
        (0 until a.length()).map { i ->
            val o = a.getJSONObject(i)
            Place(o.optString("name"), listOf(o.optString("admin1"), o.optString("country")).filter { it.isNotBlank() }.distinct().joinToString(", "),
                o.optDouble("latitude"), o.optDouble("longitude"))
        }
    }

    /** A first guess with no location permission: the city in the phone's time zone (Europe/London -> London). */
    override suspend fun guess(zoneId: String): Place? {
        val city = zoneId.substringAfterLast('/').replace('_', ' ')
        val tries = listOf(city, "Limassol").filter { it.length > 2 && it.first().isUpperCase() && it !in setOf("UTC", "GMT") }
        for (t in tries) runCatching { search(t).firstOrNull() }.getOrNull()?.let { return it }
        return null
    }

    override suspend fun tomorrow(p: Place): Morning = withContext(Dispatchers.IO) {
        val url = "https://api.open-meteo.com/v1/forecast".toHttpUrl().newBuilder()
            .addQueryParameter("latitude", p.lat.toString()).addQueryParameter("longitude", p.lon.toString())
            .addQueryParameter("hourly", "temperature_2m,weather_code,precipitation_probability")
            .addQueryParameter("daily", "temperature_2m_max,temperature_2m_min,precipitation_probability_max")
            .addQueryParameter("timezone", "auto").addQueryParameter("forecast_days", "3").build()
        val j = get(url)
        val day = LocalDate.now().plusDays(1).toString()
        val h = j.getJSONObject("hourly")
        val times = h.getJSONArray("time")
        var i = (0 until times.length()).firstOrNull { times.getString(it) == "${day}T07:00" } ?: 31
        i = i.coerceAtMost(times.length() - 1)
        val d = j.getJSONObject("daily")
        val di = (0 until d.getJSONArray("time").length()).firstOrNull { d.getJSONArray("time").getString(it) == day } ?: 1
        Morning(
            place = p.name,
            tempAt7 = h.getJSONArray("temperature_2m").optDouble(i).roundToInt(),
            words = words(h.getJSONArray("weather_code").optInt(i)),
            high = d.getJSONArray("temperature_2m_max").optDouble(di).roundToInt(),
            low = d.getJSONArray("temperature_2m_min").optDouble(di).roundToInt(),
            rainChance = d.getJSONArray("precipitation_probability_max").optInt(di),
        )
    }

    private fun words(code: Int) = when (code) {
        0 -> "Clear"
        1 -> "Mostly clear"
        2 -> "Partly cloudy"
        3 -> "Cloudy"
        45, 48 -> "Fog"
        in 51..57 -> "Drizzle"
        in 61..67 -> "Rain"
        in 71..77 -> "Snow"
        in 80..82 -> "Showers"
        85, 86 -> "Snow showers"
        in 95..99 -> "Thunderstorms"
        else -> "Mixed"
    }
}
