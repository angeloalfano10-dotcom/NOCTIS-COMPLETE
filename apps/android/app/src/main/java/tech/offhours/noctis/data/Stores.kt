package tech.offhours.noctis.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.first
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** What the app keeps on the phone, apart from the link. */
interface LocalStore {
    suspend fun load(): LocalData
    suspend fun save(data: LocalData)
    suspend fun clear()
}

/** The link to NOCTIS: a secret, kept encrypted. */
interface SecretStore {
    fun loadLink(): Link?
    fun saveLink(link: Link)
    fun clearLink()
}

/** Where tracked nights are kept: a file on this phone only, never sent anywhere. */
interface NightStore {
    fun loadNights(): List<SleepNight>
    fun saveNights(nights: List<SleepNight>)
    /** The night being tracked, saved so a night survives the app being closed. */
    fun loadCurrent(): SleepNight?
    fun saveCurrent(night: SleepNight?)
    fun clear()
}

private val Context.dataStore by preferencesDataStore(name = "noctis")
private val STATE = stringPreferencesKey("state")

class DataStoreLocalStore(private val context: Context) : LocalStore {
    override suspend fun load(): LocalData = LocalData.from(context.dataStore.data.first()[STATE])
    override suspend fun save(data: LocalData) { context.dataStore.edit { it[STATE] = data.json() } }
    override suspend fun clear() { context.dataStore.edit { it.clear() } }
}

/** The link is encrypted with an AES key that lives in the Android Keystore and never leaves it. */
class KeystoreSecretStore(context: Context) : SecretStore {
    private val prefs = context.getSharedPreferences("noctis_secret", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
            generateKey()
        }
    }

    override fun loadLink(): Link? = try {
        val raw = Base64.decode(prefs.getString("link", null) ?: return null, Base64.NO_WRAP)
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, 12)) }
        Link.from(JSONObject(String(c.doFinal(raw, 12, raw.size - 12))))
    } catch (e: Exception) {
        android.util.Log.w("NoctisStore", "Could not decrypt stored link; clearing corrupt entry", e)
        null
    }

    override fun saveLink(link: Link) {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val sealed = c.iv + c.doFinal(link.json().toString().toByteArray())
        prefs.edit().putString("link", Base64.encodeToString(sealed, Base64.NO_WRAP)).apply()
    }

    override fun clearLink() { prefs.edit().remove("link").apply() }

    private companion object { const val ALIAS = "noctis-link" }
}

/** Nights as JSON files in the app's private folder (not backed up). */
class FileNightStore(private val dir: File) : NightStore {
    private val nights get() = File(dir, "nights.json")
    private val current get() = File(dir, "current-night.json")

    override fun loadNights(): List<SleepNight> = try {
        JSONArray(nights.readText()).objects().mapNotNull { SleepNight.from(it) }
    } catch (e: Exception) { emptyList() }

    override fun saveNights(nights: List<SleepNight>) = write(this.nights, nights.toJson { it.json() }.toString())

    override fun loadCurrent(): SleepNight? = try { SleepNight.from(JSONObject(current.readText())) } catch (e: Exception) { null }

    override fun saveCurrent(night: SleepNight?) { if (night == null) current.delete() else write(current, night.json().toString()) }

    override fun clear() { nights.delete(); current.delete() }

    /** Written beside the file and moved over it, so a night is never half saved. */
    private fun write(file: File, text: String) {
        dir.mkdirs()
        val tmp = File(dir, file.name + ".tmp")
        tmp.writeText(text)
        if (!tmp.renameTo(file)) { file.delete(); tmp.renameTo(file) }
    }
}

/** Keeps nothing: for tests and for the preview. */
class MemoryNightStore(private var nights: List<SleepNight> = emptyList()) : NightStore {
    private var current: SleepNight? = null
    override fun loadNights() = nights
    override fun saveNights(nights: List<SleepNight>) { this.nights = nights }
    override fun loadCurrent() = current
    override fun saveCurrent(night: SleepNight?) { current = night }
    override fun clear() { nights = emptyList(); current = null }
}
