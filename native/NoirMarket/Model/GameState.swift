import Foundation

struct Market: Codable, Sendable, Equatable {
    var price: [Int]
    var supply: [Int]
    var previous: [Int]
}

struct Loan: Codable, Sendable, Identifiable, Equatable {
    var id: Int
    var lender: Int
    var principal: Int
    var rate: Double
    var startDay: Int
    var due: Int
    var term: Int
    var missed: Int = 0
}

struct Shipment: Codable, Sendable, Identifiable, Equatable {
    var id: Int
    var from: Int
    var to: Int
    var goods: [Int]
    var arrives: Int
    var intercepted: Bool
    /// What the road had in store: "clean", "skimmed", "stolen" or "tipped". Optional for older saves.
    var fate: String?
    /// True once it has landed at the destination depot and is waiting to be collected.
    var landed: Bool?
}

struct ActiveEvent: Codable, Sendable, Equatable {
    var city: Int
    var good: Int
    var pct: Int
    var startsDay: Int
    var daysLeft: Int
    var title: String
}

struct Story: Codable, Sendable, Equatable {
    var city: Int
    var good: Int
    var kind: StoryKind
    var text: String
    var isTrue: Bool
}

struct DealOffer: Codable, Sendable, Equatable {
    var good: Int
    var city: Int
    var qty: Int
    var buyCost: Int
    var payout: Int
    var odds: [Double] // success, bad, arrest, scam, jackpot
}

enum Encounter: Codable, Sendable, Equatable {
    case police(PoliceStop)
    case trouble(Trouble)
    case collector(Collector)
}

struct PoliceStop: Codable, Sendable, Equatable {
    var airport: Bool
    var bribe: Int
    var bribeChance: Double
    var runChance: Double
    var fightChance: Double
    var jail: Int
    var fine: Int
    /// 2+ once shots have been exchanged. Optional so older saves load.
    var round: Int?
    /// Set when the police were tipped off and waiting at a depot.
    var depot: Bool?
    /// Name of the informant who sold you out, if that's why they're here.
    var grass: String?
    /// Set when this is the raid a Breaking News alert warned about.
    var raid: Bool?
    /// Plain-English reason this stop happened now.
    var why: String?
}

/// A Breaking News tip-off that the police are about to raid the city you're in.
struct RaidAlert: Codable, Sendable, Equatable {
    var city: Int
    var day: Int
    /// The player has seen the alert and chosen what to do.
    var seen: Bool
}

struct Trouble: Codable, Sendable, Equatable {
    var attacker: Int
    var round: Int
    var runChance: Double
    var fightChance: Double
    var handOver: Int
    /// Set when this is a rival crew defending its turf.
    var crew: String?
    /// Plain-English reason this happened now.
    var why: String?
    /// Set when the rival has come to collect: you took their money to stay away and came back anyway.
    var payback: Int?
    /// Set when this is the final meeting with the rival.
    var showdown: Bool?
}

/// A two-way decision that turns up overnight: a journalist, a bent copper, a crew member wanting more…
struct Dilemma: Codable, Sendable, Equatable {
    var kind: String
    var title: String
    var text: String
    var options: [String]
    var details: [String]
    var symbol: String
    /// Numbers the outcome needs (a cost, a reward, a city, a good, a crew role).
    var values: [Int]
}

/// The named rival dealer who spreads across the country during a game.
struct RivalDealer: Codable, Sendable, Equatable {
    var name: String
    var cities: [Int]
    var beaten: Bool
    /// How much they hate you (0–100), how far the story has got, and how it ended. Optional for older saves.
    var grudge: Int?
    var stage: Int?
    /// nil until the meeting is called; false once it has been offered.
    var showdown: Bool?
    var truce: Bool?
    /// Every chancer in town is after you until this day.
    var bountyUntil: Int?
}

/// A notable money moment, for the case file's turning point and lowest point.
struct KeyEvent: Codable, Sendable, Equatable {
    var day: Int
    var amount: Int
    var text: String
}

struct Collector: Codable, Sendable, Equatable {
    var loan: Int
    var owed: Int
}

struct DayReport: Codable, Sendable, Equatable {
    var day: Int
    var city: Int
    var travelled: Bool
    var headline: String
    var story: String
    var lines: [String]
    /// Next-day verdicts on yesterday's intel and tips. Optional so older saves still load.
    var checks: [String]?
}

struct IncomingCall: Codable, Sendable, Equatable {
    var caller: Int   // 0–2 informants, 3 unknown
    var fee: Int
    var trust: Double
    var line: String
    var answered: Bool
    var result: Outcome?
    /// Silhouette shown on the call card. Optional for older saves.
    var female: Bool?
    /// Index into Press.randomContacts when an unknown caller is someone saved in your phone.
    var contact: Int?
}

struct PendingTip: Codable, Sendable, Equatable {
    var informant: Int
    var contact: Int? = nil
    var city: Int
    var good: Int
    var up: Bool
    var price: Int
    var due: Int
}

struct Outcome: Codable, Sendable, Equatable {
    var title: String
    var text: String
    var good: Bool
}

