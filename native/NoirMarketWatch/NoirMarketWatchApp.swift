import SwiftUI
import WatchConnectivity
import WatchKit

// The burner phone on your wrist: while you play on the iPhone, calls ring here too, with the vibration.

@main
struct NoirMarketWatchApp: App {
    @State private var link = PhoneLink.shared

    var body: some Scene {
        WindowGroup {
            BurnerView().environment(link)
        }
    }
}

struct WatchCall: Equatable {
    var name: String
    var tag: String
    var line: String
    var fee: Int
}

@MainActor
@Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    static let shared = PhoneLink()
    var call: WatchCall?
    var status: [String: String] = [:]
    private var ringing: Task<Void, Never>?

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    func send(_ kind: String) {
        stopRinging()
        call = nil
        guard WCSession.default.isReachable else { return }
        WCSession.default.sendMessage([WatchMessage.kind: kind], replyHandler: nil)
    }

    private func handle(_ message: [String: Any]) {
        switch message[WatchMessage.kind] as? String {
        case WatchMessage.ring:
            call = WatchCall(name: message["name"] as? String ?? "Unknown number", tag: message["tag"] as? String ?? "",
                             line: message["line"] as? String ?? "", fee: message["fee"] as? Int ?? 0)
            startRinging()
        case WatchMessage.hangUp:
            stopRinging()
            call = nil
        default: break
        }
    }

    private func startRinging() {
        ringing?.cancel()
        ringing = Task {
            // Rings like a real call for up to 30 seconds, or until it's answered somewhere.
            for _ in 0..<12 where !Task.isCancelled {
                WKInterfaceDevice.current().play(.notification)
                try? await Task.sleep(for: .milliseconds(900))
                if Task.isCancelled { return }
                WKInterfaceDevice.current().play(.directionUp)
                try? await Task.sleep(for: .milliseconds(1700))
            }
        }
    }

    private func stopRinging() {
        ringing?.cancel()
        ringing = nil
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext.mapValues { "\($0)" }
        Task { @MainActor in self.status = context }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let copy = message.mapValues { "\($0)" }
        let fee = message["fee"] as? Int
        Task { @MainActor in
            var m: [String: Any] = copy
            if let fee { m["fee"] = fee }
            self.handle(m)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let copy = context.mapValues { "\($0)" }
        Task { @MainActor in self.status = copy }
    }
}

struct BurnerView: View {
    @Environment(PhoneLink.self) private var link
    private let amber = Color(red: 0xF5 / 255, green: 0xBD / 255, blue: 0x4D / 255)
    private let green = Color(red: 0x29 / 255, green: 1, blue: 0x85 / 255)

    var body: some View {
        if let call = link.call {
            ScrollView {
                VStack(spacing: 8) {
                    Label("INCOMING", systemImage: "phone.fill").font(.system(size: 12, weight: .heavy)).foregroundStyle(amber)
                    Text(call.name).font(.system(size: 19, weight: .bold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                    if !call.tag.isEmpty {
                        Text(call.tag).font(.system(size: 9, weight: .heavy)).tracking(1).foregroundStyle(amber)
                    }
                    Text(call.line).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        Button { link.send(WatchMessage.decline) } label: { Image(systemName: "phone.down.fill") }
                            .tint(.red).accessibilityLabel("Decline")
                        Button { link.send(WatchMessage.answer) } label: { Image(systemName: "phone.fill") }
                            .tint(.green).accessibilityLabel("Answer")
                    }
                    .font(.system(size: 20, weight: .bold))
                    Text("The tip and the fee are on your iPhone.").font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("BURNER").font(.system(size: 12, weight: .heavy)).tracking(1.5).foregroundStyle(green)
                if let day = link.status["day"], let max = link.status["maxDay"] {
                    Text("Day \(day)/\(max)").font(.system(size: 20, weight: .bold, design: .monospaced))
                    if let city = link.status["city"] { Text(city).font(.system(size: 14, weight: .semibold)) }
                    if let worth = link.status["worth"] { Text(worth).font(.system(size: 14, design: .monospaced)).foregroundStyle(green) }
                } else {
                    Text("No job on.").font(.system(size: 17, weight: .bold))
                }
                Spacer(minLength: 0)
                Text("Keep this open while you play. When someone rings the burner, your wrist rings too.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
