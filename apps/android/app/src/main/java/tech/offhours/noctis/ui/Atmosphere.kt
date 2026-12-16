package tech.offhours.noctis.ui

/** The faint light in the night sky, as on the iPhone: amber at dusk and dawn, blue in the small hours, quiet in the day.
 *  Only how much of each colour, and where it sits, moves through the day. */
class Glow(val amber: Float, val blue: Float, val amberX: Float, val amberY: Float, val blueX: Float, val blueY: Float)

object Atmosphere {
    private class Key(val minute: Float, val glow: Glow)

    private val keys = listOf(
        Key(0f, Glow(0.05f, 0.13f, 0.90f, -0.04f, 0.15f, 0.02f)),
        Key(300f, Glow(0.07f, 0.12f, 0.80f, 0.10f, 0.12f, 0.02f)),
        Key(390f, Glow(0.20f, 0.07f, 0.55f, 0.16f, 0.10f, 0.00f)),
        Key(510f, Glow(0.12f, 0.07f, 0.80f, 0.00f, -0.05f, 0.03f)),
        Key(780f, Glow(0.09f, 0.08f, 0.90f, -0.04f, -0.05f, 0.03f)),
        Key(1020f, Glow(0.13f, 0.07f, 0.92f, -0.02f, -0.06f, 0.03f)),
        Key(1170f, Glow(0.20f, 0.06f, 0.88f, 0.04f, -0.08f, 0.02f)),
        Key(1320f, Glow(0.10f, 0.10f, 0.88f, -0.02f, 0.00f, 0.02f)),
        Key(1440f, Glow(0.05f, 0.13f, 0.90f, -0.04f, 0.15f, 0.02f)),
    )

    /** The glow at a minute of the day (0 to 1440), eased between the keys so it never jumps. */
    fun glow(minuteOfDay: Float): Glow {
        val m = ((minuteOfDay % 1440f) + 1440f) % 1440f
        for (i in 1 until keys.size) {
            if (m <= keys[i].minute) {
                val a = keys[i - 1].glow; val b = keys[i].glow
                val t = (m - keys[i - 1].minute) / (keys[i].minute - keys[i - 1].minute)
                val e = t * t * (3 - 2 * t)
                fun mix(x: Float, y: Float) = x + (y - x) * e
                return Glow(mix(a.amber, b.amber), mix(a.blue, b.blue), mix(a.amberX, b.amberX), mix(a.amberY, b.amberY), mix(a.blueX, b.blueX), mix(a.blueY, b.blueY))
            }
        }
        return keys.last().glow
    }
}
