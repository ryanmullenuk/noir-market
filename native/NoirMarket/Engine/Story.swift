import Foundation

// The rival's story, callers who remember you, city events and the Daily Challenge twist.

// MARK: - Model

/// What a saved contact remembers about you this game.
struct ContactRecord: Codable, Sendable, Equatable {
    var id: Int
    var right = 0
    var wrong = 0
    var paid = 0
    var stiffed = 0
    /// +1 if their last tip came good, −1 if it didn't.
    var last: Int?
}

/// A multi-day happening in one city, announced on NOIRNET before it starts.
struct CityEvent: Codable, Sendable, Equatable {
    var kind: String
    var city: Int
    var starts: Int
    var ends: Int
}

extension Engine {
    // MARK: - Daily twist

    static func twist(_ s: GameState) -> DailyTwist? {
        guard mode(s) == .daily else { return nil }
        return s.twist.flatMap(DailyTwist.init(rawValue:))
    }

    static func applyTwist(_ s: inout GameState) {
        let t = DailyTwist.of(seed: s.seed)
        s.twist = t.rawValue
        switch t {
        case .loaded:
            s.cash += 10_000
            s.loans.append(Loan(id: s.nextID, lender: 4, principal: 10_000, rate: Catalog.lenders[4].rate,
                                startDay: s.day, due: s.day + Catalog.lenders[4].term, term: Catalog.lenders[4].term))
            s.nextID += 1
        case .snitchWeek:
            s.informantPrice = s.informantPrice.map { max(10, $0 / 2 / 10 * 10) }
        default: break
        }
    }

    /// Police multiplier from today's twist and any city event here.
    static func policeFactor(_ s: GameState) -> Double {
        var f = 1.0
        switch twist(s) {
        case .policeStrike: f *= 0.5
        case .crackdown: f *= 1.4
        default: break
        }
        for e in activeEvents(s, city: s.city) { f *= CityEventKind(e.kind)?.police ?? 1 }
        return f
    }

    static func muggingFactor(_ s: GameState) -> Double {
        var f = 1.0
        for e in activeEvents(s, city: s.city) { f *= CityEventKind(e.kind)?.mugging ?? 1 }
        if let r = s.rival, (r.bountyUntil ?? 0) >= s.day { f *= 1.7 }
        return f
    }

    // MARK: - City events

    struct CityEventKind {
        let id: String
        let title: String
        let symbol: String
        let blurb: String
        /// Goods by index and the percentage their price moves while it runs.
        let goods: [(Int, Int)]
        let police: Double
        let mugging: Double
        let days: ClosedRange<Int>

        init?(_ id: String) {
            guard let k = Self.all.first(where: { $0.id == id }) else { return nil }
            self = k
        }

        private init(id: String, title: String, symbol: String, blurb: String, goods: [(Int, Int)], police: Double = 1, mugging: Double = 1, days: ClosedRange<Int>) {
            self.id = id; self.title = title; self.symbol = symbol; self.blurb = blurb
            self.goods = goods; self.police = police; self.mugging = mugging; self.days = days
        }

