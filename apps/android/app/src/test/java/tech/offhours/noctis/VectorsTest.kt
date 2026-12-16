package tech.offhours.noctis

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import tech.offhours.noctis.data.Pairing
import tech.offhours.noctis.data.Seal
import tech.offhours.noctis.data.Topics
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPrivateKeySpec

/** The same vectors the iPhone app and the bridge are held to: made by server/noctis_bridge.py. Match them byte for byte. */
class VectorsTest {
    private val v = JSONObject(javaClass.classLoader!!.getResource("test-vectors.json")!!.readText())
    private fun hex(s: String) = ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    private fun hexOf(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

    private fun privateKey(rawHex: String) = KeyFactory.getInstance("EC").generatePrivate(
        ECPrivateKeySpec(BigInteger(1, hex(rawHex)), AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }.getParameterSpec(ECParameterSpec::class.java)))

    @Test fun pairTopicMatches() {
        val t = v.getJSONObject("pair_topic")
        assertEquals(t.getString("topic"), Topics.pair(t.getString("code")))
    }

    @Test fun channelKeyMatches() {
        val key = Seal.derive(privateKey(v.getString("app_private_key_raw_hex")), Seal.decode(v.getString("bridge_public_key_spki_der_base64")), v.getString("nonce"))
        assertEquals(v.getString("channel_key_hex"), hexOf(key))
        // and the other side gets the same key
        val other = Seal.derive(privateKey(v.getString("bridge_private_key_raw_hex")), Seal.decode(v.getString("app_public_key_spki_der_base64")), v.getString("nonce"))
        assertEquals(hexOf(key), hexOf(other))
    }

    private fun check(name: String) {
        val box = v.getJSONObject(name)
        val key = hex(v.getString("channel_key_hex").let { if (name == "pair_reply_box") it else it })
        val sealed = Seal.seal(key, box.getString("plaintext"), box.getString("aad"), hex(box.getString("iv_hex")))
        assertEquals("$name seals to the same bytes", box.getString("box_base64"), sealed)
        assertEquals("$name opens", box.getString("plaintext"), Seal.open(key, box.getString("box_base64"), box.getString("aad")))
    }

    @Test fun pairBoxMatches() = check("pair_reply_box")
    @Test fun requestBoxMatches() = check("request_box")
    @Test fun replyBoxMatches() = check("reply_box")

    @Test fun aBoxOnlyOpensWithItsOwnTopic() {
        val box = v.getJSONObject("request_box")
        val key = hex(v.getString("channel_key_hex"))
        assertNull(Seal.open(key, box.getString("box_base64"), "noctis-app-0123456789abcdef0123456789abcdef-dn"))
        assertNull(Seal.open(ByteArray(32), box.getString("box_base64"), box.getString("aad")))
    }

    @Test fun codesAreSixDigitsHoweverTheyAreTyped() {
        assertEquals("481293", Pairing.normalize("481 293"))
        assertEquals("481293", Pairing.normalize("481-293"))
        assertNull(Pairing.normalize("48129"))
        assertNull(Pairing.normalize("48129x"))
        assertTrue(Topics.isPlausibleChannel("0123456789abcdef0123456789abcdef"))
    }
}
