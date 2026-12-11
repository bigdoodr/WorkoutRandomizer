import SwiftUI
internal import UniformTypeIdentifiers
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(AVKit)
import AVKit
#endif
#if canImport(HealthKit)
import HealthKit
#endif

#if os(macOS)
import AppKit
import AVFoundation

struct AVPlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerContainerView, context: Context) {
        // Keep the player current and ensure layout updates
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
        nsView.needsLayout = true
        nsView.layoutSubtreeIfNeeded()
    }
}

final class PlayerContainerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer = CALayer()
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}
#endif

enum FeedbackEvent {
    case start
    case warning
    case end
    case complete
    /// Warm-up is done and the first real work exercise is starting.
    case enterActive
    /// The last work exercise is done and the cool-down is starting.
    case enterCoolDown
}

@main
struct WorkoutGeneratorApp: App {
    init() {
#if DEBUG
        // -screenshotMode: seeded data, no prompts, fixed workouts (see Screenshot/ScreenshotMode.swift).
        ScreenshotMode.prepare()
#endif
#if canImport(AVFoundation)
    #if os(iOS) || os(tvOS) || os(visionOS)
        Task.detached {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
            } catch {
                // Ignore configuration errors; we'll try again when needed
            }
        }
    #endif
#endif
#if os(iOS)
        // Activate WatchConnectivity session early so it's ready when needed
        _ = WorkoutConnectivityManager.shared
        // Be ready to receive the Watch's mirrored workout session (HealthKit may launch the app
        // in the background to deliver it, so this has to be in place at launch).
        WatchWorkoutMirror.shared.install()
#endif
    }
    
    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
    }
}
