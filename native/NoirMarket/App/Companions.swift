import Foundation
#if os(iOS)
import WatchConnectivity
import WidgetKit
#endif

// Everything outside the app that follows the game: the widget, the watch and iCloud.

// MARK: - Widget

@MainActor
enum WidgetFeed {
    private static var lastKey = ""

    /// Writes what the widget shows, and asks WidgetKit to redraw when something it shows has changed.
    static func update(_ s: GameState?) {
        let snap = s.flatMap { s -> WidgetSnapshot? in
            guard s.over == nil, Engine.mode(s) != .tutorial else { return nil }
            return WidgetSnapshot(day: s.day, maxDay: s.maxDay, city: Catalog.cities[s.city].name, worth: Engine.netWorth(s),
                                  cash: s.cash, heat: s.heat, health: s.health, mode: Engine.mode(s).rawValue, updated: .now)
        }
        let key = snap.map { "\($0.day)|\($0.city)|\($0.worth / 1_000)|\($0.heat / 5)|\($0.health / 10)" } ?? "none|\(DailyLog.best() ?? -1)"
        WidgetSnapshot.save(snap)
        guard key != lastKey else { return }
        lastKey = key
        #if os(iOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}

// MARK: - Watch

/// Mirrors incoming calls to the watch app, and takes answer/decline back from it.
@MainActor
final class WatchLink: NSObject {
    static let shared = WatchLink()
    weak var store: GameStore?
    private var ringingFor: String?

    func start(_ store: GameStore) {
        self.store = store
        #if os(iOS)
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        #endif
    }

    func sync(_ s: GameState?) {
        #if os(iOS)
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isPaired,
              WCSession.default.isWatchAppInstalled else { return }
        if let s, s.over == nil {
            try? WCSession.default.updateApplicationContext(["day": "\(min(s.day, s.maxDay))", "maxDay": "\(s.maxDay)",
                                                             "city": Catalog.cities[s.city].name, "worth": Money.gbp(Engine.netWorth(s))])
        } else {
            try? WCSession.default.updateApplicationContext([:])
        }
        let ringing = s?.call.flatMap { $0.answered ? nil : $0 }
        let id = ringing.map { "\(s?.day ?? 0)-\(Engine.callerName($0))" }
        guard id != ringingFor else { return }
        ringingFor = id
        guard WCSession.default.isReachable else { return }
        if let call = ringing {
            WCSession.default.sendMessage([WatchMessage.kind: WatchMessage.ring, "name": Engine.callerName(call),
                                           "tag": Engine.callerTag(call), "line": call.line, "fee": call.fee], replyHandler: nil)
        } else {
            WCSession.default.sendMessage([WatchMessage.kind: WatchMessage.hangUp], replyHandler: nil)
        }
        #endif
    }

    fileprivate func received(_ kind: String) {
        guard let store, store.state?.call?.answered == false else { return }
        switch kind {
        case WatchMessage.answer:
            store.act { Engine.answerCall(&$0) }
            Audio.shared.buzz(.tap)
        case WatchMessage.decline:
            store.act { Engine.declineCall(&$0) }
        default: break
        }
    }
}

#if os(iOS)
extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let kind = message[WatchMessage.kind] as? String else { return }
        Task { @MainActor in WatchLink.shared.received(kind) }
    }
}
#endif

// MARK: - iCloud

/// Keeps the game in progress, records, achievements and the Daily log in iCloud key-value storage,
/// so a run started on the iPhone carries on on the Mac (and back). Newest save wins.
@MainActor
enum CloudSync {
    private static var kvs: NSUbiquitousKeyValueStore { .default }
    private static let saveKey = "save", saveAtKey = "saveAt", recordsKey = "records", achievementsKey = "achievements", dailyKey = "daily"

    /// When this device last saved (or cleared) its game.
    static var localSaveAt: Double {
        get { UserDefaults.standard.double(forKey: "saveAt") }
        set { UserDefaults.standard.set(newValue, forKey: "saveAt") }
    }

    static var enabled: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-noCloud") { return false }
        #endif
        return FileManager.default.ubiquityIdentityToken != nil
    }

    /// Pushes the current game (nil clears it), stamped now.
    static func push(save data: Data?) {
        localSaveAt = Date.now.timeIntervalSince1970
        guard enabled else { return }
        // Key-value storage holds 1 MB in all; a save is far smaller, but never risk the rest.
        if let data, data.count < 600_000 { kvs.set(data, forKey: saveKey) } else { kvs.removeObject(forKey: saveKey) }
        kvs.set(localSaveAt, forKey: saveAtKey)
    }

    static func push(records: [Record], achievements: Set<String>) {
        guard enabled else { return }
        if let data = try? JSONEncoder().encode(records) { kvs.set(data, forKey: recordsKey) }
        kvs.set(Array(achievements), forKey: achievementsKey)
        kvs.set(DailyLog.all, forKey: dailyKey)
    }

    /// What iCloud has that this device should adopt: a newer save (or a newer "no game"), records, achievements.
    struct Pull {
        var save: GameState??
        var records: [Record]
        var achievements: Set<String>
    }

    static func pull() -> Pull? {
        guard enabled else { return nil }
        kvs.synchronize()
        var save: GameState?? = nil
        let at = kvs.double(forKey: saveAtKey)
        if at > localSaveAt + 1 {
            if let data = kvs.data(forKey: saveKey), let s = try? JSONDecoder().decode(GameState.self, from: data), s.over == nil {
                save = .some(s)
            } else {
                save = .some(nil)
            }
            localSaveAt = at
        }
        let records = kvs.data(forKey: recordsKey).flatMap { try? JSONDecoder().decode([Record].self, from: $0) } ?? []
        let achievements = Set(kvs.array(forKey: achievementsKey) as? [String] ?? [])
        if let daily = kvs.dictionary(forKey: dailyKey) as? [String: Int] {
            var log = DailyLog.all
            for (k, v) in daily { log[k] = max(log[k] ?? Int.min, v) }
            DailyLog.all = log
        }
        return Pull(save: save, records: records, achievements: achievements)
    }
}
