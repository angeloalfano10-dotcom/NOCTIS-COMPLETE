package tech.offhours.noctis.data

/** What can go wrong between this phone and NOCTIS, with the words the owner is told. */
sealed class BridgeError(val text: String, val temporary: Boolean = false) : Exception(text) {
    data object InvalidCode : BridgeError("Enter the six digits NOCTIS read out.")
    data object NotLinked : BridgeError("Link NOCTIS first.")
    data object Offline : BridgeError("No connection. Check this phone is online.", true)
    data object RateLimited : BridgeError("Too many tries in a row. Wait a minute, then try again.", true)
    data object NoAnswer : BridgeError("NOCTIS isn’t answering right now. Check that it’s plugged in and on Wi-Fi, then try again.", true)
    data object NoAnswerToCode : BridgeError(
        "No reply to that code. Check the digits, and ask NOCTIS for a new code if it’s more than 10 minutes old. If the code is right, check that NOCTIS is on and online.", true)
    class Refused(raw: String) : BridgeError(clean(raw)) {
        /** NOCTIS will never take this alarm list, or its alarms changed since. Other refusals (busy, a screen open) keep it. */
        val dropsAlarmList: Boolean get() = text.lowercase().let { t -> WONT_TAKE.any { it in t } }
    }
    data object Forgotten : BridgeError("NOCTIS forgot this phone. Link it again.")
    data object Unreadable : BridgeError("NOCTIS sent an answer this phone couldn’t read.")
    data object LinkNotChecked : BridgeError("The link couldn’t be checked. Ask NOCTIS for a new code.")
    data object TooLarge : BridgeError("That is too long to send. Shorten it and try again.")

    companion object {
        /** The service also answers with an error when the clock stayed quiet or was busy. That is no answer, not a no. */
        fun answered(error: String): BridgeError {
            if (error == "unlinked") return Forgotten
            val words = error.replace("'", "’").lowercase()
            return if (QUIET.any { it in words }) NoAnswer else Refused(error)
        }

        // The same words as the iPhone app (NoctisCore Bridge.swift).
        private val QUIET = listOf("hasn’t confirmed", "is syncing", "temporary server error", "already requested")
        private val WONT_TAKE = listOf("could not validate or store", "revision", "stale", "conflict", "changed on noctis",
            "time zone changed", "refresh alarms before", "check the alarm", "up to eight alarms", "invalid alarm",
            "one-time alarm date", "owner", "pair this device", "unknown request")

        private fun clean(raw: String): String {
            val t = raw.replace("'", "’").trim()
            return if (t.isEmpty()) "That didn’t work." else t.take(200)
        }
    }
}
