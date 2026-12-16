import Foundation

/// The app's line icons, as SVG path data on a 24 x 24 grid (1.7 stroke, round caps and joins), the same drawings the Android
/// app uses. They are data here so the tests can read every one of them; the app turns them into shapes.
public enum GlyphData {
    public static let gridSize = 24.0
    public static let strokeWidth = 1.7

    public enum Name: String, CaseIterable, Sendable {
        case back, chevron, close, plus, check, calendar, mail, voice, moon, device, person, people, sun, pin, trash,
             eye, eyeOff, link, shield, info, refresh, signOut, lock, quote, send, wifi
    }

    public static func paths(_ name: Name) -> [String] {
        switch name {
        case .back: return ["M15 5l-7 7 7 7"]
        case .chevron: return ["M9.5 6l6 6-6 6"]
        case .close: return ["M6.5 6.5l11 11M17.5 6.5l-11 11"]
        case .plus: return ["M12 5.5v13M5.5 12h13"]
        case .check: return ["M5.5 12.5l4.2 4.2L18.5 8"]
        case .calendar: return ["M5.5 5.5h13a1.5 1.5 0 0 1 1.5 1.5v11.5a1.5 1.5 0 0 1-1.5 1.5h-13A1.5 1.5 0 0 1 4 18.5V7a1.5 1.5 0 0 1 1.5-1.5zM4 10h16M8.5 3.5v3.5M15.5 3.5v3.5"]
        case .mail: return ["M4.5 6h15A1.5 1.5 0 0 1 21 7.5v9a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 16.5v-9A1.5 1.5 0 0 1 4.5 6zM3.6 7l8.4 6.2L20.4 7"]
        case .voice: return ["M4 10.5v3M8 7.5v9M12 4.5v15M16 8v8M20 10.5v3"]
        case .moon: return ["M19.5 14.6A7.8 7.8 0 0 1 9.4 4.5a7.8 7.8 0 1 0 10.1 10.1z"]
        case .device: return ["M6 4.5h12A1.5 1.5 0 0 1 19.5 6v12a1.5 1.5 0 0 1-1.5 1.5H6A1.5 1.5 0 0 1 4.5 18V6A1.5 1.5 0 0 1 6 4.5zM8.6 12.6a1.4 1.4 0 0 1 2.8 0M12.6 12.6a1.4 1.4 0 0 1 2.8 0"]
        case .person: return ["M12 12a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6zM4.8 19.8c1.3-3.2 4-4.8 7.2-4.8s5.9 1.6 7.2 4.8"]
        case .people: return ["M9 11.5a3.3 3.3 0 1 0 0-6.6 3.3 3.3 0 0 0 0 6.6zM3 19c1-2.8 3.2-4.3 6-4.3s5 1.5 6 4.3M15.5 5.2a3.2 3.2 0 0 1 0 6.1M17.5 14.9c1.6.6 2.8 2 3.5 4.1"]
        case .sun: return ["M12 15.8a3.8 3.8 0 1 0 0-7.6 3.8 3.8 0 0 0 0 7.6zM12 2.8v1.8M12 19.4v1.8M5.5 5.5l1.3 1.3M17.2 17.2l1.3 1.3M2.8 12h1.8M19.4 12h1.8M5.5 18.5l1.3-1.3M17.2 6.8l1.3-1.3"]
        case .pin: return ["M12 20.8s6.8-6 6.8-11.6a6.8 6.8 0 1 0-13.6 0c0 5.6 6.8 11.6 6.8 11.6zM12 11.6a2.4 2.4 0 1 0 0-4.8 2.4 2.4 0 0 0 0 4.8z"]
        case .trash: return ["M4.5 7h15M9.5 7V4.5h5V7M6.5 7l.9 12.5h9.2L17.5 7"]
        case .eye: return ["M2.5 12s3.4-6.5 9.5-6.5 9.5 6.5 9.5 6.5-3.4 6.5-9.5 6.5S2.5 12 2.5 12zM12 14.8a2.8 2.8 0 1 0 0-5.6 2.8 2.8 0 0 0 0 5.6z"]
        case .eyeOff: return ["M3.5 3.5l17 17M10.4 5.6A9 9 0 0 1 12 5.5c6.1 0 9.5 6.5 9.5 6.5a16 16 0 0 1-3 3.9M6.6 6.9C4 8.6 2.5 12 2.5 12s3.4 6.5 9.5 6.5c1.7 0 3.2-.5 4.5-1.2M10 10a2.8 2.8 0 0 0 4 4"]
        case .link: return ["M10.2 13.8a4 4 0 0 0 5.6 0l2.9-2.9a4 4 0 0 0-5.6-5.6l-.9.9M13.8 10.2a4 4 0 0 0-5.6 0l-2.9 2.9a4 4 0 0 0 5.6 5.6l.9-.9"]
        case .shield: return ["M12 3.2l7 2.8v5.6c0 4.4-2.9 7.5-7 9.2-4.1-1.7-7-4.8-7-9.2V6z"]
        case .info: return ["M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 11v5.2M12 7.8v.1"]
        case .refresh: return ["M19.5 11.5a7.5 7.5 0 1 0-2.2 5.4M19.8 5.5v5.8H14"]
        case .signOut: return ["M14.5 4.5h3A1.5 1.5 0 0 1 19 6v12a1.5 1.5 0 0 1-1.5 1.5h-3M10 16.2L5.8 12 10 7.8M6 12h9.5"]
        case .lock: return ["M7 10.5V8a5 5 0 0 1 10 0v2.5M6.5 10.5h11A1.5 1.5 0 0 1 19 12v7a1.5 1.5 0 0 1-1.5 1.5h-11A1.5 1.5 0 0 1 5 19v-7a1.5 1.5 0 0 1 1.5-1.5z"]
        case .quote: return ["M5 17.5c0-4 1.4-7.8 4.6-9.8M5 17.5a2.3 2.3 0 1 0 4.6 0 2.3 2.3 0 0 0-4.6 0zM13.6 17.5c0-4 1.4-7.8 4.6-9.8M13.6 17.5a2.3 2.3 0 1 0 4.6 0 2.3 2.3 0 0 0-4.6 0z"]
        case .send: return ["M20.5 3.5L10 14M20.5 3.5l-6.6 17-3.9-6.5-6.5-3.9z"]
        case .wifi: return ["M2.8 9.2a13.2 13.2 0 0 1 18.4 0M6 12.6a8.6 8.6 0 0 1 12 0M9.2 15.9a4 4 0 0 1 5.6 0M12 19.2v.1"]
        }
    }

