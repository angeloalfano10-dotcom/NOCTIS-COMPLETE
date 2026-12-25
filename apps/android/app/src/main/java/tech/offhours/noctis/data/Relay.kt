package tech.offhours.noctis.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.spec.ECGenParameterSpec
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.Job

/** Topic names on the relay. */
object Topics {
    private val rng = SecureRandom()
    fun pair(code: String) = "noctis-pair-" + sha256hex("noctis-pair-v1:$code").take(24)
    fun up(channel: String) = "noctis-app-$channel-up"
    fun down(channel: String) = "noctis-app-$channel-dn"
    /** 16 random bytes (128-bit CSPRNG) as 32 lowercase hex characters. */
    fun nonce(): String = ByteArray(16).also { rng.nextBytes(it) }.joinToString("") { "%02x".format(it) }
    fun isPlausibleChannel(s: String) = s.length in 8..64 && s.all { it in '0'..'9' || it in 'a'..'z' }
}

internal fun sha256hex(s: String) = MessageDigest.getInstance("SHA-256").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

/** The relay the app and the bridge meet on, behind an interface so tests need no network. */
interface RelayTransport {
    /** Publishes [body] on [topic] and returns the relay's own time for it, in seconds. */
    suspend fun post(topic: String, body: String): Long

    /** Reads [topic] from relay time [since] until [match] returns a value, or [timeoutSec] passes (null). */
    suspend fun <T : Any> wait(topic: String, since: Long, timeoutSec: Double, match: (JSONObject) -> T?): T?
}

/** The ntfy API over HTTPS, served by the NOCTIS bridge on Cloudflare. One stream per wait (never polling), a dropped
 *  stream is reopened until the deadline, every message is posted as plain text. */
