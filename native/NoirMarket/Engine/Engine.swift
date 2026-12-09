import Foundation

/// All game rules. Pure functions over `GameState`, deterministic for a given seed.
enum Engine {
    enum Failure: Error, Equatable, LocalizedError {
        case notEnoughCash, noSpace, noStock, nothingToSell, locked, busy, invalid(String)
        var errorDescription: String? {
            switch self {
            case .notEnoughCash: "Not enough cash."
            case .noSpace: "No room to carry that."
            case .noStock: "Nobody’s selling that much."
            case .nothingToSell: "You’re not holding any."
            case .locked: "That city needs the full game."
            case .busy: "Deal with what’s in front of you first."
            case .invalid(let why): why
            }
        }
    }

    // MARK: Setup

    static func setUp(_ s: inout GameState) {
        s.markets = Catalog.cities.map { city in
            var m = Market(price: [], supply: [], previous: [])
            for g in Catalog.goods {
                let p = Int(s.rng.uniform(Double(g.low), Double(g.high)) * city.factor(for: g.id))
                m.price.append(max(1, p))
                m.previous.append(max(1, p))
                m.supply.append(s.rng.int(80, 900))
            }
            return m
        }
        rollInformants(&s)
        s.story = newStory(&s)
        s.ticker = [headline(&s, city: s.city)]
        s.stats.bestWorth = netWorth(s)
    }

    // MARK: Derived values

    static func accessible(_ s: GameState, _ city: Int) -> Bool {
        s.fullAccess || city < Catalog.freeCityCount
    }

    static func accessibleCities(_ s: GameState) -> [Int] {
        Catalog.cities.indices.filter { accessible(s, $0) }
    }

    static func capacity(_ s: GameState) -> Int {
        Catalog.baseCarry + s.bags.reduce(0) { $0 + Catalog.bags[$1].slots } - (twist(s) == .smallPockets ? 10 : 0)
    }

    static func carried(_ s: GameState) -> Int { s.carry.reduce(0, +) }
    static func space(_ s: GameState) -> Int { capacity(s) - carried(s) }
    static func vaultCapacity(_ s: GameState, _ city: Int) -> Int { Catalog.vaultLevels[s.vaultLevel[city]].capacity }
    static func vaultUsed(_ s: GameState, _ city: Int) -> Int { s.vault[city].reduce(0, +) }
    static func hasWeapons(_ s: GameState) -> Bool { s.weapons.contains { $0 > 0 } }

    static func bestWeapon(_ s: GameState) -> Weapon? {
        Catalog.weapons.filter { s.weapons[$0.id] > 0 }.max { $0.win < $1.win }
    }

    static func payoff(_ loan: Loan, day: Int) -> Int {
        let full = Int((Double(loan.principal) * loan.rate).rounded())
        let minimum = max(1, Int((Double(full) * 0.10).rounded()))
        let elapsed = day - loan.startDay
        let accrued = elapsed <= 0 ? minimum : max(minimum, Int((Double(full) * Double(elapsed) / Double(loan.term)).rounded()))
        return loan.principal + min(full, accrued)
    }

    static func debt(_ s: GameState) -> Int { s.loans.reduce(0) { $0 + payoff($1, day: s.day) } }

    static func lenderLimit(_ s: GameState, _ lender: Lender) -> Int {
        var limit = Double(lender.limit)
        if s.rep >= 51 { limit *= 1.25 }
        if s.rep >= 81 { limit *= 1.5 }
        return Int(limit)
    }

    static func netWorth(_ s: GameState) -> Int {
        var worth = s.cash + s.bank
        let here = s.markets[s.city]
        for g in Catalog.goods.indices {
            worth += s.carry[g] * here.price[g]
            for c in Catalog.cities.indices { worth += s.vault[c][g] * s.markets[c].price[g] }
        }
        for ship in s.shipments where !ship.intercepted {
            for g in ship.goods.indices { worth += ship.goods[g] * s.markets[ship.to].price[g] }
        }
        for w in Catalog.weapons { worth += s.weapons[w.id] * w.price / 2 }
        for b in s.businesses ?? [] { worth += Catalog.businesses[b].price * 6 / 10 }
        return worth - debt(s)
    }

