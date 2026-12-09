import Foundation
import Testing
@testable import NoirMarket

/// The rival's story, callers who remember, city events, the new endings and the Daily twist.
@MainActor
struct StoryTests {
    func fresh(seed: UInt64 = 11, full: Bool = true, mode: GameMode = .standard) -> GameState {
        var s = GameState(seed: seed, city: 0, name: "Test", fullAccess: full)
        Engine.configure(&s, mode: mode, perk: nil)
        return s
    }

    // MARK: Daily twist

    @Test func dailyTwistIsTheSameForEveryoneToday() {
        let a = fresh(seed: GameMode.dailySeed(), full: false, mode: .daily)
        let b = fresh(seed: GameMode.dailySeed(), full: false, mode: .daily)
        #expect(a.twist != nil)
        #expect(a.twist == b.twist)
        #expect(Engine.twist(a) == DailyTwist.today)
        #expect(Engine.twist(fresh()) == nil, "Only the Daily has a twist")
    }

    @Test func twistsChangeTheRules() {
        var s = fresh(seed: 5, full: false, mode: .daily)
        s.twist = DailyTwist.smallPockets.rawValue
        #expect(Engine.capacity(s) == Catalog.baseCarry - 10)
        s.twist = DailyTwist.policeStrike.rawValue
        #expect(Engine.policeFactor(s) < 1)
        s.twist = DailyTwist.crackdown.rawValue
        #expect(Engine.policeFactor(s) > 1)
    }

    @Test func dailyLogStreakCountsBackFromToday() {
        let saved = DailyLog.all
        defer { DailyLog.all = saved }
        DailyLog.all = [:]
        let now = Date.now
        DailyLog.record(worth: 100, date: now)
        DailyLog.record(worth: 50, date: now)
        DailyLog.record(worth: 80, date: now.addingTimeInterval(-86_400))
        #expect(DailyLog.best(on: now) == 100)
        #expect(DailyLog.streak(now: now) == 2)
        DailyLog.all = [Daily.key(for: now.addingTimeInterval(-86_400)): 1]
        #expect(DailyLog.streak(now: now) == 1, "Yesterday still counts until today is played")
    }

    // MARK: Contacts

    @Test func contactsRememberRightAndWrongTips() {
        var s = fresh()
        let base = Engine.contactTrust(s, 3)
        let first = Press.randomContacts[3].name.components(separatedBy: " ").first!
        Engine.updateContact(&s, 3) { $0.right += 2; $0.last = 1 }
        #expect(Engine.contactTrust(s, 3) > base)
        let smug = Engine.contactPitch(&s, 3)
        #expect(Press.contactSmug.contains { $0.replacingOccurrences(of: "{who}", with: first) == smug.line })
        Engine.updateContact(&s, 3) { $0.stiffed += 1 }
        let bitter = Engine.contactPitch(&s, 3)
        #expect(Press.contactBitter.contains { $0.replacingOccurrences(of: "{who}", with: first) == bitter.line })
        #expect(bitter.fee >= 80, "Stiffed contacts want double")
    }

    @Test func tipVerdictUpdatesTheContactsRecord() {
        var s = fresh()
        s.pendingTips = [PendingTip(informant: 3, contact: 4, city: 1, good: 2, up: true, price: 1, due: s.day)]
        _ = Engine.checkTips(&s)
        let r = Engine.contactRecord(s, 4)
        #expect(r != nil)
        #expect((r?.right ?? 0) + (r?.wrong ?? 0) == 1)
    }

    // MARK: City events

    @Test func cityEventsAreAnnouncedThenRun() {
        var s = fresh()
        var announced: CityEvent?
        for _ in 0..<20 where announced == nil {
            try? Engine.stay(&s)
            s.encounters = []; s.dilemma = nil; s.call = nil
            announced = (s.cityEvents ?? []).first { $0.starts > s.day }
        }
        guard let e = announced else { Issue.record("No event announced in 20 nights"); return }
        #expect(e.starts == s.day + 2)
        while s.day < e.starts {
            try? Engine.stay(&s)
            s.encounters = []; s.dilemma = nil; s.call = nil
        }
        #expect(Engine.activeEvents(s, city: e.city).contains(e))
    }

    // MARK: Rival

    @Test func grudgeBuildsAndTheRivalHitsBack() {
        var s = fresh()
        guard var r = s.rival else { Issue.record("No rival"); return }
        r.stage = 1
        r.grudge = 100
        s.rival = r
        s.day = 6
        var lines: [String] = []
        for _ in 0..<40 where lines.isEmpty { Engine.rivalStory(&s, lines: &lines); s.dilemma = nil }
        #expect(lines.contains { $0.hasPrefix("RIVAL:") } || s.rival?.showdown == false)
    }

    @Test func showdownTruceEndsTheWar() throws {
        var s = fresh()
        s.cash = 100_000
        let cost = Engine.truceCost(s)
        _ = try Engine.resolveShowdown(&s, option: 2, cost: cost)
        #expect(s.rival?.truce == true)
        #expect(s.cash == 100_000 - cost)
        #expect(Engine.rivalExpands(&s, force: true) == nil, "No expanding during a truce")
    }

    @Test func showdownFightPutsTheCrewInFront() throws {
        var s = fresh()
        _ = try Engine.resolveShowdown(&s, option: 0, cost: 5_000)
        guard case .trouble(let t) = s.encounters.first else { Issue.record("No fight"); return }
        #expect(t.showdown == true)
    }

    // MARK: Endings

    @Test func newEndingsHaveConditions() {
        var s = fresh()
        s.heat = 0
        s.stats.arrests = 0
        #expect(Engine.endingOptions(s).first { $0.id == .grass }?.available == false)
        s.heat = 50
        #expect(Engine.endingOptions(s).first { $0.id == .grass }?.available == true)
        #expect(Engine.endingOptions(s).first { $0.id == .kingpin }?.available == false, "Rival still standing")
    }

    @Test func fleeingKeepsThreeQuartersOfTheMoney() {
        var s = fresh()
        s.cash = 40_000; s.bank = 40_000; s.heat = 10
        Engine.chooseEnding(&s, .flee)
        #expect(s.over?.ending == "fled")
        #expect(s.over?.worth == 60_000)
    }

    @Test func grassingKeepsOnlyCleanMoney() {
        var s = fresh()
        s.cash = 50_000; s.bank = 0; s.dirty = 20_000; s.heat = 90
        Engine.chooseEnding(&s, .grass)
        #expect(s.over?.ending == "grass", "Informants skip the dawn raid")
        #expect(s.over?.worth == 30_000)
    }

    @Test func everyEndingHasAStory() {
        for ending in ["fled", "fledfail", "grass", "kingpin", "toppled"] {
            var after = fresh()
            after.over = GameOver(worth: 1, rank: 0, died: false, epitaph: "", ending: ending)
            let story = Engine.endingStory(before: fresh(), after: after)
            #expect(story.lines.count >= 3)
            #expect(Engine.endingTitle(ending) != "Thirty Days")
        }
    }
}
