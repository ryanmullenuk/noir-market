import SwiftUI
import StoreKit

#if os(iOS)
/// Every orientation is declared in Info.plist so foldables like the iPhone Duo run the game full screen
/// instead of letterboxed. Ordinary iPhones (and the Duo's cover screen) still lock to portrait here.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let screen = window?.windowScene?.screen else { return .portrait }
        return Layout.isLargeScreen(screen.bounds.size) ? .all : .portrait
    }
}
#endif

/// On iPad the phone-sized type looks lost, so the default text size goes up two steps.
/// Anyone who has picked their own text size in Settings keeps it.
struct TabletType: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad, size == .large {
            content.dynamicTypeSize(.xxLarge)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Screen-size rules shared by the app delegate and the views.
enum Layout {
    /// The Duo's inner screen and anything like it: big enough on both axes for a tablet-style layout.
    static func isLargeScreen(_ size: CGSize) -> Bool { min(size.width, size.height) >= 600 }
    /// Wide enough to put the stats and the market side by side.
    static func useColumns(_ size: CGSize) -> Bool { size.width >= 760 && size.height >= 500 }
}

@main
struct NoirMarketApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif
    @State private var store = GameStore()
    @State private var unlock = Unlock()

    init() {
        Noir.registerFonts()
        #if DEBUG && os(macOS)
        MacSnapshot.scheduleIfRequested()
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        mainWindow
            .defaultSize(width: 560, height: 960)
            .windowResizability(.contentMinSize)
            .commands { NoirCommands() }
        #else
        mainWindow
        #endif
    }

    private var mainWindow: some Scene {
        WindowGroup {
            RootView()
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 760)
                #endif
                .environment(store)
                .environment(unlock)
                .preferredColorScheme(.dark)
                // No system glass pills on custom buttons; every styled button sets its own look.
                .buttonStyle(.plain)
                .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { _ in
                    store.syncFromCloud()
                }
                .task {
                    WatchLink.shared.start(store)
                    store.syncFromCloud()
                    unlock.onChange = { [store] entitled in
                        store.fullAccess = entitled
                        if !entitled && Theme.shared.palette.premium { Theme.shared.palette = .classic }
                    }
                    GameCenter.authenticate()
                    await unlock.start()
                }
        }
    }
}

struct RootView: View {
    @Environment(GameStore.self) private var store
    @Environment(\.scenePhase) private var phase
    @State private var screen: Screen = .title
    @State private var sheet: TitleSheet?
    @State private var tour = Tour.shared
    @State private var offerTour = false
    @State private var newGameMode: GameMode = .standard

    enum Screen { case title, newGame, game }
    enum TitleSheet: String, Identifiable { case howTo, settings, records; var id: String { rawValue } }