class NtfyRelay(
    private val base: String = tech.offhours.noctis.BuildConfig.NOCTIS_RELAY_URL.ifBlank { "https://noctis-bridge.noctis-bridge.workers.dev/" },
    private val retryDelayMs: (Int) -> Long = { minOf(1 + it, 4) * 1000L },
    private val client: OkHttpClient = DEFAULT_CLIENT,
) : RelayTransport {

    private fun url(topic: String, suffix: String = ""): String {
        val safe = topic.filter { it.isLetterOrDigit() || it == '-' || it == '_' }
        return (if (base.endsWith("/")) base else "$base/") + safe + suffix
    }

    override suspend fun post(topic: String, body: String): Long = withContext(Dispatchers.IO) {
        val req = Request.Builder().url(url(topic))
            .header("X-Firebase", "no").header("X-Cache", "yes")
            .post(body.toRequestBody("text/plain; charset=utf-8".toMediaType())).build()
        for (attempt in 0..1) {
            var retry = false
            try {
                client.newBuilder().callTimeout(15, TimeUnit.SECONDS).build().newCall(req).execute().use { r ->
                    if (r.code == 429) throw BridgeError.RateLimited
                    if (!r.isSuccessful) {
                        if (r.code >= 500 && attempt == 0) {
                            retry = true
                            return@use
                        }
                        throw BridgeError.Offline
                    }
                    return@withContext try { JSONObject(r.body.string()).getLong("time") } catch (e: Exception) { throw BridgeError.Offline }
                }
            } catch (e: IOException) {
                coroutineContext.ensureActive()
                if (attempt >= 1) throw BridgeError.Offline
                retry = true
            }
            if (retry) delay(350)
        }
        throw BridgeError.Offline
    }

    override suspend fun <T : Any> wait(topic: String, since: Long, timeoutSec: Double, match: (JSONObject) -> T?): T? =
        withTimeoutOrNull((timeoutSec * 1000).toLong().coerceAtLeast(0)) { listen(topic, since, match) }

    private suspend fun <T : Any> listen(topic: String, since: Long, match: (JSONObject) -> T?): T? = withContext<T?>(Dispatchers.IO) {
        var from = maxOf(0L, since - 1)
        val seen = LinkedHashSet<String>()
        var failures = 0
        while (true) {
            ensureActive()
            var cleanClose = false
            val call = client.newCall(Request.Builder().url(url(topic, "/json?since=$from")).header("X-Firebase", "no").build())
            val watcher = launch(start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { try { kotlinx.coroutines.awaitCancellation() } finally { call.cancel() } }
            try {
                call.execute().use { r ->
                    if (r.code == 429) throw BridgeError.RateLimited
                    if (!r.isSuccessful) throw IOException("relay ${r.code}")
                    val src = r.body.source()
                    while (true) {
                        val line = src.readUtf8Line() ?: break
                        val j = try { JSONObject(line) } catch (e: Exception) { continue }
                        if (j.optString("event") != "message") continue
                        val id = j.optString("id")
                        if (id.isNotEmpty()) {
                            if (!seen.add(id)) continue
                            if (seen.size > SEEN_LIMIT) {
                                val iter = seen.iterator()
                                if (iter.hasNext()) { iter.next(); iter.remove() }
                            }
                        }
                        if (j.has("time")) from = maxOf(from, maxOf(0L, j.optLong("time") - 1))
                        val inner = try { JSONObject(j.optString("message")) } catch (e: Exception) { continue }
                        match(inner)?.let { return@withContext it }
                    }
                }
                failures = 0                                   // the relay closed the stream cleanly: reopen promptly
                cleanClose = true
            } catch (e: BridgeError) {
                throw e
            } catch (e: IOException) {
                ensureActive()
                failures++
                if (failures >= 4) throw BridgeError.Offline
            } finally {
                watcher.cancel()
            }
            if (!cleanClose) delay(retryDelayMs(failures))
        }
        @Suppress("UNREACHABLE_CODE") null
    }

    companion object {
        private const val SEEN_LIMIT = 500
        val DEFAULT_CLIENT: OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(75, TimeUnit.SECONDS)               // ntfy sends a keepalive every 45 seconds
            .build()
    }
}

/** ECDH P-256, then HKDF-SHA256, then AES-256-GCM: the same steps as the bridge and the iPhone app. */
object Seal {
    private val rng = SecureRandom()
    private val b64 = Base64.getEncoder()
    private val unb64 = Base64.getDecoder()

    fun keyPair(): KeyPair = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }.generateKeyPair()
    fun publicDer(kp: KeyPair): String = b64.encodeToString(kp.public.encoded)

    /** The shared secret with the bridge's public key (DER), then HKDF-SHA256 to one AES-256 key. */
    fun derive(mine: PrivateKey, theirsDer: ByteArray, nonce: String): ByteArray {
        val theirs = KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(theirsDer))
        val secret = KeyAgreement.getInstance("ECDH").run { init(mine); doPhase(theirs, true); generateSecret() }
        return hkdf(secret, "noctis-app-v1:$nonce".toByteArray(), "noctis channel key".toByteArray())
    }

    private fun hkdf(ikm: ByteArray, salt: ByteArray, info: ByteArray): ByteArray {
        val prk = Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(salt, "HmacSHA256")); doFinal(ikm) }
        return Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(prk, "HmacSHA256")); update(info); doFinal(byteArrayOf(1)) }
    }

    /** A random 12-byte IV is prepended to the ciphertext; the topic is the associated data. */
    fun seal(key: ByteArray, plain: String, aad: String, iv: ByteArray = ByteArray(12).also { rng.nextBytes(it) }): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, iv)); updateAAD(aad.toByteArray())
        }
        return b64.encodeToString(iv + c.doFinal(plain.toByteArray()))
    }

    fun open(key: ByteArray, box: String, aad: String): String? = try {
        val raw = unb64.decode(box)
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, raw, 0, 12)); updateAAD(aad.toByteArray())
        }
        String(c.doFinal(raw, 12, raw.size - 12))
    } catch (e: Exception) { null }

    fun decode(s: String): ByteArray = unb64.decode(s)
    fun encode(b: ByteArray): String = b64.encodeToString(b)
}
