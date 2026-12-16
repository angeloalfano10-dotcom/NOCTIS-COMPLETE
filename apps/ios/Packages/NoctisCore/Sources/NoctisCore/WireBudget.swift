import Foundation

/// How much of itself the owner can ask NOCTIS to keep.
///
/// The bridge answers `hello`, `settings` and `contacts` with everything it keeps about the owner (settings, people, notes) in one
/// message, and the relay takes 4096 bytes. The bridge writes its answers with every non-English letter spelled out as six characters
/// (`é`, and twelve for an emoji), then seals them, and an answer that doesn't fit is lost: the app would see NOCTIS go silent.
/// So the app counts the way the bridge writes, and doesn't send more than fits.
public enum WireBudget {
    /// What the notes about the owner and the people can add up to, as the bridge writes them. The rest of an answer
    /// (the accounts, the time, the settings' own names) takes up to about 560 of the 3029 characters that fit.
    public static let limit = 2300

    /// What a person in the list takes beyond their name and email: the quotes, keys and commas around them.
    static let perContact = 24

    public static let tooMuch = "That’s more than NOCTIS can keep. Shorten what you wrote about you, or remove someone from the list."

    /// The length of `s` as Python's json.dumps writes it between quotes.
    public static func units(_ s: String) -> Int {
        var n = 0
        for u in s.unicodeScalars {
            switch u.value {
            case 0x22, 0x5C, 0x08, 0x09, 0x0A, 0x0C, 0x0D: n += 2           // \" \\ \b \t \n \f \r
            case 0x20..<0x7F: n += 1
            case 0x00..<0x20, 0x7F..<0x10000: n += 6                          // \u00XX (even DEL)
            default: n += 12                                                  // a surrogate pair
            }
        }
        return n
    }

    /// What the owner's own words and people take, as sent (cut to the limits the bridge applies).
    public static func used(ai: AiSettings, contacts: [Contact]) -> Int {
        let nickname = String(ai.nickname.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AiSettings.nicknameLimit))
        let about = String(ai.about.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AiSettings.aboutLimit))
        return units(nickname) + units(about) + Contact.cleaned(contacts).reduce(0) { $0 + units($1.name) + units($1.email) + perContact }
    }

    public static func fits(ai: AiSettings, contacts: [Contact]) -> Bool {
        used(ai: ai, contacts: contacts) <= limit
    }
}
