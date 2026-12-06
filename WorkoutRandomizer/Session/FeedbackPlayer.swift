//  FeedbackPlayer.swift
//  Bodyweight WorkoutRandomizer
//
//  The cue sounds and haptics every session plays. Each of the three 2.x players carried its own
//  copy of this (synthesised tones on one reused AVAudioPlayerNode, haptic patterns, macOS beeps);
//  this is the main player's version, moved here unchanged except that it reads the Sound and
//  Haptics settings itself instead of having them passed in.
//
//  The Apple Watch plays its own cues from its own copy of the session engine, so nothing here
//  sends anything to the Watch.

import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

@MainActor
final class FeedbackPlayer {
    static let shared = FeedbackPlayer()

#if canImport(AVFoundation)
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
#endif

    private init() {}

    func play(_ event: FeedbackEvent) {
        playFeedback(event)
    }

    func stop() {
#if canImport(AVFoundation)
        playerNode?.stop()
        audioEngine?.stop()
#endif
    }

    /// Drops any tones still queued, e.g. ones scheduled just before the phone locked that would
    /// otherwise play late, all at once, when the app comes back.
    func flush() {
#if canImport(AVFoundation)
        playerNode?.stop()
#endif
    }

    // MARK: Keeping the app alive while the phone is locked (3.0)
    //
    // With the "audio" background mode the app isn't suspended while it has audio running, so the
    // ticker keeps going and the cues play on time with the screen locked. The audio is a silent
    // loop on its own node (so `flush()` and the cue tones never touch it), mixed with whatever
    // else is playing. Begin when a session starts; end when it stops or finishes.

    #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(visionOS))
    private var keepAliveNode: AVAudioPlayerNode?
    private var keepAliveObservers: [NSObjectProtocol] = []
    /// Bumped by `beginKeepAlive` so a delayed release from an earlier session can tell it's stale.
    private var keepAliveGeneration = 0
    #endif

    func beginKeepAlive() {
        #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(visionOS))
        guard UserDefaults.standard.object(forKey: "enableSound_iOS_tv_vision") as? Bool ?? true else { return }
        keepAliveGeneration += 1
        setupAudio()
        let session = AVAudioSession.sharedInstance()
        _ = try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        _ = try? session.setActive(true, options: [])
        startKeepAliveLoop()

        guard keepAliveObservers.isEmpty else { return }
        let center = NotificationCenter.default
        // A call, Siri or an alarm stops the engine; pick the silence back up when it's over.
        keepAliveObservers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .ended
            guard ended else { return }
            MainActor.assumeIsolated {
                _ = try? AVAudioSession.sharedInstance().setActive(true, options: [])
                self?.startKeepAliveLoop()
            }
        })
        // The route changed (headphones, Bluetooth) and the engine stopped itself.
        keepAliveObservers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startKeepAliveLoop() }
        })
        #endif
    }

    func endKeepAlive() {
        #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(visionOS))
        for observer in keepAliveObservers { NotificationCenter.default.removeObserver(observer) }
        keepAliveObservers = []
        guard keepAliveNode != nil else { return }
        keepAliveNode?.stop()
        // The session's last tone (the finish chime) may still be playing, so the engine and the
        // audio session are released a moment later, unless a new session has begun by then.
        let generation = keepAliveGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, generation == self.keepAliveGeneration else { return }
            self.audioEngine?.stop()
            // Off the main thread: deactivating can block while other audio winds down.
            DispatchQueue.global(qos: .utility).async {
                _ = try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
        #endif
    }

    #if canImport(AVFoundation) && (os(iOS) || os(tvOS) || os(visionOS))
    /// (Re)starts the engine and a one-second silent buffer looping on its own node.
    private func startKeepAliveLoop() {
        guard let engine = audioEngine else { return }
        let format = engine.mainMixerNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return }
        if keepAliveNode == nil {
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            keepAliveNode = node
        }
        guard let node = keepAliveNode else { return }
        if !engine.isRunning { try? engine.start() }
        let frames = AVAudioFrameCount(format.sampleRate)
        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        silence.frameLength = frames
        for channel in 0..<Int(format.channelCount) {
            if let data = silence.floatChannelData?[channel] {
                for i in 0..<Int(frames) { data[i] = 0 }
            }
        }
        node.stop()
        node.scheduleBuffer(silence, at: nil, options: .loops, completionHandler: nil)
        node.play()
    }
    #endif

    func setupAudio() {
#if canImport(AVFoundation)
    #if os(iOS) || os(tvOS) || os(visionOS)
        if audioEngine == nil {
            let engine = AVAudioEngine()
            // Use the engine's output format to ensure channel counts match
            let output = engine.outputNode
            let hwFormat = output.outputFormat(forBus: 0)
            let node = AVAudioPlayerNode()
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: hwFormat)
            engine.connect(engine.mainMixerNode, to: output, format: hwFormat)
            engine.mainMixerNode.outputVolume = 1.0
            engine.mainMixerNode.volume = 1.0
            audioEngine = engine
            playerNode = node
            do {
                try engine.start()
            } catch {
                // Ignore errors; we'll retry on first feedback
            }
        }
    #endif