        // Goods: 0 Cocaine, 1 Crack, 2 Ecstasy, 3 Hashish, 4 Heroin, 5 Ice, 6 Kat, 7 LSD, 8 MDA, 9 Morphine, 10 Mushrooms, 11 Peyote, 12 Pot, 13 Speed
        static let all: [CityEventKind] = [
            .init(id: "festival", title: "Music Festival", symbol: "music.mic",
                  blurb: "Three stages, sixty thousand people and one portaloo that works. Pills, acid, MDA and mushrooms sell for far more.",
                  goods: [(2, 45), (7, 40), (8, 45), (10, 35)], police: 1.2, days: 3...4),
            .init(id: "dockstrike", title: "Dock Strike", symbol: "shippingbox.fill",
                  blurb: "Nothing’s coming off the boats. Cocaine, heroin and morphine dry up and the price goes with them.",
                  goods: [(0, 40), (4, 40), (9, 35)], days: 3...4),
            .init(id: "crackdown", title: "Police Operation", symbol: "light.beacon.max.fill",
                  blurb: "A named operation, a press conference and a lot of overtime. Stops are twice as likely; everything costs more on the street.",
                  goods: [(13, 15), (0, 15), (12, 15), (1, 15)], police: 2.0, days: 2...3),
            .init(id: "freshers", title: "Freshers’ Week", symbol: "graduationcap.fill",
                  blurb: "Forty thousand students with loan money and no sense. Weed, pills and acid fly out.",
                  goods: [(12, 35), (2, 40), (7, 30)], days: 3...4),
            .init(id: "heatwave", title: "Heatwave", symbol: "sun.max.fill",
                  blurb: "Thirty-two degrees and every park is a party. Weed and MDA up; tempers too, so watch your back.",
                  goods: [(12, 30), (8, 30)], mugging: 1.4, days: 2...3),
            .init(id: "royal", title: "Royal Visit", symbol: "crown.fill",
                  blurb: "Bunting, barriers and coppers on every corner. Keep your head down or leave town.",
                  goods: [], police: 1.8, days: 2...2),
            .init(id: "glut", title: "Market Flooded", symbol: "arrow.down.circle.fill",
                  blurb: "Someone’s dumped a warehouse on the street. Cocaine, speed and crack going cheap: buy here, sell elsewhere.",
                  goods: [(0, -40), (13, -40), (1, -35)], days: 2...3),
            .init(id: "drought", title: "Drought", symbol: "drop.triangle.fill",
                  blurb: "A big supplier’s been lifted. Everything is scarce and dear; bring stock in and name your price.",
                  goods: [(0, 25), (4, 25), (2, 25), (12, 25), (13, 25), (3, 25)], days: 2...3),
        ]
    }

    static func activeEvents(_ s: GameState, city: Int) -> [CityEvent] {
        (s.cityEvents ?? []).filter { $0.city == city && $0.starts <= s.day && $0.ends >= s.day }
    }

    static func upcomingEvents(_ s: GameState) -> [CityEvent] {
        (s.cityEvents ?? []).filter { $0.ends >= s.day }.sorted { $0.starts < $1.starts }
    }

    static func describe(_ e: CityEvent, today: Int) -> String {
        let kind = CityEventKind(e.kind)
        let city = Catalog.cities[e.city].name
        let when = e.starts > today ? (e.starts == today + 1 ? "from tomorrow" : "from day \(e.starts)") : e.ends == today ? "last day today" : "until day \(e.ends)"
        return "\(city): \(kind?.title ?? e.kind), \(when)"
    }

    /// Overnight: starts events due today, and maybe announces a new one two nights out.
    static func tickCityEvents(_ s: inout GameState, ticker: inout [String]) {
        guard mode(s) != .tutorial else { return }
        var list = (s.cityEvents ?? []).filter { $0.ends >= s.day - 1 }
        for e in list where e.starts == s.day {
            guard let kind = CityEventKind(e.kind) else { continue }
            for (good, pct) in kind.goods {
                applyShock(&s, city: e.city, good: good, pct: pct)
                s.events.append(ActiveEvent(city: e.city, good: good, pct: pct / 2, startsDay: s.day + 1, daysLeft: e.ends - e.starts, title: kind.title))
            }
            ticker.append("\(Catalog.cities[e.city].name.uppercased()): \(kind.title.uppercased()) STARTS TODAY. \(kind.blurb)")
        }
        let pending = list.filter { $0.starts > s.day }.count
        let chance = twist(s) == .busyCalendar ? 0.8 : 0.3
        if pending < 2, s.day + 2 < s.maxDay, s.rng.chance(chance) {
            let cities = accessibleCities(s)
            let busy = Set(list.map(\.city))
            let free = cities.filter { !busy.contains($0) }
            if !free.isEmpty {
                let city = free[s.rng.int(0, free.count - 1)]
                let kind = CityEventKind.all[s.rng.int(0, CityEventKind.all.count - 1)]
                let start = s.day + 2
                let length = s.rng.int(kind.days.lowerBound, kind.days.upperBound)
                let e = CityEvent(kind: kind.id, city: city, starts: start, ends: min(s.maxDay, start + length - 1))
                list.append(e)
                ticker.append("COMING UP · \(Catalog.cities[city].name.uppercased()): \(kind.title.uppercased()) FROM DAY \(start). \(kind.blurb)")
            }
        }
        s.cityEvents = list
    }

