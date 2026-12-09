import AVFoundation
#if os(iOS)
import UIKit
import CoreHaptics
#endif

/// Background music plus haptics. Music respects the silent switch (ambient category).
@MainActor
final class Audio {
    static let shared = Audio()
    private var player: AVAudioPlayer?
    private var fadeTask: Task<Void, Never>?

    var musicOn: Bool {
        get { !ProcessInfo.processInfo.arguments.contains("-musicOff") && (UserDefaults.standard.object(forKey: "musicOn") as? Bool ?? true) }
        set {
            UserDefaults.standard.set(newValue, forKey: "musicOn")
            if newValue {
                let m = mood
                mood = .title
                player = nil
                if m == .title { play() } else { setMood(m) }
            } else { stop() }
        }
    }

    var soundsOn: Bool {
        get { !ProcessInfo.processInfo.arguments.contains("-musicOff") && (UserDefaults.standard.object(forKey: "soundsOn") as? Bool ?? true) }
        set { UserDefaults.standard.set(newValue, forKey: "soundsOn") }
    }

    private var effects: [String: AVAudioPlayer] = [:]

    enum Effect: String { case cash, siren, page, thud, click, key, gunshot, swipe, boom, knuckles, train, bingbong, ring, calltone, win, lose, squish, loss, heartbeat }

    func play(_ effect: Effect, volume: Float = 0.6) {
        guard soundsOn else { return }
        if effects[effect.rawValue] == nil, let url = Bundle.main.url(forResource: effect.rawValue, withExtension: "wav") {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            #endif
            effects[effect.rawValue] = try? AVAudioPlayer(contentsOf: url)
        }
        guard let p = effects[effect.rawValue] else { return }
        p.volume = volume
        p.currentTime = 0
        p.play()
    }

    var hapticsOn: Bool {
        get { UserDefaults.standard.object(forKey: "hapticsOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hapticsOn") }
    }

    private var firstPassTask: Task<Void, Never>?
    private var firstPassDone = false

    /// Which track is playing. The title has the theme; in game the music follows the mood of the night.
    enum Mood: String {
        case title, streetA, streetB, heat, finale
        var file: (name: String, ext: String) {
            switch self {
            case .title: ("game-music", "mp3")
            case .streetA: ("music-street-a", "m4a")
            case .streetB: ("music-street-b", "m4a")
            case .heat: ("music-heat", "m4a")
            case .finale: ("music-finale", "m4a")
            }
        }
    }

    private(set) var mood: Mood = .title
    private var outgoing: AVAudioPlayer?

    /// Crossfades to another track. Does nothing if it's already playing.
    func setMood(_ next: Mood) {
        guard next != mood else { return }
        mood = next
        guard musicOn else { player = nil; return }
        guard let url = Bundle.main.url(forResource: next.file.name, withExtension: next.file.ext),
              let fresh = try? AVAudioPlayer(contentsOf: url) else { return }
        firstPassTask?.cancel()
        firstPassTask = nil
        firstPassDone = true
        let old = player
        outgoing?.stop()
        outgoing = old
        if let old {
            let start = old.volume
            Task { [weak self] in
                for i in 1...20 {
                    try? await Task.sleep(for: .milliseconds(90))
                    old.volume = start * (1 - Float(i) / 20)
                }
                old.stop()
                if self?.outgoing === old { self?.outgoing = nil }
            }
        }
        fresh.numberOfLoops = -1
        fresh.volume = 0
        fresh.prepareToPlay()
        fresh.play()
        player = fresh
        fade(to: 0.5, over: 2.2)
    }

    /// The in-game mood for a state: trouble or high heat is tense, the last nights are the finale,
    /// otherwise one of two street tracks depending on the city.
    static func mood(for s: GameState) -> Mood {
        let trouble = s.encounters.contains { if case .collector = $0 { false } else { true } } || s.raid != nil
        if trouble || s.heat >= 65 { return .heat }
        if s.day >= s.maxDay - 2 && s.maxDay > 3 { return .finale }
        return s.city % 2 == 0 ? .streetA : .streetB
    }

