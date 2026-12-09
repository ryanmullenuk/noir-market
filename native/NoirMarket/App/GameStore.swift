import Foundation
import Observation
import SwiftUI

struct Record: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var worth: Int
    var rank: Int
    var died: Bool
    var date: Date
    var fullGame: Bool
    var seed: UInt64 = 0
    var mode: String?
}

/// Owns the live game, saves after every change, and keeps the records table.
@MainActor
@Observable
final class GameStore {
    private(set) var state: GameState?
    private(set) var records: [Record] = []
    var error: String?
    /// Achievement just earned, for the banner.
    var toast: Achievement?
    /// A big win to celebrate with the slow-motion moment.
    var celebration: Int?
    /// The centre-screen result alert currently showing.
    var flashing: Flash?
    /// Where the last finished game landed on the global Game Center board.
    var globalRank: (rank: Int, total: Int)?
    private(set) var achievements: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "achievements") ?? [])
    var fullAccess = false {
        didSet {
            let daily = state?.mode == GameMode.daily.rawValue
            state?.fullAccess = !daily && fullAccess
            persist()
        }
    }


    private let saveURL: URL
    private let recordsURL: URL

    init(directory: URL? = nil) {
        let dir = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        saveURL = dir.appendingPathComponent("noir-save.json")
        recordsURL = dir.appendingPathComponent("noir-records.json")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-resetSave") { try? FileManager.default.removeItem(at: saveURL) }
        #endif
        if let data = try? Data(contentsOf: saveURL), let saved = try? JSONDecoder().decode(GameState.self, from: data), saved.over == nil {
            state = saved
        }
        if let data = try? Data(contentsOf: recordsURL), let saved = try? JSONDecoder().decode([Record].self, from: data) {
            records = saved
        }
    }

    var hasSave: Bool { state != nil && state?.over == nil }

    var playerName: String {
        get { UserDefaults.standard.string(forKey: "playerName") ?? "" }
        set { UserDefaults.standard.set(String(newValue.prefix(20)), forKey: "playerName") }
    }

    func newGame(city: Int, mode: GameMode = .standard, perk: Perk? = nil) {
        let seed: UInt64 = mode == .daily ? GameMode.dailySeed() : mode == .tutorial ? 2026 : UInt64.random(in: 1...UInt64.max)
        let start = mode == .daily || mode == .tutorial ? 0 : city
        var s = GameState(seed: seed, city: start, name: playerName, fullAccess: mode != .daily && fullAccess)
        Engine.configure(&s, mode: mode, perk: perk)
        if mode == .daily { s.dailyKey = Daily.key() }
        state = s
        persist()
    }

    // MARK: Tour

    /// True while the guided tour plays on its demo game; nothing is saved, filed or reported.
    private(set) var touring = false
    private var tourBackup: GameState?

    func beginTour() {
        guard !touring else { return }
        tourBackup = state
        touring = true
    }

    func setTourState(_ s: GameState) {
        guard touring else { return }
        state = s
    }

    func endTour() {
        guard touring else { return }
        state = tourBackup
        tourBackup = nil
        touring = false
    }

    func abandon() {
        state = nil
        try? FileManager.default.removeItem(at: saveURL)
        CloudSync.push(save: nil)
        companions()
    }

    /// Takes a newer game, records and achievements from iCloud (from the player's other devices).
    func syncFromCloud() {
        guard !touring, let pull = CloudSync.pull() else { return }
        if case .some(let cloud) = pull.save {
            if let cloud {
                if cloud != state {
                    state = cloud
                    if let data = try? JSONEncoder().encode(cloud) { try? data.write(to: saveURL, options: .atomic) }
                    flash("Picked up from iCloud", "Day \(cloud.day) in \(Catalog.cities[cloud.city].name), carried over from your other device.", good: true)
                }
            } else if state != nil {
                state = nil
                try? FileManager.default.removeItem(at: saveURL)
            }
        }
        var merged = records
        for r in pull.records where !merged.contains(where: { $0.id == r.id || ($0.seed == r.seed && $0.seed != 0) }) { merged.append(r) }
        merged.sort { $0.worth > $1.worth }
        merged = Array(merged.prefix(20))
        if merged != records {
            records = merged
            if let data = try? JSONEncoder().encode(records) { try? data.write(to: recordsURL, options: .atomic) }
        }
        let union = achievements.union(pull.achievements)
        if union != achievements {
            achievements = union
            UserDefaults.standard.set(Array(achievements), forKey: "achievements")
        }
        CloudSync.push(records: records, achievements: achievements)
        companions()
    }

    /// Keeps the widget and the watch in step with the game.
    private func companions() {
        guard !touring else { return }
        WidgetFeed.update(state)
        WatchLink.shared.sync(state)
    }

    /// Walking away mid-game: close the case file with a damning rundown. Doesn't count for records.
    func walkOut() {
        guard var s = state else { return }
        Engine.walkOut(&s)
        state = s
        try? FileManager.default.removeItem(at: saveURL)
        CloudSync.push(save: nil)
        companions()
    }

    /// Runs a game action, saving on success and surfacing the error text on failure.
    @discardableResult
    func act(_ action: (inout GameState) throws -> Void) -> Bool {
        guard var s = state else { return false }
        do {
            try action(&s)
            drainProgress(&s)
            state = s
            finishIfOver()
            persist()
            return true
        } catch {
            self.error = error.localizedDescription
            Audio.shared.buzz(.warning)
            return false
        }
    }

    /// Files new achievements, reports them to Game Center, and queues celebrations.
    private func drainProgress(_ s: inout GameState) {
        if touring { s.unlocked = nil; s.lastBigWin = nil; return }
        for id in s.unlocked ?? [] where !achievements.contains(id) {
            achievements.insert(id)
            UserDefaults.standard.set(Array(achievements), forKey: "achievements")
            CloudSync.push(records: records, achievements: achievements)
            GameCenter.report(achievement: id)
            if let a = Achievement.all.first(where: { $0.id == id }) { toast = a }
        }
        s.unlocked = nil
        // Big wins are now shown by the result alert at the point of the action.
        s.lastBigWin = nil
    }

    func clearOutcome() {
        state?.outcome = nil
        persist()
    }

    func clearReport() {
        state?.report = nil
        persist()
    }

    private func finishIfOver() {
        guard !touring, let s = state, let over = s.over else { return }
        let mode = Engine.mode(s)
        guard mode != .tutorial else { return }
        if let i = records.firstIndex(where: { $0.seed == s.seed }) {
            // Same seed (a replayed Daily Challenge): keep the better run.
            guard over.worth > records[i].worth else { return }
            records.remove(at: i)
        }
        let record = Record(name: s.playerName.isEmpty ? "Anonymous" : s.playerName, worth: over.worth, rank: over.rank,
                            died: over.died, date: .now, fullGame: s.fullAccess, seed: s.seed, mode: mode.rawValue)
        if mode == .daily {
            let date = s.dailyKey.flatMap { k -> Date? in
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f.date(from: k)
            } ?? .now
            DailyLog.record(worth: over.worth, date: date.addingTimeInterval(12 * 3600))
        }
        if let board = mode.leaderboard {
            globalRank = nil
            Task { globalRank = await GameCenter.submitAndRank(score: over.worth, leaderboard: board) }
        }
        records.append(record)
        records.sort { $0.worth > $1.worth }
        records = Array(records.prefix(20))
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: recordsURL, options: .atomic) }
        CloudSync.push(records: records, achievements: achievements)
    }

    func persist() {
        guard !touring, let s = state else { return }
        defer { companions() }
        if s.over != nil {
            // Finished games are not resumable, so a reload can’t undo a death.
            try? FileManager.default.removeItem(at: saveURL)
            CloudSync.push(save: nil)
            return
        }
        if let data = try? JSONEncoder().encode(s) {
            try? data.write(to: saveURL, options: .atomic)
            CloudSync.push(save: data)
        }
    }
}