    // MARK: - Callers who remember

    static func contactRecord(_ s: GameState, _ id: Int) -> ContactRecord? {
        s.contactBook?.first { $0.id == id }
    }

    static func updateContact(_ s: inout GameState, _ id: Int, _ change: (inout ContactRecord) -> Void) {
        var book = s.contactBook ?? []
        if let i = book.firstIndex(where: { $0.id == id }) { change(&book[i]) } else {
            var r = ContactRecord(id: id)
            change(&r)
            book.append(r)
        }
        s.contactBook = book
    }

    /// Each contact is naturally more or less reliable (fixed for the game); their record moves it.
    static func contactTrust(_ s: GameState, _ id: Int) -> Double {
        var r = SplitMix(seed: s.seed ^ UInt64(id &* 7_919 &+ 31))
        let base = 0.35 + Double(r.next() % 40) / 100
        let rec = contactRecord(s, id)
        return clamp(base + Double(rec?.right ?? 0) * 0.06 - Double(rec?.wrong ?? 0) * 0.05, 0.2, 0.9)
    }

    /// What a contact charges, and what they open with, given your history.
    static func contactPitch(_ s: inout GameState, _ id: Int) -> (fee: Int, line: String) {
        let rec = contactRecord(s, id)
        var fee = s.rng.int(4, 18) * 10
        let name = Press.randomContacts[id].name
        let pool: [String]
        if (rec?.stiffed ?? 0) > 0 {
            fee *= 2
            pool = Press.contactBitter
        } else if rec?.last == 1 {
            fee = fee * 3 / 2 / 10 * 10
            pool = Press.contactSmug
        } else if rec?.last == -1 {
            fee = max(20, fee * 2 / 3 / 10 * 10)
            pool = Press.contactSorry
        } else if (rec?.paid ?? 0) > 0 {
            pool = Press.contactRegular
        } else {
            return (fee, Press.randomContacts[id].line)
        }
        let line = pool[s.rng.int(0, pool.count - 1)].replacingOccurrences(of: "{who}", with: name.components(separatedBy: " ").first ?? name)
        return (fee, line)
    }

    static func trackRecord(_ s: GameState, _ call: IncomingCall) -> String? {
        guard call.caller == 3, let id = call.contact, let r = contactRecord(s, id), r.right + r.wrong + r.stiffed > 0 else { return nil }
        var parts: [String] = []
        if r.right + r.wrong > 0 { parts.append("\(r.right) right · \(r.wrong) wrong") }
        if r.stiffed > 0 { parts.append("you stiffed them") }
        return parts.joined(separator: " · ")
    }

    // MARK: - The rival's story

    static func grudge(_ s: GameState) -> Int { s.rival?.grudge ?? 0 }

    static func raiseGrudge(_ s: inout GameState, _ amount: Int) {
        guard var r = s.rival, !r.beaten, r.truce != true else { return }
        r.grudge = min(100, max(0, (r.grudge ?? 0) + amount))
        s.rival = r
    }

    static func grudgeWord(_ g: Int) -> String {
        g >= 70 ? "Wants you dead" : g >= 45 ? "At war" : g >= 20 ? "Watching you" : "Barely knows you"
    }