    var body: some View {
        ZStack {
            switch screen {
            case .title:
                TitleView(hasSave: store.hasSave,
                          saveSummary: store.state.map { "Day \($0.day) · \(Catalog.cities[$0.city].name) · \(Money.gbp($0.cash))".uppercased() },
                          onContinue: { go(.game) },
                          onNewGame: { newGameMode = .standard; go(.newGame) },
                          onDaily: { newGameMode = .daily; go(.newGame) },
                          onHowTo: { sheet = .howTo },
                          onSettings: { sheet = .settings },
                          onRecords: { sheet = .records },
                          onReady: {
                              if !UserDefaults.standard.bool(forKey: "tourOffered") && !tour.active && !ProcessInfo.processInfo.arguments.contains("-tourRecord") {
                                  UserDefaults.standard.set(true, forKey: "tourOffered")
                                  offerTour = true
                              }
                          })
                    .transition(.opacity)
            case .newGame:
                NewGameView(onStart: { city, mode, perk in
                    store.newGame(city: city, mode: mode, perk: perk)
                    Audio.shared.duck()
                    go(.game)
                }, onBack: { go(.title) }, initialMode: newGameMode)
                .readableWidth()
                .transition(.opacity)
            case .game:
                GameView(onQuit: { go(.title) }, onNewGame: { go(.newGame) })
                    .transition(.opacity)
            }
        }
        .macReadableWidth()
        .modifier(TabletType())
        .sheet(item: $sheet) { which in
            switch which {
            case .howTo: HowToPlayView().readableWidth().presentationBackground(Noir.ink).macSheetSize()
            case .settings: SettingsView(inGame: false, onAbandon: {}).readableWidth().presentationBackground(Noir.ink).macSheetSize()
            case .records: RecordsView().readableWidth().presentationBackground(Noir.ink).macSheetSize().tourCard(.sheet)
            }
        }
        .tourCard(.root)
        .noirDialog(isPresented: $offerTour, title: "First time on the streets?",
                    message: "Take a quick tour of everything in Noir Market? You can skip it at any point.",
                    icon: "map.fill", tint: Noir.green,
                    actions: [DialogAction(title: "Take the tour", kind: .primary) { tour.start() },
                              DialogAction(title: "No thanks", kind: .quiet)])
        .onReceive(NotificationCenter.default.publisher(for: .noirTour)) { _ in
            sheet = nil
            tour.start()
        }
        .onChange(of: tour.index) { applyTour() }
        .onChange(of: tour.active) { applyTour() }
        .onReceive(NotificationCenter.default.publisher(for: .noirNewGame)) { _ in
            sheet = nil
            go(.newGame)
        }
        .onReceive(NotificationCenter.default.publisher(for: .noirSettings)) { _ in
            if screen != .game { sheet = .settings }
        }
        .onAppear(perform: debugLaunch)
        .onChange(of: phase) { _, new in
            if new == .background { store.persist() }
            if new == .active { store.syncFromCloud() }
        }
    }