struct Stats: Codable, Sendable, Equatable {
    var trips = 0, nightsIn = 0, unitsBought = 0, unitsSold = 0, biggestSale = 0
    var arrests = 0, bribesPaid = 0, fightsWon = 0, fightsLost = 0, escapes = 0
    var mugged = 0, loansTaken = 0, jailDays = 0, tipsBought = 0, dealsDone = 0
    var shipmentsSent = 0, shipmentsLost = 0, bestWorth = 0
    // Rundown details. Optional so older saves still decode.
    var bestDeal: Int?
    var bestDealText: String?
    var worstLoss: Int?
    var worstLossText: String?
    var totalLost: Int?
    var contractsDone: Int?
    var worthByDay: [Int]?
    var earned: [String]?
    var keyEvents: [KeyEvent]?
}

struct GameOver: Codable, Sendable, Equatable {
    var worth: Int
    var rank: Int
    var died: Bool
    var epitaph: String
    /// "walk", "spain", "score", "scorefail", "raid", "died", "jail". Optional for old saves.
    var ending: String?
}

struct Contract: Codable, Sendable, Equatable, Identifiable {
    var id: Int
    var good: Int
    var qty: Int
    var city: Int
    var due: Int
    var reward: Int
}

struct GameState: Codable, Sendable, Equatable {
    var version = 1
    var seed: UInt64
    var rng: SplitMix
    var playerName = ""
    var fullAccess = false

    var day = 1
    var maxDay = 30
    var city = 0
    var cash = 2_500
    var bank = 0
    var health = 100
    var heat = 0
    var rep = 50

    var carry: [Int]
    var carryCost: [Int]
    var bags: [Int] = []
    var weapons: [Int]
    var vault: [[Int]]
    var vaultLevel: [Int]
    var loans: [Loan] = []
    var shipments: [Shipment] = []
    var nextID = 1

    var markets: [Market] = []
    var events: [ActiveEvent] = []
    var story: Story?
    var storyDeck: [Bool] = []
    var ticker: [String] = []

    var informantPrice: [Int] = [0, 0, 0]
    var informantUsed: [Bool] = [false, false, false]
    var phones = 0
    var pendingTips: [PendingTip]?
    var call: IncomingCall?

    // Added for modes, perks and progression. All optional so older saves still load.
    var mode: String?
    var perk: String?
    /// Last seven closing prices per city per good.
    var history: [[[Int]]]?
    var visited: [Int]?
    /// The last day you were in each city, so remembered prices stop there.
    var seenDay: [Int]?
    var weather: String?
    var todayEvents: [String]?
    /// Achievements earned this session, waiting for the store to file and report them.
    var unlocked: [String]?
    var shippedTo: [Int]?
    var lastBigWin: Int?

    // Turf, fronts, crew, contracts and endings. Optional so older saves still load.
    var turf: [Int]?
    var dirty: Int?
    var businesses: [Int]?
    var crew: [Int]?
    var crewUnpaid: [Int]?
    var contracts: [Contract]?
    var offers: [Contract]?
    var pendingEnding: Bool?

    /// Loyalty of each informant (0–100, starts 50), and one who's about to sell you out.
    var loyalty: [Int]?
    var sellout: Int?
    /// Nights in a row spent in the current city, a pending raid warning, and weapons left in each city's lock-up.
    var streak: Int?
    var raid: RaidAlert?
    var vaultWeapons: [[Int]]?
    /// An overnight decision waiting for the player, police protection bought from a bent copper,
    /// a tipped-off container landing tomorrow ([city, good, day]) and the rival dealer.
    var dilemma: Dilemma?
    var protectedUntil: Int?
    var dockDeal: [Int]?
    /// Saved contacts who rang lately, so the same one does not call again straight away.
    var recentContacts: [Int]?
    var rival: RivalDealer?
    /// What the rival paid you to stay out of their cities, while that deal stands.
    var rivalPaid: Int?
    /// What each saved contact remembers about you, multi-day city events and the Daily Challenge twist.
    var contactBook: [ContactRecord]?
    var cityEvents: [CityEvent]?
    var twist: String?
    /// The UTC date of a Daily Challenge ("2026-12-09"), so a run finished after midnight files under the right day.
    var dailyKey: String?
    var calledToday = false
    var deal: DealOffer?
    var tradedToday = false
    var repFromTradesToday = 0

    var encounters: [Encounter] = []
    var outcome: Outcome?
    var report: DayReport?
    var notice: String

    var rankIndex = 0
    var rankPending = 0
    var rankDays = 0
    var stats = Stats()
    var over: GameOver?

    init(seed: UInt64, city: Int, name: String, fullAccess: Bool) {
        self.seed = seed
        rng = SplitMix(seed: seed)
        self.city = city
        playerName = name
        self.fullAccess = fullAccess
        let n = Catalog.goods.count
        carry = Array(repeating: 0, count: n)
        carryCost = Array(repeating: 0, count: n)
        weapons = Array(repeating: 0, count: Catalog.weapons.count)
        vault = Array(repeating: Array(repeating: 0, count: n), count: Catalog.cities.count)
        vaultLevel = Array(repeating: 0, count: Catalog.cities.count)
        notice = "\(Catalog.cities[city].name). £2,500 in your pocket, nothing in the bank and a conscience you’re hoping to sell."
        Engine.setUp(&self)
    }
}
