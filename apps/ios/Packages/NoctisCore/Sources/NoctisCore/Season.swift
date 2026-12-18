import Foundation

/// What NOCTIS dresses up for. Worked out from the phone's own date, so it changes at midnight wherever the owner is.
public enum NoctisSeason: String, CaseIterable, Sendable {
    /// 1 to 26 December: a Santa hat.
    case christmas
    /// 27 December to 2 January: a party hat.
    case newYear
    /// 7 to 14 February: a heart beside it.
    case valentine
    /// A week up to Easter Monday (Western date): painted eggs.
    case easter
    /// 17 to 31 October: pumpkins.
    case halloween
    /// 1 July to 31 August: sunglasses pushed up on top.
    case summer
    case none

    public static func at(_ date: Date, calendar: Calendar = .current) -> NoctisSeason {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = c.year, let month = c.month, let day = c.day else { return .none }
        switch (month, day) {
        case (12, 1...26): return .christmas
        case (12, 27...31), (1, 1...2): return .newYear
        case (2, 7...14): return .valentine
        case (10, 17...31): return .halloween
        default: break
        }
        if let easter = easter(year, calendar: calendar),
           let from = calendar.date(byAdding: .day, value: -6, to: easter),
           let to = calendar.date(byAdding: .day, value: 1, to: easter) {
            let today = calendar.startOfDay(for: date)
            if today >= from && today <= to { return .easter }
        }
        if month == 7 || month == 8 { return .summer }
        return .none
    }

    /// Easter Sunday in the Gregorian calendar (the anonymous Gregorian algorithm).
    public static func easter(_ year: Int, calendar: Calendar = .current) -> Date? {
        let a = year % 19, b = year / 100, c = year % 100
        let d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }
}
