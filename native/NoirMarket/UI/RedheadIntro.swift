import AVFoundation
import SwiftUI

/// The Redhead Games logo animation, played from video with its own sound.
/// The wide cut plays when the screen is wider than it is tall (the iPhone Duo unfolded);
/// the vertical cut everywhere else. Calls `onFinished` when it ends.
struct RedheadIntro: View {
    var onFinished: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The videos' own background, so the space around a fitted video is invisible.
    static let backdrop = Color(red: 11 / 255, green: 11 / 255, blue: 14 / 255)

    var body: some View {
        GeometryReader { geo in
            // Fitted, not cropped: the logo and wordmark always stay whole.
            LogoVideo(name: geo.size.width > geo.size.height ? "redhead-wide" : "redhead-tall",
                      still: reduceMotion, onFinished: onFinished)
                .id(geo.size.width > geo.size.height)
        }
        .background(RedheadIntro.backdrop.ignoresSafeArea())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Redhead Games")
    }
}

/// An AVPlayerLayer filling its frame. With `still`, it shows the finished logo for a moment instead of animating.
private struct LogoVideo: View {
    let name: String
    let still: Bool
    var onFinished: () -> Void
    @State private var player: AVPlayer?

    var body: some View {
        PlayerLayerView(player: player)
            .task {
                guard let url = Bundle.main.url(forResource: name, withExtension: "mp4") else { onFinished(); return }
                #if os(iOS)
                // Ambient: respects the silent switch and doesn't stop the player's own music.
                try? AVAudioSession.sharedInstance().setCategory(.ambient)
                #endif
                let p = AVPlayer(url: url)
                p.isMuted = !Audio.shared.soundsOn
                player = p
                if still {
                    await p.seek(to: CMTime(seconds: 9.5, preferredTimescale: 600))
                    try? await Task.sleep(for: .seconds(2.5))
                    onFinished()
                    return
                }
                p.play()
                for await _ in NotificationCenter.default.notifications(named: AVPlayerItem.didPlayToEndTimeNotification, object: p.currentItem) {
                    onFinished()
                    break
                }
            }
            .onDisappear { player?.pause() }
    }
}

#if os(iOS)
private struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?
    func makeUIView(context: Context) -> PlayerUIView { PlayerUIView() }
    func updateUIView(_ view: PlayerUIView, context: Context) { view.playerLayer.player = player }

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = UIColor(red: 11 / 255, green: 11 / 255, blue: 14 / 255, alpha: 1)
            playerLayer.videoGravity = .resizeAspect
        }
        required init?(coder: NSCoder) { fatalError() }
    }
}
#else
private struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer?
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let l = AVPlayerLayer()
        l.videoGravity = .resizeAspect
        l.backgroundColor = NSColor(red: 11 / 255, green: 11 / 255, blue: 14 / 255, alpha: 1).cgColor
        l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = l
        return v
    }
    func updateNSView(_ view: NSView, context: Context) { (view.layer as? AVPlayerLayer)?.player = player }
}
#endif
