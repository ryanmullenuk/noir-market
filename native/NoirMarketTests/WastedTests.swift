import Foundation
import Testing
@testable import NoirMarket

@MainActor struct WastedTests {
    @Test func lenderBeatingThatKillsDoesNotPromiseTwoDays() throws {
        var s = GameState(seed: 7, city: 0, name: "Test", fullAccess: true)
        Engine.configure(&s, mode: .standard, perk: nil)
        s.report = nil; s.cash = 0; s.health = 1
        s.loans = [Loan(id: 99, lender: 1, principal: 5_000, rate: 0.2, startDay: 1, due: s.day, term: 3)]
        s.encounters = [.collector(Collector(loan: 99, owed: 6_000))]
        let o = try Engine.resolve(&s, .beating)
        #expect(s.over?.died == true)
        #expect(!o.text.lowercased().contains("two days"))
        #expect(o.title == "Debt Settled")
    }
}