    static func fare(_ s: GameState, to dest: Int) -> Int {
        let from = Catalog.cities[s.city], to = Catalog.cities[dest]
        var r = SplitMix(seed: s.seed ^ UInt64(s.day * 10_007 + s.city * 131 + dest))
        let base = 40 + from.distanceKm(to: to) * 0.34 + (from.needsFlight(to: to) ? 60 : 0)
        let jitter = 0.9 + Double(r.next() % 1000) / 1000 * 0.3
        let perkFactor = perk(s) == .student ? 0.6 : 1.0
        return max(20, Int((base * jitter * perkFactor / 10).rounded()) * 10)
    }

    /// Price after slippage for trading `qty` against local supply.
    static func impact(qty: Int, supply: Int) -> Double {
        min(0.45, Double(qty) / Double(qty + supply + 150) * 0.9)
    }

    static func buyQuote(_ s: GameState, good: Int, qty: Int) -> Int {
        let m = s.markets[s.city]
        let i = impact(qty: qty, supply: m.supply[good])
        // Respected buyers get a few percent off; nobodies pay over the odds.
        return Int((Double(m.price[good]) * Double(qty) * (1 + i / 2) * (1 - respect(s) * 0.05)).rounded())
    }

    static func sellQuote(_ s: GameState, good: Int, qty: Int) -> Int {
        let m = s.markets[s.city]
        let i = impact(qty: qty, supply: m.supply[good])
        // The rival dealer undercuts you in any city they run.
        let competition = rivalHolds(s, s.city) ? 0.9 : 1.0
        return Int((Double(m.price[good]) * Double(qty) * (1 - i / 2) * (1 + respect(s) * 0.05) * competition).rounded())
    }