    /// Overnight: the rival makes themselves known, hits back when the grudge runs high, and calls a final meeting.
    static func rivalStory(_ s: inout GameState, lines: inout [String]) {
        guard var r = s.rival, !r.beaten, r.truce != true, mode(s) != .tutorial, s.over == nil else { return }
        let stage = r.stage ?? 0
        let g = r.grudge ?? 0
        if stage == 0, s.day >= 5 || g >= 20 {
            r.stage = 1
            s.rival = r
            let card = Press.rivalCards[s.rng.int(0, Press.rivalCards.count - 1)].replacingOccurrences(of: "{rival}", with: r.name)
            lines.append(card)
            return
        }
        guard stage >= 1 else { return }

        // The meeting: once the rival is cornered or time is running out, and they hate you enough.
        if r.showdown == nil, g >= 50, s.day >= 8, s.day < s.maxDay - 1, r.cities.count <= 2 || s.day >= s.maxDay - 6,
           s.dilemma == nil, s.encounters.isEmpty, s.rng.chance(0.5) {
            r.showdown = false
            s.rival = r
            let truce = truceCost(s)
            s.dilemma = Dilemma(kind: "showdown", title: "\(r.name) wants a meeting",
                                text: "A note under your door: a car park, midnight, come alone. \(r.name) is done with skirmishes. One way or another, this ends.",
                                options: ["Go, and bring trouble", "Grass them up instead", "Offer a truce · \(Money.gbp(truce))"],
                                details: ["Win and they’re finished. Lose and it costs you", "About 60% the police get them first. Heat +15", "They keep their cities; the war stops"],
                                symbol: "car.side.fill", values: [truce])
            return
        }

        // Retaliation.
        guard g >= 40, s.rng.chance(0.22 + Double(g - 40) / 200) else { return }
        r.stage = max(stage, 2)
        r.grudge = max(0, g - 18)
        s.rival = r
        var options = ["smear", "bounty"]
        let stocked = Catalog.cities.indices.filter { $0 != s.city && vaultUsed(s, $0) > 0 }
        if !stocked.isEmpty { options.append("torch") }
        if s.shipments.contains(where: { $0.landed != true && !$0.intercepted }) { options.append("hijack") }
        switch options[s.rng.int(0, options.count - 1)] {
        case "torch":
            let c = stocked[s.rng.int(0, stocked.count - 1)]
            var lost = 0
            for g in s.vault[c].indices where s.vault[c][g] > 0 {
                let burnt = (s.vault[c][g] + 1) / 2
                lost += burnt * s.markets[c].price[g]
                s.vault[c][g] -= burnt
            }
            record(&s, -lost, "\(r.name) torched your \(Catalog.cities[c].name) lock-up")
            lines.append("RIVAL: \(r.name)’s people torched your lock-up in \(Catalog.cities[c].name). About half of what was inside, \(Money.gbp(lost)) of stock, is ash.")
        case "hijack":
            if let i = s.shipments.firstIndex(where: { $0.landed != true && !$0.intercepted }) {
                s.shipments[i].fate = "stolen"
                s.shipments[i].intercepted = true
                lines.append("RIVAL: word is \(r.name) knows about your crate to \(Catalog.cities[s.shipments[i].to].name). Don’t expect it to arrive.")
            }
        case "bounty":
            r.bountyUntil = s.day + 2
            s.rival = r
            lines.append("RIVAL: \(r.name) has put a price on your head. Every chancer in town is looking for you for the next two nights.")
        default:
            s.heat = min(100, s.heat + 12)
            lines.append("RIVAL: an anonymous caller gave the police your description and your favourite chippy. Heat +12. You can guess who.")
        }
    }

    static func truceCost(_ s: GameState) -> Int {
        max(8_000, min(60_000, netWorth(s) / 8)) / 500 * 500
    }

