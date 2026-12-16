package tech.offhours.noctis.data

/** How much of itself the owner can ask NOCTIS to keep.
 *
 *  The bridge answers `hello`, `settings` and `contacts` with everything it keeps about the owner in one message, and the relay
 *  takes 4096 bytes. The bridge writes every non-English letter as six characters (twelve for an emoji), then seals the answer,
 *  and an answer that doesn't fit is lost: the app would see NOCTIS go silent. So the app counts the way the bridge writes. */
object WireBudget {
    const val LIMIT = 2300
    private const val PER_CONTACT = 24
    const val TOO_MUCH = "That’s more than NOCTIS can keep. Shorten what you wrote about you, or remove someone from the list."

    /** The length of [s] as Python's json.dumps writes it between quotes. */
    fun units(s: String): Int {
        var n = 0
        var i = 0
        while (i < s.length) {
            val cp = s.codePointAt(i)
            i += Character.charCount(cp)
            n += when (cp) {
                0x22, 0x5C, 0x08, 0x09, 0x0A, 0x0C, 0x0D -> 2
                in 0x20 until 0x7F -> 1
                in 0x00 until 0x20, in 0x7F until 0x10000 -> 6
                else -> 12
            }
        }
        return n
    }

    fun used(ai: AiSettings, contacts: List<Contact>): Int {
        val nickname = ai.nickname.trim().take(AiSettings.NICKNAME_LIMIT)
        val about = ai.about.trim().take(AiSettings.ABOUT_LIMIT)
        return units(nickname) + units(about) + Contact.cleaned(contacts).sumOf { units(it.name) + units(it.email) + PER_CONTACT }
    }

    fun fits(ai: AiSettings, contacts: List<Contact>) = used(ai, contacts) <= LIMIT
}