#endif
    }
    
    func playFeedback(_ event: FeedbackEvent) {
        triggerHaptic(for: event)
#if os(macOS)
        if UserDefaults.standard.object(forKey: "enableSound_macOS") as? Bool ?? true {
            // Use system beep variations by repeating quickly to differentiate
            switch event {
            case .start:
                NSSound.beep()
            case .warning:
                NSSound.beep(); NSSound.beep()
            case .end:
                NSSound.beep(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { NSSound.beep() }
            case .complete:
                // Triple-beep pattern to indicate completion
                NSSound.beep()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSSound.beep() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { NSSound.beep() }
            case .enterActive, .enterCoolDown:
                // Distinct from the routine's own start/end: a single longer beep.
                NSSound.beep()
            }
        }
        return
#endif
#if canImport(AVFoundation)
    #if os(iOS) || os(tvOS) || os(visionOS)
        guard UserDefaults.standard.object(forKey: "enableSound_iOS_tv_vision") as? Bool ?? true else { return }
        // Ensure session and engine are ready (configure off-main to avoid blocking gesture)
        DispatchQueue.global(qos: .utility).async {
            let audioSession = AVAudioSession.sharedInstance()
            _ = try? audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            _ = try? audioSession.setActive(true, options: [])
        }

        if audioEngine == nil || playerNode == nil { setupAudio() }
        guard let engine = audioEngine, let node = playerNode else { return }

        // The tones are under a second long, so synthesising and scheduling them here is cheap.
        do {
            if !engine.isRunning { try? engine.start() }
            engine.mainMixerNode.outputVolume = 1.0
            engine.mainMixerNode.volume = 1.0

            let mixerFormat = engine.mainMixerNode.outputFormat(forBus: 0)
            let sampleRate = mixerFormat.sampleRate

            func makeBuffer(freq: Double, dur: Double, bright: Bool = false, gain: Double = 0.8) -> AVAudioPCMBuffer? {
                let frames = AVAudioFrameCount(sampleRate * dur)
                guard let buf = AVAudioPCMBuffer(pcmFormat: mixerFormat, frameCapacity: frames) else { return nil }
                buf.frameLength = frames

                let attack = Int(0.005 * sampleRate)
                let decay = Int(0.06 * sampleRate)
                let sustainLevel = 0.7
                let total = Int(frames)

                let channelCount = Int(mixerFormat.channelCount)
                for ch in 0..<channelCount {
                    if let data = buf.floatChannelData?[ch] {
                        for i in 0..<total {
                            let t = Double(i) / sampleRate
                            let phase = 2.0 * Double.pi * freq * t
                            let raw: Double
                            if bright {
                                let s = sin(phase)
                                raw = 0.8 * (s >= 0 ? 1.0 : -1.0) + 0.2 * s
                            } else {
                                raw = sin(phase)
                            }
                            let amp: Double
                            if i < attack {
                                amp = Double(i) / Double(max(1, attack))
                            } else if i < attack + decay {
                                let d = Double(i - attack) / Double(max(1, decay))
                                amp = 1.0 - (1.0 - sustainLevel) * d
                            } else {
                                amp = sustainLevel
                            }
                            data[i] = Float(raw * amp * gain)
                        }
                    }
                }
                return buf
            }

            let (frequency, duration, bright, gain): (Double, Double, Bool, Double)
            switch event {
            case .start:        (frequency, duration, bright, gain) = (880, 0.12, false, 0.9)
            case .warning:      (frequency, duration, bright, gain) = (1400, 0.10, true, 1.0)
            case .end:          (frequency, duration, bright, gain) = (523.25, 0.22, false, 0.95)
            case .complete:     (frequency, duration, bright, gain) = (659.25, 0.18, true, 1.0)
            case .enterActive:  (frequency, duration, bright, gain) = (493.88, 0.12, true, 0.95)
            case .enterCoolDown: (frequency, duration, bright, gain) = (659.25, 0.18, false, 0.85)
            }

            var buffers: [AVAudioPCMBuffer] = []
            switch event {
            case .complete:
                let freqs = [frequency, frequency * 1.2, frequency * 1.5]
                for f in freqs {
                    if let buf = makeBuffer(freq: f, dur: 0.16, bright: true, gain: 1.0) {
                        buffers.append(buf)
                    }
                }
            case .enterActive:
                // Two-note ascending chime — warm-up is over, work begins.
                for f in [frequency, frequency * 1.335] {
                    if let buf = makeBuffer(freq: f, dur: 0.12, bright: true, gain: 0.95) {
                        buffers.append(buf)
                    }
                }
            case .enterCoolDown:
                // Two-note descending chime — settle into the cool-down.
                for f in [frequency, frequency * 0.667] {
                    if let buf = makeBuffer(freq: f, dur: 0.18, bright: false, gain: 0.85) {
                        buffers.append(buf)
                    }
                }
            default:
                if let buf = makeBuffer(freq: frequency, dur: duration, bright: bright, gain: gain) {
                    buffers.append(buf)
                }
            }

            for buf in buffers {
                node.scheduleBuffer(buf, completionHandler: nil)
            }
            if !node.isPlaying { node.play() }
        }
    #endif
#endif
    }
    
    func triggerHaptic(for event: FeedbackEvent) {
#if os(iOS)
        guard UserDefaults.standard.object(forKey: "enableHaptics_iOS_vision") as? Bool ?? true else { return }
        #if canImport(UIKit)
        let generator: UIFeedbackGenerator
        switch event {
        case .start:
            let g = UIImpactFeedbackGenerator(style: .medium)
            g.prepare(); g.impactOccurred(); generator = g
        case .warning:
            let g = UIImpactFeedbackGenerator(style: .rigid)
            g.prepare(); g.impactOccurred(intensity: 1.0); generator = g
        case .end:
            let g = UINotificationFeedbackGenerator()
            g.prepare(); g.notificationOccurred(.success); generator = g
        case .complete:
            let g = UINotificationFeedbackGenerator()
            g.prepare(); g.notificationOccurred(.success); generator = g
        case .enterActive:
            let g = UIImpactFeedbackGenerator(style: .heavy)
            g.prepare(); g.impactOccurred(); generator = g
        case .enterCoolDown:
            let g = UIImpactFeedbackGenerator(style: .soft)
            g.prepare(); g.impactOccurred(); generator = g
        }
        _ = generator // keep reference in scope
        #endif
#endif
    }
    
}