    /// The offhours crescent (the same path as offhours.tech), filled, on the same 24 grid.
    public static let crescent = "M14.6 2.2a10 10 0 1 0 7.2 13.6A8.2 8.2 0 0 1 14.6 2.2Z"

    /// The Google "G" for the sign-in button, drawn on a 48 grid in Google's four colours (hex RGB).
    public static let googleGridSize = 48.0
    public static let googleG: [(hex: UInt32, path: String)] = [
        (0xEA4335, "M24,9.5c3.54,0 6.71,1.22 9.21,3.6l6.85,-6.85C35.9,2.38 30.47,0 24,0 14.62,0 6.51,5.38 2.56,13.22l7.98,6.19C12.43,13.72 17.74,9.5 24,9.5z"),
        (0x4285F4, "M46.98,24.55c0,-1.57 -0.15,-3.09 -0.38,-4.55H24v9.02h12.94c-0.58,2.96 -2.26,5.48 -4.78,7.18l7.73,6c4.51,-4.18 7.09,-10.36 7.09,-17.65z"),
        (0xFBBC05, "M10.53,28.59c-0.48,-1.45 -0.76,-2.99 -0.76,-4.59s0.27,-3.14 0.76,-4.59l-7.98,-6.19C0.92,16.46 0,20.12 0,24c0,3.88 0.92,7.54 2.56,10.78l7.97,-6.19z"),
        (0x34A853, "M24,48c6.48,0 11.93,-2.13 15.89,-5.81l-7.73,-6c-2.15,1.45 -4.92,2.3 -8.16,2.3 -6.26,0 -11.57,-4.22 -13.47,-9.91l-7.98,6.19C6.51,42.62 14.62,48 24,48z"),
    ]
}