    /// DEBUG-only launch arguments for screenshots and UI checks:
    /// -demo starts a game, -days N plays N nights with default choices, -panel NAME opens a panel.
    private func debugLaunch() {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-palette"), i + 1 < args.count, let p = Palette(rawValue: args[i + 1]) { Theme.shared.palette = p }
        if args.contains("-settings") { sheet = .settings }
        if args.contains("-tourRecord") {
            let clean = args.contains("-tourClean")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(13))
                Tour.shared.start(recording: true, clean: clean)
            }
            return
        }
        guard args.contains("-demo") else { return }
        let mode = args.firstIndex(of: "-mode").flatMap { i in i + 1 < args.count ? GameMode(rawValue: args[i + 1]) : nil } ?? .standard
        store.newGame(city: 0, mode: mode, perk: args.contains("-copper") ? .copper : nil)
        if let i = args.firstIndex(of: "-days"), i + 1 < args.count, let n = Int(args[i + 1]) {
            store.act { s in
                s.cash = 40_000
                for _ in 0..<n {
                    while let e = s.encounters.first { _ = try? Engine.resolve(&s, e.defaultChoice(s)) }
                    s.report = nil; s.outcome = nil
                    try? Engine.stay(&s)
                }
                if !args.contains("-keepOverlay") { s.report = nil; s.outcome = nil; s.encounters = [] }
            }
        }
        if args.contains("-holding") {
            store.act { s in
                for g in [2, 6, 12] { try? Engine.buy(&s, good: g, qty: min(6, Engine.maxBuy(s, good: g))) }
            }
        }
        if let i = args.firstIndex(of: "-call"), i + 1 < args.count, let caller = Int(args[i + 1]) {
            store.act { s in
                s.report = nil
                // -call 4+ rings a saved contact (index caller - 4).
                let contact = caller >= 4 ? caller - 4 : nil
                s.call = IncomingCall(caller: min(caller, 3), fee: 90, trust: 0.55,
                                      line: contact.map { Press.randomContacts[$0].line } ?? Press.callOpeners[caller][0],
                                      answered: args.contains("-answered"), contact: contact)
            }
        }
        if let i = args.firstIndex(of: "-encounter"), i + 1 < args.count {
            store.act { s in
                s.report = nil
                switch args[i + 1] {
                case "police":
                    s.heat = 64
                    var stop = Engine.policeStop(&s, airport: false)
                    stop.why = Engine.policeWhy(s, chance: 0.27, flight: false)
                    s.encounters = [.police(stop)]
                case "collector": s.encounters = [.collector(Collector(loan: 0, owed: 12_500))]
                default: s.encounters = [.trouble(Engine.trouble(&s))]
                }
            }
        }
        if args.contains("-noCall") { store.act { $0.call = nil } }
        if !args.contains("-raid") { store.act { $0.raid = nil; $0.streak = 0 } }
        if args.contains("-raid") { store.act { $0.call = nil; $0.streak = 6; $0.raid = RaidAlert(city: $0.city, day: $0.day, seen: false) } }
        if args.contains("-quit") { store.walkOut() }
        if !args.contains("-dilemma") { store.act { $0.dilemma = nil } }
        if args.contains("-paidoff") {
            store.act { s in s.rival = RivalDealer(name: Engine.rivalNames[0], cities: [1, 3], beaten: false); s.rivalPaid = 12_000 }
        }
        if args.contains("-payback") {
            store.act { s in
                s.rival = RivalDealer(name: Engine.rivalNames[0], cities: [s.city], beaten: false); s.rivalPaid = 12_000
                s.report = nil; s.call = nil
                _ = Engine.rivalCollects(&s)
            }
        }
        if args.contains("-dockcheck") {
            store.act { s in
                s.call = nil; s.dockDeal = [1, 4, s.day + 1, 1]
                try? Engine.stay(&s)
                s.encounters = []
            }
        }
        if args.contains("-rivalhere") {
            store.act { s in s.rival = RivalDealer(name: Engine.rivalNames[0], cities: [s.city, 3], beaten: false) }
        }
        if args.contains("-dilemma") {
            store.act { s in
                s.call = nil; s.day = max(s.day, 5)
                var tries = 0
                while s.dilemma?.kind != "copper", tries < 500 { s.dilemma = nil; Engine.maybeDilemma(&s); tries += 1 }
            }
        }
        if args.contains("-endgood") {
            store.act { s in
                s.call = nil; s.report = nil; s.encounters = []
                s.cash = 1_850_000; s.rep = 82; s.heat = 20
                Engine.record(&s, 142_000, "Sold 60 Cocaine in Manchester")
                Engine.record(&s, -18_500, "Robbed by a small gang")
                for id in ["first_sale", "big_sale", "legend", "front"] { Engine.award(&s, id) }
                s.pendingEnding = true
                Engine.chooseEnding(&s, .spain)
            }
        }
        if args.contains("-enddead") {
            store.act { s in
                s.call = nil; s.report = nil; s.encounters = []
                Engine.record(&s, -9_200, "Nicked by the police")
                s.health = 0
                Engine.checkEnd(&s)
            }
        }
        if args.contains("-flashwin") { store.flash("Done Deal", "The Ecstasy moves without a hitch.", good: true, amount: 18_450) }
        if args.contains("-flashlose") { store.flash("Scammed", "The van never turns up. Neither does your money.", good: false, amount: -6_200) }
        if args.contains("-newgame") { screen = .newGame; return }
        if args.contains("-empire") {
            store.act { s in
                s.city = 1
                s.cash = 1_400_000
                s.dirty = 180_000
                s.turf = Array(repeating: 0, count: Catalog.cities.count); s.turf![1] = 52
                try? Engine.buyBusiness(&s, 0)
                try? Engine.hire(&s, 1)
                Engine.makeOffers(&s)
                if let o = s.offers?.first { try? Engine.acceptContract(&s, o.id) }
                s.notice = ""
            }
        }
        if args.contains("-ending") { store.act { s in s.day = s.maxDay; s.cash = 1_400_000; s.heat = 72; s.pendingEnding = true } }
        if args.contains("-rival") {
            store.act { s in
                s.city = 1
                var t = Engine.trouble(&s, attacker: 4); t.crew = Catalog.rivals[1]
                s.encounters = [.trouble(t)]
            }
        }
        if args.contains("-skint") {
            store.act { s in s.cash = 120; s.bank = 0; s.carry = s.carry.map { _ in 0 }; s.vault = s.vault.map { $0.map { _ in 0 } }; s.loans = [] }
        }
        if args.contains("-lenderkill") {
            store.act { s in
                s.report = nil; s.call = nil; s.cash = 0; s.health = 5
                s.loans = [Loan(id: 99, lender: 1, principal: 5_000, rate: 0.2, startDay: max(1, s.day - 3), due: s.day, term: 3)]
                s.encounters = [.collector(Collector(loan: 99, owed: 6_000))]
            }
        }
        if args.contains("-coppers") {
            store.act { s in s.report = DayReport(day: s.day, city: s.city, travelled: false, headline: "", story: "Quiet night.", lines: ["You keep your head down."], checks: nil)
                s.encounters = [.police(Engine.policeStop(&s, airport: false))] }
        }
        if args.contains("-event") {
            store.act { s in
                s.cityEvents = [CityEvent(kind: "festival", city: s.city, starts: s.day, ends: s.day + 2),
                                CityEvent(kind: "crackdown", city: (s.city + 1) % Catalog.freeCityCount, starts: s.day + 2, ends: s.day + 3)]
            }
        }
        if args.contains("-grudge") {
            store.act { s in
                guard var r = s.rival else { return }
                r.grudge = 62; r.stage = 2; r.bountyUntil = s.day + 1
                s.rival = r
            }
        }
        if args.contains("-showdown") {
            store.act { s in
                guard var r = s.rival else { return }
                r.grudge = 80; r.stage = 2; r.showdown = nil; r.cities = Array(r.cities.prefix(2))
                s.rival = r
                s.day = max(s.day, 10)
                s.encounters = []
                var lines: [String] = []
                for _ in 0..<30 where s.dilemma == nil { Engine.rivalStory(&s, lines: &lines); if s.dilemma == nil { s.rival?.showdown = nil } }
            }
        }
        if args.contains("-record"), let c = store.state?.call?.contact {
            store.act { s in Engine.updateContact(&s, c) { $0.right = 2; $0.wrong = 1; $0.paid = 3; $0.last = 1 } }
        }
        if args.contains("-endall") {
            store.act { s in
                s.day = s.maxDay; s.cash = 600_000; s.bank = 200_000; s.heat = 45; s.rep = 75
                s.rival?.beaten = true
                s.pendingEnding = true
            }
        }
        if args.contains("-toast") { store.toast = Achievement.all[2] }
        if args.contains("-bigwin") { store.celebration = 48_250 }
        screen = .game
        #endif
    }

    /// Puts the right screen and demo game up for the current tour step, and restores the player's game afterwards.
    private func applyTour() {
        guard let step = tour.current else {
            if store.touring {
                store.endTour()
                sheet = nil
                go(.title)
            }
            return
        }
        store.beginTour()
        switch step.scene {
        case .title:
            sheet = nil; go(.title)
        case .newGame:
            sheet = nil; go(.newGame)
        case .leaderboard:
            go(.title); sheet = .records
        case .finish:
            store.endTour()
            sheet = nil; go(.title)
        default:
            if let s = TourScenes.state(for: step.scene) { store.setTourState(s) }
            sheet = nil
            if screen != .game { go(.game) }
        }
    }

    private func go(_ s: Screen) {
        withAnimation(.easeInOut(duration: 0.45)) { screen = s }
        if s == .game { Audio.shared.duck() }
    }
}