    /// Plays the theme once at full volume, then keeps it looping at half volume.
    func play(volume: Float = 1.0) {
        guard musicOn else { return }
        if mood != .title {
            // Coming back to the title from a game: back to the theme.
            mood = .title
            outgoing?.stop()
            player?.stop()
            player = nil
            firstPassDone = true
        }
        if player == nil, let url = Bundle.main.url(forResource: "game-music", withExtension: "mp3") {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            player = try? AVAudioPlayer(contentsOf: url)
            player?.numberOfLoops = -1
            player?.volume = 0
            player?.prepareToPlay()
        }
        guard let player else { return }
        if !player.isPlaying { player.play() }
        let target: Float = firstPassDone ? 0.5 : volume
        fade(to: target, over: 1.6)
        if firstPassTask == nil && !firstPassDone {
            let remaining = max(1, player.duration - player.currentTime)
            firstPassTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(remaining))
                guard let self, !Task.isCancelled else { return }
                self.firstPassDone = true
                self.fade(to: 0.5, over: 1.2)
            }
        }
    }

    /// The game no longer ducks on entry; the volume drop happens after the first full play-through.
    func duck() {}

    func stop() {
        fadeTask?.cancel()
        player?.stop()
    }

    private func fade(to target: Float, over seconds: Double) {
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            guard let player = self?.player else { return }
            let steps = 24
            let start = player.volume
            for i in 1...steps {
                try? await Task.sleep(for: .seconds(seconds / Double(steps)))
                if Task.isCancelled { return }
                player.volume = start + (target - start) * Float(i) / Float(steps)
            }
        }
    }

    #if os(iOS)
    private let typing = UIImpactFeedbackGenerator(style: .soft)
    #endif

    /// A faint tick while NOIRNET types (iPhone haptics; nothing on the Mac).
    func typeTick() {
        guard hapticsOn else { return }
        #if os(iOS)
        typing.impactOccurred(intensity: 0.45)
        #endif
    }

    #if os(iOS)
    private var hapticEngine: CHHapticEngine?
    #endif

    /// One ring cycle of phone vibration: two long buzzes, in time with the call tone.
    func ringBuzz() {
        guard hapticsOn else { return }
        #if os(iOS)
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if hapticEngine == nil {
            hapticEngine = try? CHHapticEngine()
            hapticEngine?.isAutoShutdownEnabled = true
        }
        guard let engine = hapticEngine else { return }
        try? engine.start()
        let events = [0.0, 0.9].map { t in
            CHHapticEvent(eventType: .hapticContinuous,
                          parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                                       CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)],
                          relativeTime: t, duration: 0.7)
        }
        if let pattern = try? CHHapticPattern(events: events, parameters: []),
           let player = try? engine.makePlayer(with: pattern) {
            try? player.start(atTime: CHHapticTimeImmediate)
        }
        #endif
    }

    #if os(iOS)
    private func playPattern(_ events: [CHHapticEvent]) {
        guard hapticsOn, CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        if hapticEngine == nil {
            hapticEngine = try? CHHapticEngine()
            hapticEngine?.isAutoShutdownEnabled = true
        }
        guard let engine = hapticEngine else { return }
        try? engine.start()
        if let pattern = try? CHHapticPattern(events: events, parameters: []),
           let player = try? engine.makePlayer(with: pattern) {
            try? player.start(atTime: CHHapticTimeImmediate)
        }
    }

    private func tick(_ t: Double, _ intensity: Float, _ sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient,
                      parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                                   CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)],
                      relativeTime: t)
    }

    private func rumble(_ t: Double, _ duration: Double, _ intensity: Float, _ sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous,
                      parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                                   CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)],
                      relativeTime: t, duration: duration)
    }
    #endif

    /// Buying: a soft double tick, like stock going into the bag.
    func buyHaptic() {
        #if os(iOS)
        playPattern([tick(0, 0.55, 0.35), tick(0.09, 0.4, 0.3)])
        #endif
    }

    /// Selling: a till drawer for a profit (bigger and longer the more you made), a dull double thud for a loss.
    func sellHaptic(profit: Int) {
        #if os(iOS)
        if profit < 0 {
            playPattern([tick(0, 0.9, 0.05), tick(0.22, 0.45, 0.05)])
            return
        }
        let big = min(1.0, Double(profit) / 50_000)
        var events = [tick(0, 0.6, 0.8), tick(0.07, 0.7, 0.85), tick(0.14, 0.8, 0.9)]
        events.append(rumble(0.2, 0.12 + 0.35 * big, Float(0.35 + 0.5 * big), 0.2))
        if profit >= 10_000 { events.append(tick(0.36 + 0.35 * big, 1.0, 0.6)) }
        playPattern(events)
        #else
        _ = profit
        #endif
    }

    /// Trouble arriving: a heavy heartbeat, twice.
    func troubleHaptic() {
        #if os(iOS)
        playPattern([tick(0, 1.0, 0.15), tick(0.16, 0.7, 0.1), tick(0.62, 1.0, 0.15), tick(0.78, 0.7, 0.1)])
        #endif
    }

    enum Buzz { case tap, success, warning, danger }

    func buzz(_ kind: Buzz) {
        guard hapticsOn else { return }
        #if os(iOS)
        switch kind {
        case .tap: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .danger:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        #endif
    }
}
