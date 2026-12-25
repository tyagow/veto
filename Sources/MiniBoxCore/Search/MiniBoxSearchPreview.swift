import AppKit

/// What a result says before it is opened: the conclusion, a few points and where it came from.
@MainActor
public struct MiniBoxSearchPreview {
    public var lead: String
    public var points: [String]
    public var origin: String
    public var picture: NSImage?

    public init(lead: String, points: [String] = [], origin: String = "", picture: NSImage? = nil) {
        self.lead = lead
        self.points = points
        self.origin = origin
        self.picture = picture
    }
}

/// When something was opened, in the words of a person. The day decides the group in the list.
public enum MiniBoxMoment {
    public static func group(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if date > now || calendar.isDate(date, inSameDayAs: now) { return "Hoje" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        return days == 1 ? "Ontem" : days < 7 ? "Últimos 7 dias" : "Antes"
    }

    public static func label(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let locale = Locale(identifier: "pt_BR")
        switch group(date, now: now, calendar: calendar) {
        case "Hoje", "Ontem": return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute())
        default: return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated))
        }
    }
}