    /// Settles the meeting. Returns the result card.
    static func resolveShowdown(_ s: inout GameState, option: Int, cost: Int) throws -> (title: String, text: String, good: Bool, amount: Int?) {
        guard var r = s.rival else { return ("Nobody came", "The car park is empty.", true, nil) }
        switch option {
        case 0:
            var t = trouble(&s, attacker: 4)
            t.crew = r.name
            t.showdown = true
            t.handOver = max(t.handOver, min(s.cash, cost))
            t.why = "You went to meet \(r.name). So did everyone they’ve ever paid."
            s.encounters.append(.trouble(t))
            return ("Midnight", "Headlights in the car park. Doors open. Nobody brought flowers.", false, nil)
        case 1:
            s.heat = min(100, s.heat + 15)
            if s.rng.chance(0.6) {
                r.cities = []
                r.beaten = true
                s.rival = r
                changeRespect(&s, -4)
                award(&s, "rival_beaten")
                return ("Lifted", "At midnight the car park fills with blue lights, and none of them are for you. \(r.name) is finished. The street knows who made the call. Respect −4, heat +15.", true, nil)
            }
            r.grudge = 100
            s.rival = r
            return ("They knew", "The police raid an empty car park. \(r.name) knows exactly who called them. Heat +15, and they want you dead.", false, nil)
        default:
            guard s.cash >= cost else { throw Failure.notEnoughCash }
            s.cash -= cost
            r.truce = true
            r.grudge = 0
            s.rival = r
            s.rivalPaid = nil
            record(&s, -cost, "Truce with \(r.name)")
            return ("Truce", "You shake on it over a cold coffee. \(r.name) keeps their cities, you keep your kneecaps, and the war is over.", true, -cost)
        }
    }

    /// One line on how things stand with the rival, for the case file.
    static func rivalSummary(_ s: GameState) -> String? {
        guard let r = s.rival else { return nil }
        if r.beaten { return "\(r.name): finished" }
        if r.truce == true { return "\(r.name): truce" }
        return "\(r.name): \(r.cities.count) \(r.cities.count == 1 ? "city" : "cities"), \(grudgeWord(r.grudge ?? 0).lowercased())"
    }
}

extension Engine {
    /// The big word on the case file.
    static func verdictWord(_ over: GameOver, good: Bool) -> String {
        if over.died { return "FLATLINED." }
        switch over.ending {
        case "quit": return "BOTTLED IT."
        case "spain": return good ? "RETIRED." : "BUSTED."
        case "fled": return "GONE."
        case "grass": return "PROTECTED."
        case "kingpin": return "KINGPIN."
        case "toppled": return "TOPPLED."
        case "fledfail": return "CAUGHT."
        default: return good ? "CASE CLOSED." : "BUSTED."
        }
    }

    static func endingSymbol(_ e: Ending) -> String {
        switch e {
        case .spain: "sun.horizon.fill"
        case .score: "suitcase.fill"
        case .flee: "airplane.departure"
        case .grass: "bird.fill"
        case .kingpin: "crown.fill"
        case .walk: "figure.walk"
        }
    }
}

// MARK: Skint, and what NOIRNET smells on the wind

extension Engine {
    /// Properly broke: can't afford a single unit of anything here, nothing in the bag, the bank or any stash.
    static func isSkint(_ s: GameState) -> Bool {
        guard s.over == nil, s.pendingEnding != true, mode(s) != .ironman, mode(s) != .tutorial else { return false }
        guard carried(s) == 0, s.bank == 0, !s.vault.contains(where: { $0.contains { $0 > 0 } }) else { return false }
        guard s.markets.indices.contains(s.city), let cheapest = s.markets[s.city].price.filter({ $0 > 0 }).min() else { return false }
        return s.cash < cheapest
    }