    static func maxBuy(_ s: GameState, good: Int) -> Int {
        let m = s.markets[s.city]
        var hi = min(space(s), m.supply[good])
        var lo = 0
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if buyQuote(s, good: good, qty: mid) <= s.cash { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    static func doctorPrice(_ s: GameState, points: Int) -> Int { points * (120 + s.day * 12) }

    // MARK: Trading

    static func buy(_ s: inout GameState, good: Int, qty: Int) throws {
        try idle(s)
        guard qty > 0 else { throw Failure.invalid("Pick a quantity.") }
        guard qty <= s.markets[s.city].supply[good] else { throw Failure.noStock }
        guard qty <= space(s) else { throw Failure.noSpace }
        let cost = buyQuote(s, good: good, qty: qty)
        guard cost <= s.cash else { throw Failure.notEnoughCash }
        let i = impact(qty: qty, supply: s.markets[s.city].supply[good])
        s.cash -= cost
        s.carry[good] += qty
        s.carryCost[good] += cost
        s.markets[s.city].supply[good] -= qty
        s.markets[s.city].price[good] = max(1, Int(Double(s.markets[s.city].price[good]) * (1 + i * 0.6)))
        s.stats.unitsBought += qty
        traded(&s, value: cost)
        s.notice = "Bought \(qty) \(Catalog.goods[good].name) for \(Money.gbp(cost))."
    }

    static func sell(_ s: inout GameState, good: Int, qty: Int) throws {
        try idle(s)
        guard qty > 0, qty <= s.carry[good] else { throw Failure.nothingToSell }
        let value = sellQuote(s, good: good, qty: qty)
        let i = impact(qty: qty, supply: s.markets[s.city].supply[good])
        let basis = s.carryCost[good] * qty / s.carry[good]
        s.carryCost[good] -= basis
        s.carry[good] -= qty
        s.cash += value
        s.markets[s.city].supply[good] += qty
        s.markets[s.city].price[good] = max(1, Int(Double(s.markets[s.city].price[good]) * (1 - i * 0.8)))
        s.stats.unitsSold += qty
        s.stats.biggestSale = max(s.stats.biggestSale, value)
        traded(&s, value: value)
        if qty >= 40 { s.heat = min(100, s.heat + qty / 40) }
        addDirty(&s, value)
        raiseTurf(&s, by: max(1, qty / 6 + value / 15_000))
        if rivalHolds(s, s.city), value >= 2_000 { raiseGrudge(&s, 2) }
        let profit = value - basis
        record(&s, profit, "Sold \(qty) \(Catalog.goods[good].name) in \(Catalog.cities[s.city].name)")
        award(&s, "first_sale")
        if value >= 50_000 { award(&s, "big_sale") }
        if profit >= 10_000 { s.lastBigWin = profit }
        s.notice = "Sold \(qty) \(Catalog.goods[good].name) for \(Money.gbp(value)). " +
            (profit >= 0 ? "\(Money.gbp(profit)) clean profit." : "A \(Money.gbp(-profit)) loss. It happens.")
    }

    private static func traded(_ s: inout GameState, value: Int) {
        s.tradedToday = true
        // Rep from trading is capped per day so it cannot be farmed with one-unit trades.
        if value >= 1_000, s.repFromTradesToday < 3 {
            s.repFromTradesToday += 1
            s.rep = min(100, s.rep + 1)
        }
    }

    // MARK: Stash

    static func stash(_ s: inout GameState, good: Int, qty: Int) throws {
        try idle(s)
        guard qty > 0, qty <= s.carry[good] else { throw Failure.nothingToSell }
        guard vaultUsed(s, s.city) + qty <= vaultCapacity(s, s.city) else { throw Failure.invalid("The lock-up is full.") }
        let basis = s.carryCost[good] * qty / s.carry[good]
        s.carryCost[good] -= basis
        s.carry[good] -= qty
        s.vault[s.city][good] += qty
    }

    static func retrieve(_ s: inout GameState, good: Int, qty: Int) throws {
        try idle(s)
        guard qty > 0, qty <= s.vault[s.city][good] else { throw Failure.nothingToSell }
        guard qty <= space(s) else { throw Failure.noSpace }
        s.vault[s.city][good] -= qty
        s.carry[good] += qty
        s.carryCost[good] += qty * s.markets[s.city].price[good]
    }

    static func upgradeVault(_ s: inout GameState) throws {
        try idle(s)
        let next = s.vaultLevel[s.city] + 1
        guard next < Catalog.vaultLevels.count else { throw Failure.invalid("Already a fortress.") }
        let cost = Catalog.vaultLevels[next].cost
        guard s.cash >= cost else { throw Failure.notEnoughCash }
        s.cash -= cost
        s.vaultLevel[s.city] = next
    }

    /// Sends stock ahead to another city's depot, taking it from your bag first, then your lock-up.
    /// It arrives overnight and waits there until you come and collect it.
    static func ship(_ s: inout GameState, goods: [Int], to dest: Int) throws {
        try idle(s)
        guard dest != s.city else { throw Failure.invalid("Pick somewhere else.") }
        guard accessible(s, dest) else { throw Failure.locked }
        let units = goods.reduce(0, +)
        guard units > 0 else { throw Failure.invalid("Nothing to ship.") }
        for g in goods.indices where goods[g] > s.carry[g] + s.vault[s.city][g] { throw Failure.nothingToSell }
        let cost = shippingCost(s, goods: goods, to: dest)
        guard s.cash >= cost else { throw Failure.notEnoughCash }
        s.cash -= cost
        for g in goods.indices where goods[g] > 0 {
            let fromBag = min(goods[g], s.carry[g])
            if fromBag > 0 {
                s.carryCost[g] -= s.carryCost[g] * fromBag / s.carry[g]
                s.carry[g] -= fromBag
            }
            s.vault[s.city][g] -= goods[g] - fromBag
        }
        // Decide the crate's luck now; it is revealed on arrival or at collection.
        let risk = interceptionRisk(s, to: dest)
        let u = s.rng.unit()
        let fate = u < risk * 0.35 ? "stolen" : u < risk * 0.65 ? "tipped" : u < risk ? "skimmed" : "clean"
        s.shipments.append(Shipment(id: s.nextID, from: s.city, to: dest, goods: goods, arrives: s.day + 1,
                                    intercepted: fate == "stolen", fate: fate, landed: false))
        s.nextID += 1
        s.stats.shipmentsSent += 1
        award(&s, "first_ship")
        if !(s.shippedTo ?? []).contains(dest) { s.shippedTo = (s.shippedTo ?? []) + [dest] }
        if Set(s.shippedTo ?? []).union([s.city]).count >= Catalog.cities.count - 1 { award(&s, "every_city") }
        s.notice = "\(units) units on the overnight run to \(Catalog.cities[dest].name). They’ll wait at the depot till you get there."
    }

    /// Picks up a landed shipment at the current city's depot. Some depots have company.
    static func collect(_ s: inout GameState, shipment id: Int) throws {
        try idle(s)
        guard let i = s.shipments.firstIndex(where: { $0.id == id }) else { throw Failure.invalid("No such shipment.") }
        let ship = s.shipments[i]
        guard ship.to == s.city, ship.landed == true else { throw Failure.invalid("That shipment isn’t here.") }
        var goods = ship.goods
        var taken = 0
        for g in goods.indices where goods[g] > 0 {
            let toBag = min(goods[g], space(s))
            s.carry[g] += toBag
            s.carryCost[g] += toBag * s.markets[ship.from].price[g]
            goods[g] -= toBag
            let toVault = min(goods[g], vaultCapacity(s, s.city) - vaultUsed(s, s.city))
            s.vault[s.city][g] += toVault
            goods[g] -= toVault
            taken += toBag + toVault
        }
        if goods.reduce(0, +) > 0 {
            s.shipments[i].goods = goods
            s.notice = "Collected \(taken) units. The rest waits at the depot until you have room."
        } else {
            s.shipments.remove(at: i)
            s.notice = "Collected \(taken) units from the \(Catalog.cities[s.city].name) depot."
        }
        if ship.fate == "tipped" {
            var stop = policeStop(&s, airport: false)
            stop.depot = true
            s.encounters.append(.police(stop))
            s.notice = "Somebody tipped them off. They were waiting at the depot."
        }
    }

    /// Everything you carry goes into this city's lock-up, as far as it fits.
    static func stashAll(_ s: inout GameState) {
        for g in s.carry.indices where s.carry[g] > 0 {
            let room = vaultCapacity(s, s.city) - vaultUsed(s, s.city)
            let q = min(room, s.carry[g])
            guard q > 0 else { break }
            s.carryCost[g] -= s.carryCost[g] * q / s.carry[g]
            s.carry[g] -= q
            s.vault[s.city][g] += q
        }
    }

    /// Bins the lot: stock and hardware.
    static func dumpAll(_ s: inout GameState) {
        s.carry = s.carry.map { _ in 0 }
        s.carryCost = s.carryCost.map { _ in 0 }
        s.weapons = s.weapons.map { _ in 0 }
        s.notice = "Everything goes in a skip behind the station. You fly clean, and poorer."
    }

    static func shippingCost(_ s: GameState, goods: [Int], to dest: Int) -> Int {
        var value = 0
        for g in goods.indices { value += goods[g] * s.markets[s.city].price[g] }
        let km = Catalog.cities[s.city].distanceKm(to: Catalog.cities[dest])
        let cost = Int((Double(value) * 0.05).rounded(.up)) + 150 + Int(km / 2)
        var c = perk(s) == .docker ? cost * 7 / 10 : cost
        if hasCrew(s, 0) { c = c * 3 / 4 }
        return c
    }

    static func interceptionRisk(_ s: GameState, to dest: Int) -> Double {
        let flight = Catalog.cities[s.city].needsFlight(to: Catalog.cities[dest])
        let risk = min(0.45, 0.10 + Double(s.heat) / 350 + (flight ? 0.06 : 0))
        return (perk(s) == .docker ? risk * 0.4 : risk) * (hasCrew(s, 0) ? 0.6 : 1)
    }

    // MARK: Finance

    static func deposit(_ s: inout GameState, _ amount: Int) throws {
        try idle(s)
        guard amount > 0, amount <= s.cash else { throw Failure.notEnoughCash }
        s.cash -= amount; s.bank += amount
    }

    static func withdraw(_ s: inout GameState, _ amount: Int) throws {
        try idle(s)
        guard amount > 0, amount <= s.bank else { throw Failure.invalid("The bank won’t give you money you don’t have.") }
        s.bank -= amount; s.cash += amount
    }

    static func borrow(_ s: inout GameState, lender: Int, amount: Int) throws {
        try idle(s)
        let l = Catalog.lenders[lender]
        guard mode(s) != .ironman else { throw Failure.invalid("Ironman. Nobody lends to you, and that’s the point.") }
        guard !s.loans.contains(where: { $0.lender == lender }) else {
            throw Failure.invalid("\(l.name) wants the last one back before he lends you another penny.")
        }
        guard amount > 0, amount <= lenderLimit(s, l) else { throw Failure.invalid("\(l.name) laughs. Then stops laughing.") }
        s.loans.append(Loan(id: s.nextID, lender: lender, principal: amount, rate: l.rate, startDay: s.day, due: s.day + l.term, term: l.term))
        s.nextID += 1
        s.cash += amount
        s.stats.loansTaken += 1
        s.notice = "\(l.name) counts out \(Money.gbp(amount)). Due back on day \(s.day + l.term)."
    }

    /// A parting word from the lender once the deal is shaken on.
    static func lenderQuip(_ s: inout GameState, lender: Int, amount: Int) -> String {
        let l = Catalog.lenders[lender]
        let due = s.day + l.term
        let lines = Press.lenderQuips[l.name] ?? Press.lenderQuips["Spammer"]!
        let line = lines[s.rng.int(0, lines.count - 1)]
        return line.replacingOccurrences(of: "{amount}", with: Money.gbp(amount)).replacingOccurrences(of: "{day}", with: "\(due)")
    }

    /// Pays towards a loan. A full payoff clears it; part payments reduce principal without touching accrued interest.
    static func repay(_ s: inout GameState, loan id: Int, amount: Int) throws {
        guard let i = s.loans.firstIndex(where: { $0.id == id }) else { throw Failure.invalid("No such loan.") }
        guard amount > 0, amount <= s.cash else { throw Failure.notEnoughCash }
        let owed = payoff(s.loans[i], day: s.day)
        let name = Catalog.lenders[s.loans[i].lender].name
        if amount >= owed {
            s.cash -= owed
            if s.loans[i].lender == 4 { award(&s, "debt_free") }
            s.loans.remove(at: i)
            s.rep = min(100, s.rep + 5)
            s.notice = "\(name) is paid in full. He almost looks disappointed."
        } else {
            let interest = owed - s.loans[i].principal
            let toPrincipal = max(0, amount - interest)
            if toPrincipal == 0 { throw Failure.invalid("That doesn’t even cover the interest (\(Money.gbp(interest))).") }
            s.cash -= amount
            // Keep accrued interest by shifting it into principal, then restart the clock fairly.
            s.loans[i].principal = owed - amount
            s.loans[i].startDay = s.day
            s.loans[i].rate = s.loans[i].rate * max(0.2, Double(s.loans[i].due - s.day) / Double(s.loans[i].term))
            s.notice = "Paid \(Money.gbp(amount)) to \(name). \(Money.gbp(s.loans[i].principal)) still owed."
        }
    }

    // MARK: Black market

    static func buyBag(_ s: inout GameState, _ id: Int) throws {
        try idle(s)
        guard !s.bags.contains(id) else { throw Failure.invalid("Already got one.") }
        let bag = Catalog.bags[id]
        guard s.cash >= bag.price else { throw Failure.notEnoughCash }
        s.cash -= bag.price
        s.bags.append(id)
    }

    static func buyWeapon(_ s: inout GameState, _ id: Int) throws {
        try idle(s)
        let w = Catalog.weapons[id]
        guard s.cash >= w.price else { throw Failure.notEnoughCash }
        s.cash -= w.price
        s.weapons[id] += 1
        s.heat = min(100, s.heat + max(1, w.heat / 3))
    }

    static func sellWeapon(_ s: inout GameState, _ id: Int) throws {
        try idle(s)
        guard s.weapons[id] > 0 else { throw Failure.nothingToSell }
        s.weapons[id] -= 1
        s.cash += Catalog.weapons[id].price / 2
    }

    static func buyPhone(_ s: inout GameState) throws {
        try idle(s)
        guard s.cash >= 500 else { throw Failure.notEnoughCash }
        s.cash -= 500
        s.phones += 1
    }

    static func heal(_ s: inout GameState, points: Int) throws {
        try idle(s)
        let pts = min(points, 100 - s.health)
        guard pts > 0 else { throw Failure.invalid("You’re as well as you’re going to get.") }
        let cost = doctorPrice(s, points: pts)
        guard s.cash >= cost else { throw Failure.notEnoughCash }
        s.cash -= cost
        s.health += pts
    }

    // MARK: Hustle

    static func rollInformants(_ s: inout GameState) {
        s.informantPrice = Catalog.informants.map { s.rng.int($0.cost.lowerBound, $0.cost.upperBound) / 10 * 10 }
        if twist(s) == .snitchWeek { s.informantPrice = s.informantPrice.map { max(10, $0 / 2 / 10 * 10) } }
        s.informantUsed = [false, false, false]
    }

    // MARK: Informant loyalty

    static func loyalty(_ s: GameState, _ id: Int) -> Int { s.loyalty?[id] ?? 50 }

    static func changeLoyalty(_ s: inout GameState, _ id: Int, _ delta: Int) {
        guard id < 3 else { return }
        var l = s.loyalty ?? [50, 50, 50]
        l[id] = min(100, max(0, l[id] + delta))
        s.loyalty = l
    }

    /// Reliability after loyalty: a loyal snitch is up to 20 points more accurate.
    static func trust(_ s: GameState, _ id: Int) -> Double {
        clamp(Catalog.informants[id].trust + Double(loyalty(s, id) - 50) / 250, 0.2, 0.98)
    }

    static func loyaltyWord(_ v: Int) -> String {
        v >= 80 ? "Loyal" : v >= 60 ? "Friendly" : v >= 40 ? "Neutral" : v >= 20 ? "Wary" : "Bitter"
    }

    static func payInformant(_ s: inout GameState, _ id: Int) throws -> Outcome {
        try idle(s)
        guard !s.informantUsed[id] else { throw Failure.invalid("They’ve said all they’re saying today.") }
        let info = Catalog.informants[id]
        let cost = s.informantPrice[id]
        guard s.cash >= cost else { throw Failure.notEnoughCash }
        s.cash -= cost
        s.informantUsed[id] = true
        s.stats.tipsBought += 1
        changeLoyalty(&s, id, 8)
        // Loyal informants don't play you.
        if s.rng.chance(info.scamChance * (1.5 - Double(loyalty(s, id)) / 100)) {
            s.rep = max(0, s.rep - 1)
            return Outcome(title: "Played", text: info.scam, good: false)
        }
        return makeTip(&s, informant: id, trust: trust(s, id), title: info.name)
    }

    /// Take the tip now and "settle up later". They remember.
    static func stiffInformant(_ s: inout GameState, _ id: Int) throws -> Outcome {
        try idle(s)
        guard !s.informantUsed[id] else { throw Failure.invalid("They’ve said all they’re saying today.") }
        s.informantUsed[id] = true
        changeLoyalty(&s, id, -30)
        return stiffed(&s, id, title: Catalog.informants[id].name)
    }

    private static func stiffed(_ s: inout GameState, _ id: Int, title: String) -> Outcome {
        var out = makeTip(&s, informant: id, trust: trust(s, id) * 0.8, title: title)
        if loyalty(s, id) < 20 {
            s.sellout = id
            out.text += " They didn’t say goodbye. That’s never a good sign."
        } else {
            out.text += " They’ll remember this."
        }
        return out
    }

    /// Every tip looks the same; only the source's reliability says how far to trust it.
    static func makeTip(_ s: inout GameState, informant: Int, trust: Double, title: String, contact: Int? = nil) -> Outcome {
        let cities = accessibleCities(s)
        let city = cities[s.rng.int(0, cities.count - 1)]
        let good = s.rng.int(0, Catalog.goods.count - 1)
        let up = s.rng.chance(0.5)
        let pct = (up ? 1 : -1) * s.rng.int(30, 60)
        if s.rng.chance(trust) {
            s.events.append(ActiveEvent(city: city, good: good, pct: pct, startsDay: s.day + 1, daysLeft: 2, title: "Tip"))
        }
        s.pendingTips = (s.pendingTips ?? []) + [PendingTip(informant: informant, contact: contact, city: city, good: good, up: up,
                                                            price: s.markets[city].price[good], due: s.day + 1)]
        let name = Catalog.goods[good].name, place = Catalog.cities[city].name
        let line = up
            ? "\(place) is about to run dry on \(name). Tomorrow the price climbs, maybe a lot."
            : "Somebody in \(place) is about to dump \(name). Tomorrow it’ll be going cheap."
        return Outcome(title: title, text: "“\(line)” Reliability: about \(Int(trust * 100))%.", good: true)
    }

    // MARK: Incoming calls

    /// Rolls whether someone rings tonight. Snitches call cheap when they're desperate; unknown numbers are a gamble.
    static func maybeCall(_ s: inout GameState) {
        let loyal = (0..<3).map { Double(loyalty(s, $0)) }
        let chance = (0.18 + loyal.reduce(0, +) / 300 * 0.12) * (twist(s) == .snitchWeek ? 2 : 1)
        guard s.call == nil, s.day < s.maxDay, mode(s) != .tutorial, s.rng.chance(chance) else { return }
        // Loyal snitches ring more; bitter ones stop calling.
        let caller = s.rng.pick(weights: loyal.map { max(0.05, $0 / 50) } + [2.0]) // 3 = someone from your contacts
        var fee: Int, trust: Double
        if caller < 3 {
            fee = max(20, s.informantPrice[caller] / 2 / 10 * 10)
            trust = Engine.trust(s, caller)
        } else {
            fee = s.rng.int(4, 18) * 10
            trust = s.rng.uniform(0.3, 0.75)
        }
        var contact: Int?
        var line: String
        if caller == 3, s.rng.chance(0.85) {
            // Someone saved in your phone; never the same one twice in a row.
            let recent = s.recentContacts ?? []
            let fresh = Press.randomContacts.indices.filter { !recent.contains($0) }
            let pick = fresh.isEmpty ? s.rng.int(0, Press.randomContacts.count - 1) : fresh[s.rng.int(0, fresh.count - 1)]
            contact = pick
            s.recentContacts = Array((recent + [pick]).suffix(10))
            // They remember you: their record sets the price, the tone and how far to trust them.
            (fee, line) = contactPitch(&s, pick)
            trust = contactTrust(s, pick)
        } else {
            let lines = Press.callOpeners[caller]
            line = lines[s.rng.int(0, lines.count - 1)]
        }
        let female = caller == 1 || (caller == 3 && s.rng.chance(0.5))
        s.call = IncomingCall(caller: caller, fee: fee, trust: trust, line: line, answered: false, female: female, contact: contact)
    }

    static func callerName(_ caller: Int, contact: Int? = nil) -> String {
        if caller < 3 { return Catalog.informants[caller].name }
        if let c = contact, Press.randomContacts.indices.contains(c) { return Press.randomContacts[c].name }
        return "Unknown number"
    }
    static func callerName(_ call: IncomingCall) -> String { callerName(call.caller, contact: call.contact) }
    static func callerTag(_ call: IncomingCall) -> String {
        if call.caller < 3 { return "INFORMANT" }
        if let c = call.contact, Press.randomContacts.indices.contains(c) { return Press.randomContacts[c].tag }
        return "NO CALLER ID"
    }

    static func answerCall(_ s: inout GameState) {
        s.call?.answered = true
    }

    static func acceptCall(_ s: inout GameState) throws -> Outcome {
        guard let call = s.call else { throw Failure.invalid("Nobody’s there.") }
        guard s.cash >= call.fee else { throw Failure.notEnoughCash }
        guard call.result == nil else { throw Failure.invalid("You’ve already paid.") }
        s.cash -= call.fee
        s.stats.tipsBought += 1
        award(&s, "answered")
        changeLoyalty(&s, call.caller, 6)
        if let c = call.contact { updateContact(&s, c) { $0.paid += 1 } }
        let known = call.contact.flatMap { contactRecord(s, $0) }.map { $0.paid > 1 && $0.stiffed == 0 } ?? false
        let outcome = call.caller == 3 && s.rng.chance(known ? 0.04 : 0.15)
            ? Outcome(title: "Dead Line", text: "You send the money. The number stops working. Somewhere, someone is buying chips with it.", good: false)
            : makeTip(&s, informant: call.caller, trust: call.trust, title: callerName(call), contact: call.contact)
        s.call?.result = outcome
        return outcome
    }

    static func declineCall(_ s: inout GameState) {
        if let call = s.call, call.result == nil { changeLoyalty(&s, call.caller, call.answered ? -6 : -3) }
        s.call = nil
    }

    /// Take a caller's tip and don't pay.
    static func stiffCall(_ s: inout GameState) throws -> Outcome {
        guard let call = s.call, call.result == nil else { throw Failure.invalid("Nobody’s there.") }
        let outcome: Outcome
        if call.caller < 3 {
            changeLoyalty(&s, call.caller, -30)
            outcome = stiffed(&s, call.caller, title: callerName(call))
        } else {
            if let c = call.contact { updateContact(&s, c) { $0.stiffed += 1 } }
            outcome = Outcome(title: "Line Dead", text: "“No money, no chat.” Click. They won’t forget that.", good: false)
        }
        s.call?.result = outcome
        return outcome
    }

    // MARK: Contacts

    static func callContact(_ s: inout GameState) throws {
        try idle(s)
        guard s.phones > 0 else { throw Failure.invalid("You need a burner phone.") }
        guard !s.calledToday else { throw Failure.invalid("Nobody picks up twice in one day.") }
        s.phones -= 1
        s.calledToday = true
        let cities = accessibleCities(s)
        let city = cities[s.rng.int(0, cities.count - 1)]
        let good = s.rng.int(0, Catalog.goods.count - 1)
        let base = Double(s.markets[city].price[good])
        let qty = base > 5000 ? s.rng.int(2, 8) : base > 2000 ? s.rng.int(5, 16) : base > 800 ? s.rng.int(10, 30) : s.rng.int(25, 90)
        let buyUnit = base * s.rng.uniform(0.6, 0.85)
        let saleUnit = base * s.rng.uniform(1.05, 1.45)
        let buyCost = Int(buyUnit * Double(qty))
        let payout = Int(saleUnit * Double(qty) * 0.85)
        let odds: [Double] = s.rep < 30 ? [0.35, 0.25, 0.18, 0.18, 0.04]
            : s.rep <= 70 ? [0.45, 0.22, 0.14, 0.14, 0.05]
            : [0.55, 0.18, 0.10, 0.11, 0.06]
        s.deal = DealOffer(good: good, city: city, qty: qty, buyCost: buyCost, payout: max(payout, buyCost + 50), odds: odds)
    }

    static func takeDeal(_ s: inout GameState) throws -> Outcome {
        guard let deal = s.deal else { throw Failure.invalid("No deal on the table.") }
        guard s.cash >= deal.buyCost else { throw Failure.notEnoughCash }
        s.deal = nil
        s.cash -= deal.buyCost
        s.stats.dealsDone += 1
        let name = Catalog.goods[deal.good].name
        switch s.rng.pick(weights: deal.odds) {
        case 0:
            s.cash += deal.payout; s.rep = min(100, s.rep + 2); addDirty(&s, deal.payout)
            record(&s, deal.payout - deal.buyCost, "Phone deal: \(deal.qty) \(name)")
            return Outcome(title: "Done Deal", text: "The \(name) moves without a hitch. \(Money.gbp(deal.payout)) lands in your hand.", good: true)
        case 1:
            let back = Int(Double(deal.buyCost) * s.rng.uniform(0.6, 1.0))
            s.cash += back
            record(&s, back - deal.buyCost, "Short-changed on a phone deal")
            return Outcome(title: "Short Changed", text: "The buyer pays light and blames “the economy”. You get \(Money.gbp(back)) back.", good: false)
        case 2:
            s.heat = min(100, s.heat + s.rng.int(12, 25)); s.rep = max(0, s.rep - 2)
            record(&s, -deal.buyCost, "Set up by a wired buyer")
            return Outcome(title: "Set Up", text: "The buyer was wearing a wire, badly. You walk away, the money and the \(name) don’t.", good: false)
        case 3:
            s.rep = max(0, s.rep - 2)
            record(&s, -deal.buyCost, "Scammed on a phone deal")
            return Outcome(title: "Scammed", text: "The van never turns up. Neither does your \(Money.gbp(deal.buyCost)).", good: false)
        default:
            let jackpot = Int(Double(deal.payout) * s.rng.uniform(1.4, 1.9))
            s.cash += jackpot; s.rep = min(100, s.rep + 4)
            record(&s, jackpot - deal.buyCost, "Phone deal jackpot: \(deal.qty) \(name)")
            return Outcome(title: "Jackpot", text: "A bidding war breaks out over your \(name). You walk away with \(Money.gbp(jackpot)).", good: true)
        }
    }

    static func hangUp(_ s: inout GameState) { s.deal = nil }

    // MARK: Helpers

    static func idle(_ s: GameState) throws {
        if s.over != nil || !s.encounters.isEmpty || s.pendingEnding == true { throw Failure.busy }
    }

    static func headline(_ s: inout GameState, city: Int) -> String {
        let name = Catalog.cities[city].name
        let lines = Press.headlines[name] ?? ["MARKETS ARE QUIET"]
        return "\(name.uppercased()): \(lines[s.rng.int(0, lines.count - 1)])"
    }

    static func newStory(_ s: inout GameState) -> Story {
        if s.storyDeck.isEmpty {
            s.storyDeck = Array(repeating: true, count: 5) + Array(repeating: false, count: 5)
            s.rng.shuffle(&s.storyDeck)
        }
        let truth = s.storyDeck.removeLast()
        let template = Press.stories[s.rng.int(0, Press.stories.count - 1)]
        let cities = accessibleCities(s)
        let city = cities[s.rng.int(0, cities.count - 1)]
        let good = s.rng.int(0, Catalog.goods.count - 1)
        let text = Press.fill(template.text, city: Catalog.cities[city].name, good: Catalog.goods[good].name)
        return Story(city: city, good: good, kind: template.kind, text: text, isTrue: truth)
    }
}

extension SplitMix {
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func uniform(_ lo: Double, _ hi: Double) -> Double { lo + unit() * (hi - lo) }
    mutating func int(_ lo: Int, _ hi: Int) -> Int { hi <= lo ? lo : lo + Int(next() % UInt64(hi - lo + 1)) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
    mutating func pick(weights: [Double]) -> Int {
        let total = weights.reduce(0, +)
        var r = unit() * total
        for (i, w) in weights.enumerated() {
            if r < w { return i }
            r -= w
        }
        return weights.count - 1
    }
    mutating func shuffle<T>(_ a: inout [T]) {
        guard a.count > 1 else { return }
        for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, int(0, i)) }
    }
}
