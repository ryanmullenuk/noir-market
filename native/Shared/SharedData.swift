import Foundation

// Shared by the app, the widget and the watch app.

/// Deterministic PRNG shared by visuals and the game engine.
struct SplitMix: RandomNumberGenerator, Codable, Sendable, Equatable {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Daily {
    /// The shared seed for a day's Daily Challenge (UTC date).
    static func seed(for date: Date = .now) -> UInt64 {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return UInt64(c.year! * 10_000 + c.month! * 100 + c.day!) &* 2_654_435_761
    }

    /// "2026-12-09" in UTC, the key the daily log is filed under.
    static func key(for date: Date = .now) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// When the next Daily Challenge starts (midnight UTC).
    static func next(after date: Date = .now) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.nextDate(after: date, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? date.addingTimeInterval(86_400)
    }
}

/// The Daily Challenge's rule of the day. Everyone playing today gets the same one.
enum DailyTwist: String, CaseIterable, Sendable {
    case policeStrike, crackdown, loaded, rivalRush, smallPockets, snitchWeek, busyCalendar, foulWeather

    var title: String {
        switch self {
        case .policeStrike: "Police Strike"
        case .crackdown: "Crackdown"
        case .loaded: "Borrowed Time"
        case .rivalRush: "Rival Rush"
        case .smallPockets: "Small Pockets"
        case .snitchWeek: "Snitch Week"
        case .busyCalendar: "Busy Calendar"
        case .foulWeather: "Foul Weather"
        }
    }

    var detail: String {
        switch self {
        case .policeStrike: "Half the force is on the picket line. Police stops are half as likely."
        case .crackdown: "The Home Secretary wants headlines. Police stops are 40% likelier everywhere."
        case .loaded: "You start with £10,000 more, borrowed from Griff. He wants it back in three days."
        case .rivalRush: "Your rival is hungry. They move into a new city every other night."
        case .smallPockets: "Your bag’s got a hole in it. You carry 10 fewer units, whatever you buy."
        case .snitchWeek: "Everyone’s talking. Informants are half price and the phone rings twice as often."
        case .busyCalendar: "Strikes, festivals, royal visits: something big is on in a city most nights."
        case .foulWeather: "It never stops raining. Fewer police on the street, more fog in the alleys."
        }
    }

    var symbol: String {
        switch self {
        case .policeStrike: "figure.stand.line.dotted.figure.stand"
        case .crackdown: "light.beacon.max.fill"
        case .loaded: "creditcard.trianglebadge.exclamationmark"
        case .rivalRush: "person.fill.questionmark"
        case .smallPockets: "bag.badge.minus"
        case .snitchWeek: "ear.fill"
        case .busyCalendar: "calendar.badge.exclamationmark"
        case .foulWeather: "cloud.heavyrain.fill"
        }
    }

    /// Today's twist (UTC date, like the seed).
    static func of(seed: UInt64) -> DailyTwist {
        var r = SplitMix(seed: seed ^ 0x7157_D1A7)
        return allCases[Int(r.next() % UInt64(allCases.count))]
    }

    static var today: DailyTwist { of(seed: Daily.seed()) }
}


/// App Group storage the widget can read.
enum AppGroup {
    static let id = "group.games.redhead.noirmarket"
    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }
}

/// Best Daily Challenge score per day, for the streak, the title card and the widget.
enum DailyLog {
    private static let storeKey = "dailyLog"

    static var all: [String: Int] {
        get { AppGroup.defaults.dictionary(forKey: storeKey) as? [String: Int] ?? [:] }
        set { AppGroup.defaults.set(newValue, forKey: storeKey) }
    }

    static func record(worth: Int, date: Date = .now) {
        let k = Daily.key(for: date)
        var log = all
        log[k] = max(log[k] ?? Int.min, worth)
        // Keep a couple of months.
        if log.count > 70 { for old in log.keys.sorted().prefix(log.count - 70) { log[old] = nil } }
        all = log
    }

    static func best(on date: Date = .now) -> Int? { all[Daily.key(for: date)] }

    /// Days in a row with a finished Daily, counting back from today (or yesterday, if today isn't done yet).
    static func streak(now: Date = .now) -> Int {
        let log = all
        var day = now
        if log[Daily.key(for: day)] == nil { day = day.addingTimeInterval(-86_400) }
        var n = 0
        while log[Daily.key(for: day)] != nil {
            n += 1
            day = day.addingTimeInterval(-86_400)
        }
        return n
    }
}

/// What the widget shows: the run in progress, if there is one.
struct WidgetSnapshot: Codable, Equatable {
    var day: Int
    var maxDay: Int
    var city: String
    var worth: Int
    var cash: Int
    var heat: Int
    var health: Int
    var mode: String
    var updated: Date

    private static let key = "widgetSnapshot"

    static func load() -> WidgetSnapshot? {
        AppGroup.defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }

    static func save(_ snap: WidgetSnapshot?) {
        if let snap, let data = try? JSONEncoder().encode(snap) { AppGroup.defaults.set(data, forKey: key) }
        else { AppGroup.defaults.removeObject(forKey: key) }
    }
}

enum ShortMoney {
    static func format(_ value: Int) -> String {
        let v = abs(value), sign = value < 0 ? "−" : ""
        switch v {
        case 1_000_000...: return "\(sign)£\(String(format: "%.1f", Double(v) / 1_000_000))M"
        case 10_000...: return "\(sign)£\(v / 1000)k"
        default: return "\(sign)£\(v)"
        }
    }
}

/// What the iPhone and the watch say to each other over WatchConnectivity.
enum WatchMessage {
    static let kind = "kind"
    /// iPhone → watch: someone's ringing. Carries name, tag, line, fee.
    static let ring = "ring"
    /// iPhone → watch: the call was answered, declined or resolved on the phone.
    static let hangUp = "hangUp"
    /// Watch → iPhone: the player answered or declined on their wrist.
    static let answer = "answer"
    static let decline = "decline"
}