    /// The first lender who'll still take your call, and a sensible amount to get you trading again.
    static func skintOffer(_ s: GameState) -> (lender: Int, amount: Int)? {
        guard let l = Catalog.lenders.first(where: { l in !s.loans.contains { $0.lender == l.id } }) else { return nil }
        let cheapest = s.markets[s.city].price.filter { $0 > 0 }.min() ?? 500
        let want = max(2_000, ((cheapest * 12) / 500 + 1) * 500)
        return (l.id, min(lenderLimit(s, l), want))
    }

    static func skintWarning(_ s: GameState, lender: Int, amount: Int) -> String {
        let l = Catalog.lenders[lender]
        let lines = [
            "Your wallet is emptier than a copper’s notebook. {name} will lend you {amount}. The paperwork is a handshake, the interest is {rate}%, and the late fee is your kneecaps.",
            "Skint. {name} offers {amount} with a smile that has a few gaps in it. Pay it back by day {day}, or learn some new ways to say “ouch”.",
            "{name} says it’s a loan, not a gift. He says it twice, slowly, while holding a hammer. {amount}, due day {day}, {rate}% on top.",
            "You can’t afford a single bag of anything. {name} can fix that: {amount} now, {rate}% interest, and a lifelong fear of the doorbell.",
            "Good news: {name} believes in you. Bad news: he believes in you to the tune of {amount} at {rate}%, and he knows where your nan lives.",
        ]
        return lines[(s.day + lender) % lines.count]
            .replacingOccurrences(of: "{name}", with: l.name)
            .replacingOccurrences(of: "{amount}", with: Money.gbp(amount))
            .replacingOccurrences(of: "{rate}", with: "\(Int(l.rate * 100))")
            .replacingOccurrences(of: "{day}", with: "\(s.day + l.term)")
    }

    /// A cheeky NOIRNET hint at what's waiting outside, instead of a dry alert.
    static func noirnetHint(_ s: GameState, _ e: Encounter) -> String {
        func pick(_ a: [String]) -> String { a[(s.day * 7 + s.city) % a.count] }
        switch e {
        case .police(let p) where p.airport:
            return pick(["the sniffer dog at arrivals looks very, very pleased to see you.",
                         "a customs officer is snapping on a rubber glove. slowly. while making eye contact.",
                         "faint whiff of bacon by passport control. it isn’t the café."])
        case .police:
            return pick(["faint whiff of bacon in the air. somebody’s frying, and it isn’t breakfast.",
                         "oink oink. a pair of very shiny boots just stopped walking.",
                         "blue lights bouncing off a shop window. probably a disco. probably.",
                         "someone round the corner just said “evening all” with a straight face.",
                         "smells like a full english out there. hold the eggs. the pigs are about."])
        case .trouble(let t):
            if t.payback != nil {
                return "someone’s been asking for you by name. and surname. and your mum’s postcode."
            }
            if t.crew != nil || t.attacker >= 4 {
                return pick(["a car with no number plate has done three laps of the block. slowly.",
                             "the local crew are leaning on a wall like they own it. they might."])
            }
            switch t.attacker {
            case 0: return pick(["someone outside is asking everyone for “a quid for the bus”. the bus stopped running in 2009.",
                                 "a twitchy bloke in one sock is eyeing up your pockets."])
            case 1: return pick(["a gang of lads in matching tracksuits, sharing one can of cider and a plan.",
                                 "smells of lynx africa and bad decisions. lads incoming."])
            case 2: return pick(["four hoods, zero smiles. they’ve stopped pretending to wait for a taxi.",
                                 "somebody’s knuckles are cracking. lots of somebodies."])
            default: return pick(["the alley’s gone very quiet. lots of footsteps, no voices.",
                                  "a whole firm is coming down the road, and they didn’t bring a ball."])
            }
        case .collector(let c):
            let name = s.loans.first(where: { $0.id == c.loan }).map { Catalog.lenders[$0.lender].name } ?? "your lender"
            return pick(["\(name.lowercased()) doesn’t send reminder letters. there’s a knock at the door.",
                         "a heavy van just parked outside. \(name.lowercased()) wants a word. several, actually."])
        }
    }
}
