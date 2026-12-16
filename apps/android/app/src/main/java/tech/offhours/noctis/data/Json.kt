package tech.offhours.noctis.data

import org.json.JSONArray
import org.json.JSONObject

/** Small readers for org.json, so a missing or odd field reads as "empty" instead of throwing. */
fun JSONObject?.str(key: String): String = if (this == null || isNull(key)) "" else optString(key, "")
fun JSONObject?.strOrNull(key: String): String? = if (this == null || !has(key) || isNull(key)) null else optString(key)
fun JSONObject?.bool(key: String, default: Boolean = false): Boolean = if (this == null || isNull(key)) default else optBoolean(key, default)
fun JSONObject?.intOrNull(key: String): Int? = if (this == null || isNull(key) || !has(key)) null else (opt(key) as? Number)?.toInt()
fun JSONObject?.doubleOrNull(key: String): Double? = if (this == null || isNull(key) || !has(key)) null else (opt(key) as? Number)?.toDouble()
fun JSONObject?.obj(key: String): JSONObject? = this?.optJSONObject(key)

fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
fun JSONArray?.ints(): List<Int> = if (this == null) emptyList() else (0 until length()).mapNotNull { (opt(it) as? Number)?.toInt() }

fun jsonOf(vararg pairs: Pair<String, Any?>): JSONObject = JSONObject().also { o -> pairs.forEach { (k, v) -> o.put(k, v ?: JSONObject.NULL) } }
fun <T> List<T>.toJson(f: (T) -> Any?): JSONArray = JSONArray().also { a -> forEach { a.put(f(it)) } }
