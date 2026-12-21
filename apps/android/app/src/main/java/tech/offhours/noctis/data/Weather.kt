package tech.offhours.noctis.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import tech.offhours.noctis.BuildConfig
import java.time.LocalDate
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

interface WeatherService {
    suspend fun search(q: String): List<Place>
    suspend fun guess(zoneId: String): Place?
    suspend fun tomorrow(p: Place): Morning
}

/** Tomorrow morning's weather. Defaults to free Open-Meteo; optionally override via
 *  `WEATHER_FORECAST_URL`, `WEATHER_GEOCODING_URL`, and `WEATHER_API_KEY`. */
object Weather : WeatherService {
    private val weatherClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(10, TimeUnit.SECONDS)
        .callTimeout(10, TimeUnit.SECONDS)
        .build()

    private val forecastUrl: String
        get() = BuildConfig.WEATHER_FORECAST_URL.ifBlank { "https://api.open-meteo.com/v1/forecast" }
    private val geocodingUrl: String
        get() = BuildConfig.WEATHER_GEOCODING_URL.ifBlank { "https://geocoding-api.open-meteo.com/v1/search" }
    private val apiKey: String
        get() = BuildConfig.WEATHER_API_KEY.trim()

    private fun get(url: okhttp3.HttpUrl): JSONObject {
        val req = Request.Builder().url(url).build()          // OkHttp sends no referrer
        weatherClient.newCall(req).execute().use { r ->
            if (!r.isSuccessful) throw java.io.IOException("weather ${r.code}")
            return JSONObject(r.body.string())
        }
    }

    override suspend fun search(q: String): List<Place> = withContext(Dispatchers.IO) {
        if (q.isBlank()) return@withContext emptyList()
        val builder = geocodingUrl.toHttpUrl().newBuilder()
            .addQueryParameter("name", q.trim()).addQueryParameter("count", "6").addQueryParameter("language", "en")
        if (apiKey.isNotEmpty()) builder.addQueryParameter("apikey", apiKey)
        val a = get(builder.build()).optJSONArray("results") ?: return@withContext emptyList()
        (0 until a.length()).map { i ->
            val o = a.getJSONObject(i)
            Place(o.optString("name"), listOf(o.optString("admin1"), o.optString("country")).filter { it.isNotBlank() }.distinct().joinToString(", "),
                o.optDouble("latitude"), o.optDouble("longitude"))
        }
    }

    /** A first guess with no location permission: the city in the phone's time zone (Europe/London -> London). */
    override suspend fun guess(zoneId: String): Place? {
        if (!zoneId.contains('/') || zoneId.startsWith("Etc/")) return null
        val city = zoneId.substringAfterLast('/').replace('_', ' ')
        if (city.length <= 2 || !city.first().isUpperCase() || city in setOf("UTC", "GMT")) return null
        return runCatching { search(city).firstOrNull() }.getOrNull()
    }

    override suspend fun tomorrow(p: Place): Morning = withContext(Dispatchers.IO) {
        val builder = forecastUrl.toHttpUrl().newBuilder()
            .addQueryParameter("latitude", p.lat.toString()).addQueryParameter("longitude", p.lon.toString())
            .addQueryParameter("hourly", "temperature_2m,weather_code,precipitation_probability")
            .addQueryParameter("daily", "temperature_2m_max,temperature_2m_min,precipitation_probability_max")
            .addQueryParameter("timezone", "auto").addQueryParameter("forecast_days", "3")
        if (apiKey.isNotEmpty()) builder.addQueryParameter("apikey", apiKey)
        val j = get(builder.build())
        val d = j.getJSONObject("daily")
        val dailyTimes = d.getJSONArray("time")
        val di = if (dailyTimes.length() >= 2) 1 else 0
        val day = dailyTimes.optString(di).ifEmpty { LocalDate.now().plusDays(1).toString() }
        val h = j.getJSONObject("hourly")
        val times = h.getJSONArray("time")
        if (times.length() == 0) throw java.io.IOException("weather empty hourly data")
        var i = (0 until times.length()).firstOrNull { times.getString(it) == "${day}T07:00" } ?: 31
        i = i.coerceIn(0, times.length() - 1)
        val tempAt7 = h.getJSONArray("temperature_2m").optDouble(i)
        val high = d.getJSONArray("temperature_2m_max").optDouble(di)
        val low = d.getJSONArray("temperature_2m_min").optDouble(di)
        if (!tempAt7.isFinite() || !high.isFinite() || !low.isFinite()) {
            throw java.io.IOException("weather missing temperature data")
        }
        Morning(
            place = p.name,
            tempAt7 = tempAt7.roundToInt(),
            words = words(h.getJSONArray("weather_code").optInt(i)),
            high = high.roundToInt(),
            low = low.roundToInt(),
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
