import AppKit
import AVFoundation
import BrownieCore
import CoreAudio
import Darwin
import Foundation

enum SfxKind: Sendable {
    case poke
    case bell
    case loot
    case sock
    case tack
}

@MainActor
final class AudioManager {
    var isSfxEnabled: Bool = true
    private(set) var isBgmPlaying: Bool = false

    private let sfxSampleRate: Double = 44_100
    private var sfxEngine: AVAudioEngine?
    private var sfxPlayer: AVAudioPlayerNode?
    private var sfxBuffers: [SfxKind: AVAudioPCMBuffer] = [:]

    private var synthEngine: PastoralSynthEngine?
    private var localPlayer: AVAudioPlayer?
    private var localDelegate: PlayerDelegateBridge?
    private var localTracks: [URL] = []
    private var localTrackIndex: Int = 0
    private var securityScopedAccess: SecurityScopedAccess?
    private var isLullaby: Bool = false

    private static let supportedAudioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aiff", "aif", "flac", "ogg"
    ]

    init() {}

    // MARK: - Retro SFX

    func playSfx(_ kind: SfxKind) {
        guard isSfxEnabled else { return }
        guard let (engine, player) = ensureSfxEngineReady() else { return }
        guard let buffer = buffer(for: kind) else { return }

        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return
            }
        }
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        if !player.isPlaying {
            player.play()
        }
    }

    // MARK: - BGM Control

    func startBgm(mode: BgmMode, localBookmarkData: Data?) {
        stopBgm()

        if mode == .localFolder,
           let bookmarkData = localBookmarkData,
           startLocalOST(bookmarkData: bookmarkData) {
            isBgmPlaying = true
            return
        }

        let synth = PastoralSynthEngine()
        synth.setLullaby(isLullaby)
        if synth.start() {
            synthEngine = synth
            isBgmPlaying = true
        } else {
            isBgmPlaying = false
        }
    }

    func stopBgm() {
        synthEngine?.stop()
        synthEngine = nil

        localPlayer?.stop()
        localPlayer = nil
        localDelegate = nil
        localTracks = []
        localTrackIndex = 0
        securityScopedAccess = nil

        isBgmPlaying = false
    }

    func setLullabyMode(_ isLullaby: Bool) {
        self.isLullaby = isLullaby
        synthEngine?.setLullaby(isLullaby)
        localPlayer?.volume = isLullaby ? 0.28 : 0.55
    }

    func pickLocalOSTFolder() -> (path: String, bookmarkData: Data)? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "选择音乐目录"
        panel.message = "请选择你本地已有的音频文件夹（支持 mp3 / m4a / wav / aiff / flac / ogg）"

        NSApplication.shared.activate()
        guard panel.runModal() == .OK, let folderURL = panel.url else {
            return nil
        }

        let bookmarkData: Data
        if let scoped = try? folderURL.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            bookmarkData = scoped
        } else if let standard = try? folderURL.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            bookmarkData = standard
        } else {
            return nil
        }

        return (path: folderURL.path, bookmarkData: bookmarkData)
    }

    // MARK: - Local OST Folder Playback

    private func startLocalOST(bookmarkData: Data) -> Bool {
        guard let folderURL = resolveFolderURL(from: bookmarkData) else {
            return false
        }

        let scope = SecurityScopedAccess(url: folderURL)
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        } catch {
            return false
        }

        let tracks = contents
            .filter { Self.supportedAudioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

        guard !tracks.isEmpty else {
            return false
        }

        securityScopedAccess = scope
        localTracks = tracks
        localTrackIndex = 0

        if playNextValidLocalTrack(attemptsLeft: tracks.count) {
            return true
        }

        // No playable files succeeded; release scope so caller falls back to built-in synth.
        localTracks = []
        localTrackIndex = 0
        securityScopedAccess = nil
        return false
    }

    private func playNextValidLocalTrack(attemptsLeft: Int) -> Bool {
        guard !localTracks.isEmpty, attemptsLeft > 0 else { return false }

        let url = localTracks[localTrackIndex % localTracks.count]
        localTrackIndex = (localTrackIndex + 1) % localTracks.count

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            let delegate = PlayerDelegateBridge { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.isBgmPlaying, !self.localTracks.isEmpty else { return }
                    if !self.playNextValidLocalTrack(attemptsLeft: self.localTracks.count) {
                        self.startBgm(mode: .builtin, localBookmarkData: nil)
                    }
                }
            }
            player.delegate = delegate
            player.volume = isLullaby ? 0.28 : 0.55
            player.prepareToPlay()
            guard player.play() else {
                return playNextValidLocalTrack(attemptsLeft: attemptsLeft - 1)
            }
            localPlayer = player
            localDelegate = delegate
            return true
        } catch {
            return playNextValidLocalTrack(attemptsLeft: attemptsLeft - 1)
        }
    }

    private func resolveFolderURL(from bookmarkData: Data) -> URL? {
        var isStale = false
        if let url = try? URL(
            resolvingBookmarkData: bookmarkData,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            return url
        }
        return try? URL(
            resolvingBookmarkData: bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    // MARK: - SFX Engine & Synthesis

    private func ensureSfxEngineReady() -> (AVAudioEngine, AVAudioPlayerNode)? {
        if let engine = sfxEngine, let player = sfxPlayer {
            return (engine, player)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sfxSampleRate, channels: 1) else {
            return nil
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
        } catch {
            return nil
        }

        sfxEngine = engine
        sfxPlayer = player
        return (engine, player)
    }

    private func buffer(for kind: SfxKind) -> AVAudioPCMBuffer? {
        if let cached = sfxBuffers[kind] {
            return cached
        }
        let samples: [Float]
        switch kind {
        case .poke:
            samples = synthesizePoke()
        case .bell:
            samples = synthesizeBell()
        case .loot:
            samples = synthesizeLoot()
        case .sock:
            samples = synthesizeSock()
        case .tack:
            samples = synthesizeTack()
        }
        guard let buffer = makeMonoBuffer(samples: samples) else { return nil }
        sfxBuffers[kind] = buffer
        return buffer
    }

    private func makeMonoBuffer(samples: [Float]) -> AVAudioPCMBuffer? {
        guard
            let format = AVAudioFormat(standardFormatWithSampleRate: sfxSampleRate, channels: 1),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: AVAudioFrameCount(samples.count)
            ),
            let channelData = buffer.floatChannelData?[0]
        else {
            return nil
        }

        buffer.frameLength = AVAudioFrameCount(samples.count)
        for i in 0..<samples.count {
            channelData[i] = samples[i]
        }
        return buffer
    }

    /// Quick rising triangle squeak 430 -> 690 Hz.
    private func synthesizePoke() -> [Float] {
        let duration = 0.095
        let count = Int(duration * sfxSampleRate)
        var samples = [Float](repeating: 0, count: count)
        var phase = 0.0

        for i in 0..<count {
            let t = Double(i) / sfxSampleRate
            let u = t / duration
            let freq = 430.0 + (690.0 - 430.0) * (u * u * 0.4 + u * 0.6)
            phase += freq / sfxSampleRate
            let tri = 4.0 * abs((phase - floor(phase + 0.5))) - 1.0
            let attack = min(t / 0.006, 1.0)
            let decay = exp(-u * 4.2)
            samples[i] = Float(tri * attack * decay * 0.28)
        }
        return samples
    }

    /// Urgent double service bell at 880 + 1320 Hz.
    private func synthesizeBell() -> [Float] {
        let duration = 0.48
        let count = Int(duration * sfxSampleRate)
        var samples = [Float](repeating: 0, count: count)
        let hits: [Double] = [0.0, 0.11]

        for i in 0..<count {
            let t = Double(i) / sfxSampleRate
            var sum = 0.0
            for hitStart in hits where t >= hitStart {
                let dt = t - hitStart
                let attack = min(dt / 0.0025, 1.0)
                let env1 = exp(-dt * 9.5)
                let env2 = exp(-dt * 12.5)
                let tone = sin(2.0 * .pi * 880.0 * dt) * env1 * 0.60
                    + sin(2.0 * .pi * 1320.0 * dt) * env2 * 0.42
                    + sin(2.0 * .pi * 2640.0 * dt) * exp(-dt * 20.0) * 0.12
                sum += tone * attack
            }
            samples[i] = Float(tanh(sum * 0.85) * 0.34)
        }
        return samples
    }

    /// Cheerful 3-note chime: C5 -> E5 -> G5 (523.25 -> 659.25 -> 783.99 Hz).
    private func synthesizeLoot() -> [Float] {
        let notes: [(start: Double, freq: Double)] = [
            (0.0, 523.25),
            (0.085, 659.25),
            (0.17, 783.99)
        ]
        return synthesizeChimeSequence(notes: notes, totalDuration: 0.54, decayRate: 7.5, gain: 0.28)
    }

    /// Celebratory 4-note liberation arpeggio: C5 -> E5 -> G5 -> C6.
    private func synthesizeSock() -> [Float] {
        let notes: [(start: Double, freq: Double)] = [
            (0.0, 523.25),
            (0.075, 659.25),
            (0.15, 783.99),
            (0.225, 1046.50)
        ]
        return synthesizeChimeSequence(notes: notes, totalDuration: 0.72, decayRate: 5.8, gain: 0.26)
    }

    /// Short tactile pop: 240 -> 140 Hz.
    private func synthesizeTack() -> [Float] {
        let duration = 0.075
        let count = Int(duration * sfxSampleRate)
        var samples = [Float](repeating: 0, count: count)
        var phase = 0.0

        for i in 0..<count {
            let t = Double(i) / sfxSampleRate
            let u = t / duration
            let freq = 240.0 - 100.0 * (1.0 - exp(-u * 5.0))
            phase += freq / sfxSampleRate
            let body = sin(2.0 * .pi * phase)
            let attack = min(t / 0.002, 1.0)
            let decay = exp(-u * 6.5)
            samples[i] = Float(body * attack * decay * 0.34)
        }
        return samples
    }

    private func synthesizeChimeSequence(
        notes: [(start: Double, freq: Double)],
        totalDuration: Double,
        decayRate: Double,
        gain: Double
    ) -> [Float] {
        let count = Int(totalDuration * sfxSampleRate)
        var samples = [Float](repeating: 0, count: count)

        for i in 0..<count {
            let t = Double(i) / sfxSampleRate
            var sum = 0.0
            for (index, note) in notes.enumerated() where t >= note.start {
                let dt = t - note.start
                let attack = min(dt / 0.005, 1.0)
                let rate = (index == notes.count - 1) ? decayRate * 0.72 : decayRate
                let env = exp(-dt * rate)
                let shimmerEnv = exp(-dt * (rate * 2.2))
                sum += (sin(2.0 * .pi * note.freq * dt) * 0.78
                    + sin(2.0 * .pi * note.freq * 2.0 * dt) * 0.18 * shimmerEnv
                    + sin(2.0 * .pi * note.freq * 3.0 * dt) * 0.07 * shimmerEnv) * attack * env
            }
            samples[i] = Float(tanh(sum) * gain)
        }
        return samples
    }
}

// MARK: - Security-Scoped Access & Delegate Bridge

private final class SecurityScopedAccess: @unchecked Sendable {
    private let url: URL
    private let didStart: Bool

    init(url: URL) {
        self.url = url
        self.didStart = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if didStart {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

private final class PlayerDelegateBridge: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let onFinish: @Sendable () -> Void

    init(onFinish: @escaping @Sendable () -> Void) {
        self.onFinish = onFinish
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish()
    }
}

// MARK: - Real-Time-Safe Original G-Major 96 BPM 8-Bar Pastoral Pixel Synth

private struct PastoralControlParams {
    var targetCutoffHz: Double
    var targetGain: Double
}

private struct VoiceState {
    var active: Bool = false
    var frequency: Double = 440.0
    var phase: Double = 0.0
    var age: Double = 0.0
    var duration: Double = 0.5
    var velocity: Double = 0.0
    var pan: Double = 0.5 // 0 = left, 1 = right
}

private struct PastoralDSPState {
    var sampleRate: Double
    var stepIndex: Int = 0
    var samplesUntilNextStep: Int = 0
    var samplesPerStep: Int
    var controlCounter: Int = 0

    var smoothedCutoff: Double = 2400.0
    var smoothedGain: Double = 0.24
    var lpAlpha: Double = 0.25

    var lp1L: Double = 0.0
    var lp2L: Double = 0.0
    var lp1R: Double = 0.0
    var lp2R: Double = 0.0

    var delayWriteIndex: Int = 0
    var delaySamples: Int
    var delayLpL: Double = 0.0
    var delayLpR: Double = 0.0

    var marimba = VoiceState()
    var harp = VoiceState()
    var bass = VoiceState()
    var flute = VoiceState()
    var vibratoPhase: Double = 0.0

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        // 96 BPM => 1 beat = 0.625s => 1 sixteenth step = 0.15625s
        self.samplesPerStep = max(1, Int((sampleRate * 0.15625).rounded()))
        // Dotted-eighth stereo delay (3 sixteenth steps = 0.46875s)
        self.delaySamples = max(1, min(PastoralDSPBuffer.delayCapacity - 1, Int((sampleRate * 0.46875).rounded())))
        self.lpAlpha = 1.0 - exp(-2.0 * Double.pi * 2400.0 / sampleRate)
    }
}

/// Pre-allocated raw buffers for the AVAudioSourceNode render callback.
/// No Swift Arrays, no locks, no ObjC calls, no heap allocations occur during audio rendering.
private final class PastoralDSPBuffer: @unchecked Sendable {
    static let totalSteps = 128 // 8 bars * 16 sixteenth steps
    static let delayCapacity = 131_072 // power of 2, supports up to 192 kHz sample rate
    static let delayMask = delayCapacity - 1

    let paramsPtr: UnsafeMutablePointer<PastoralControlParams>
    let statePtr: UnsafeMutablePointer<PastoralDSPState>
    let delayLeftPtr: UnsafeMutablePointer<Float>
    let delayRightPtr: UnsafeMutablePointer<Float>

    let marimbaSeqPtr: UnsafeMutablePointer<UInt8>
    let harpSeqPtr: UnsafeMutablePointer<UInt8>
    let bassSeqPtr: UnsafeMutablePointer<UInt8>
    let fluteSeqPtr: UnsafeMutablePointer<UInt8>
    let midiFreqPtr: UnsafeMutablePointer<Double>

    init(sampleRate: Double) {
        paramsPtr = .allocate(capacity: 1)
        paramsPtr.initialize(to: PastoralControlParams(targetCutoffHz: 2400.0, targetGain: 0.24))

        statePtr = .allocate(capacity: 1)
        statePtr.initialize(to: PastoralDSPState(sampleRate: sampleRate))

        delayLeftPtr = .allocate(capacity: Self.delayCapacity)
        delayLeftPtr.initialize(repeating: 0, count: Self.delayCapacity)

        delayRightPtr = .allocate(capacity: Self.delayCapacity)
        delayRightPtr.initialize(repeating: 0, count: Self.delayCapacity)

        marimbaSeqPtr = .allocate(capacity: Self.totalSteps)
        harpSeqPtr = .allocate(capacity: Self.totalSteps)
        bassSeqPtr = .allocate(capacity: Self.totalSteps)
        fluteSeqPtr = .allocate(capacity: Self.totalSteps)

        midiFreqPtr = .allocate(capacity: 128)
        for note in 0..<128 {
            midiFreqPtr[note] = 440.0 * pow(2.0, (Double(note) - 69.0) / 12.0)
        }

        // Original G-major 8-bar pastoral composition:
        // Bars: Gmaj7 | Em7 | Cmaj7 | D6 | G | Bm7 | Cmaj7 | D7sus4->D7
        let marimba: [UInt8] = [
            // Bar 1 (Gmaj7)
            71, 0, 74, 0, 79, 0, 78, 0, 74, 0, 71, 0, 67, 0, 0, 0,
            // Bar 2 (Em7)
            71, 0, 67, 0, 74, 0, 71, 0, 69, 0, 67, 0, 64, 0, 0, 0,
            // Bar 3 (Cmaj7)
            72, 0, 71, 0, 67, 0, 72, 0, 76, 0, 74, 0, 71, 0, 0, 0,
            // Bar 4 (D6)
            74, 0, 0, 0, 69, 0, 71, 0, 74, 0, 76, 0, 78, 0, 0, 0,
            // Bar 5 (G)
            79, 0, 78, 0, 74, 0, 71, 0, 74, 0, 0, 0, 67, 0, 0, 0,
            // Bar 6 (Bm7)
            74, 0, 78, 0, 81, 0, 78, 0, 74, 0, 71, 0, 69, 0, 0, 0,
            // Bar 7 (Cmaj7)
            76, 0, 74, 0, 72, 0, 71, 0, 67, 0, 71, 0, 72, 0, 0, 0,
            // Bar 8 (D7sus4 -> D7)
            74, 0, 72, 0, 71, 0, 69, 0, 66, 0, 69, 0, 74, 0, 0, 0
        ]

        let harp: [UInt8] = [
            // Bar 1 (Gmaj7)
            55, 0, 59, 0, 62, 0, 66, 0, 67, 0, 66, 0, 62, 0, 59, 0,
            // Bar 2 (Em7)
            52, 0, 55, 0, 59, 0, 62, 0, 64, 0, 62, 0, 59, 0, 55, 0,
            // Bar 3 (Cmaj7)
            48, 0, 55, 0, 59, 0, 60, 0, 64, 0, 60, 0, 59, 0, 55, 0,
            // Bar 4 (D6)
            50, 0, 54, 0, 57, 0, 59, 0, 62, 0, 59, 0, 57, 0, 54, 0,
            // Bar 5 (G)
            55, 0, 59, 0, 62, 0, 67, 0, 62, 0, 59, 0, 67, 0, 62, 0,
            // Bar 6 (Bm7)
            47, 0, 54, 0, 57, 0, 59, 0, 62, 0, 59, 0, 57, 0, 54, 0,
            // Bar 7 (Cmaj7)
            48, 0, 55, 0, 59, 0, 64, 0, 67, 0, 64, 0, 59, 0, 55, 0,
            // Bar 8 (D7sus4 -> D7)
            50, 0, 55, 0, 57, 0, 60, 0, 50, 0, 54, 0, 57, 0, 60, 0
        ]

        let bass: [UInt8] = [
            // Bar 1 (G)
            43, 0, 0, 0, 0, 0, 0, 0, 50, 0, 0, 0, 0, 0, 0, 0,
            // Bar 2 (E)
            40, 0, 0, 0, 0, 0, 0, 0, 47, 0, 0, 0, 0, 0, 0, 0,
            // Bar 3 (C)
            48, 0, 0, 0, 0, 0, 0, 0, 43, 0, 0, 0, 0, 0, 0, 0,
            // Bar 4 (D)
            50, 0, 0, 0, 0, 0, 0, 0, 45, 0, 0, 0, 0, 0, 0, 0,
            // Bar 5 (G)
            43, 0, 0, 0, 0, 0, 0, 0, 50, 0, 0, 0, 47, 0, 0, 0,
            // Bar 6 (B)
            47, 0, 0, 0, 0, 0, 0, 0, 42, 0, 0, 0, 0, 0, 0, 0,
            // Bar 7 (C)
            48, 0, 0, 0, 0, 0, 0, 0, 43, 0, 0, 0, 0, 0, 0, 0,
            // Bar 8 (D)
            50, 0, 0, 0, 0, 0, 0, 0, 45, 0, 0, 0, 50, 0, 0, 0
        ]

        // Vibrato flute enters softly on bars 5–8 (indices 64...127)
        let flute: [UInt8] = [
            // Bars 1–4 silent
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            // Bar 5
            71, 0, 0, 0, 0, 0, 0, 0, 74, 0, 0, 0, 79, 0, 0, 0,
            // Bar 6
            78, 0, 0, 0, 0, 0, 0, 0, 74, 0, 0, 0, 0, 0, 0, 0,
            // Bar 7
            76, 0, 0, 0, 0, 0, 0, 0, 79, 0, 0, 0, 76, 0, 0, 0,
            // Bar 8
            74, 0, 0, 0, 0, 0, 0, 0, 78, 0, 0, 0, 0, 0, 0, 0
        ]

        for i in 0..<Self.totalSteps {
            marimbaSeqPtr[i] = marimba[i]
            harpSeqPtr[i] = harp[i]
            bassSeqPtr[i] = bass[i]
            fluteSeqPtr[i] = flute[i]
        }
    }

    func resetState() {
        let sr = statePtr.pointee.sampleRate
        let cutoff = paramsPtr.pointee.targetCutoffHz
        let gain = paramsPtr.pointee.targetGain
        var fresh = PastoralDSPState(sampleRate: sr)
        fresh.smoothedCutoff = cutoff
        fresh.smoothedGain = gain
        fresh.lpAlpha = 1.0 - exp(-2.0 * Double.pi * min(max(cutoff, 200.0), sr * 0.42) / sr)
        statePtr.pointee = fresh
        delayLeftPtr.update(repeating: 0, count: Self.delayCapacity)
        delayRightPtr.update(repeating: 0, count: Self.delayCapacity)
    }

    func renderSample() -> (Float, Float) {
        let state = statePtr
        let sr = state.pointee.sampleRate
        let invSR = 1.0 / sr
        let twoPi = 2.0 * Double.pi

        // Advance step sequencer
        if state.pointee.samplesUntilNextStep <= 0 {
            let step = state.pointee.stepIndex
            state.pointee.stepIndex = (step + 1) & (Self.totalSteps - 1)
            state.pointee.samplesUntilNextStep = state.pointee.samplesPerStep

            let mNote = Int(marimbaSeqPtr[step])
            if mNote > 0 && mNote < 128 {
                state.pointee.marimba = VoiceState(
                    active: true,
                    frequency: midiFreqPtr[mNote],
                    phase: 0.0,
                    age: 0.0,
                    duration: 0.44,
                    velocity: 0.34,
                    pan: 0.42
                )
            }

            let hNote = Int(harpSeqPtr[step])
            if hNote > 0 && hNote < 128 {
                let harpPan = (step & 2) == 0 ? 0.28 : 0.72
                state.pointee.harp = VoiceState(
                    active: true,
                    frequency: midiFreqPtr[hNote],
                    phase: 0.0,
                    age: 0.0,
                    duration: 0.62,
                    velocity: 0.22,
                    pan: harpPan
                )
            }

            let bNote = Int(bassSeqPtr[step])
            if bNote > 0 && bNote < 128 {
                state.pointee.bass = VoiceState(
                    active: true,
                    frequency: midiFreqPtr[bNote],
                    phase: 0.0,
                    age: 0.0,
                    duration: 0.85,
                    velocity: 0.34,
                    pan: 0.50
                )
            }

            let fNote = Int(fluteSeqPtr[step])
            if fNote > 0 && fNote < 128 {
                state.pointee.flute = VoiceState(
                    active: true,
                    frequency: midiFreqPtr[fNote],
                    phase: 0.0,
                    age: 0.0,
                    duration: 1.25,
                    velocity: 0.16,
                    pan: 0.58
                )
            }
        }
        state.pointee.samplesUntilNextStep -= 1

        var dryL = 0.0
        var dryR = 0.0

        // Voice 1: Warm woody marimba
        if state.pointee.marimba.active {
            var v = state.pointee.marimba
            v.phase += v.frequency * invSR
            let attack = min(v.age / 0.004, 1.0)
            let env = exp(-v.age * 7.8) * attack * v.velocity
            let overEnv = exp(-v.age * 20.0)
            let s = (sin(twoPi * v.phase) + 0.16 * sin(twoPi * v.phase * 3.98) * overEnv) * env
            dryL += s * (1.0 - v.pan * 0.5)
            dryR += s * (0.5 + v.pan * 0.5)
            v.age += invSR
            if v.age >= v.duration { v.active = false }
            state.pointee.marimba = v
        }

        // Voice 2: Sparkling pastoral harp arpeggio
        if state.pointee.harp.active {
            var v = state.pointee.harp
            v.phase += v.frequency * invSR
            let attack = min(v.age / 0.003, 1.0)
            let env = exp(-v.age * 5.6) * attack * v.velocity
            let s = (sin(twoPi * v.phase) + 0.24 * sin(twoPi * v.phase * 2.0) * exp(-v.age * 11.0)) * env
            dryL += s * (1.0 - v.pan * 0.6)
            dryR += s * (0.4 + v.pan * 0.6)
            v.age += invSR
            if v.age >= v.duration { v.active = false }
            state.pointee.harp = v
        }

        // Voice 3: Soft upright bass
        if state.pointee.bass.active {
            var v = state.pointee.bass
            v.phase += v.frequency * invSR
            let attack = min(v.age / 0.010, 1.0)
            let env = exp(-v.age * 3.6) * attack * v.velocity
            let s = (sin(twoPi * v.phase) * 0.82 + sin(twoPi * v.phase * 2.0) * 0.18) * env
            dryL += s * 0.72
            dryR += s * 0.72
            v.age += invSR
            if v.age >= v.duration { v.active = false }
            state.pointee.bass = v
        }

        // Voice 4: Breathy vibrato flute (bars 5–8)
        if state.pointee.flute.active {
            var v = state.pointee.flute
            state.pointee.vibratoPhase += 5.2 * invSR
            if state.pointee.vibratoPhase >= 1.0 {
                state.pointee.vibratoPhase -= 1.0
            }
            let vibDepth = min(v.age / 0.25, 1.0) * 0.0055
            let instFreq = v.frequency * (1.0 + vibDepth * sin(twoPi * state.pointee.vibratoPhase))
            v.phase += instFreq * invSR

            let attack = min(v.age / 0.085, 1.0)
            let remaining = v.duration - v.age
            let release = remaining < 0.22 ? max(remaining / 0.22, 0.0) : 1.0
            let env = attack * release * v.velocity
            let tri = 4.0 * abs(v.phase - floor(v.phase + 0.5)) - 1.0
            let s = (sin(twoPi * v.phase) * 0.82 + tri * 0.18) * env
            dryL += s * (1.0 - v.pan * 0.5)
            dryR += s * (0.5 + v.pan * 0.5)
            v.age += invSR
            if v.age >= v.duration { v.active = false }
            state.pointee.flute = v
        }

        // Gentle filtered dotted-eighth stereo delay
        let writeIdx = state.pointee.delayWriteIndex
        let readIdx = (writeIdx - state.pointee.delaySamples) & Self.delayMask
        let fbL = Double(delayLeftPtr[readIdx])
        let fbR = Double(delayRightPtr[readIdx])

        state.pointee.delayLpL += 0.18 * (fbL - state.pointee.delayLpL)
        state.pointee.delayLpR += 0.18 * (fbR - state.pointee.delayLpR)

        delayLeftPtr[writeIdx] = Float(dryL + state.pointee.delayLpR * 0.26)
        delayRightPtr[writeIdx] = Float(dryR + state.pointee.delayLpL * 0.26)
        state.pointee.delayWriteIndex = (writeIdx + 1) & Self.delayMask

        let mixedL = dryL + state.pointee.delayLpL * 0.20
        let mixedR = dryR + state.pointee.delayLpR * 0.20

        // Control-rate smooth cutoff & gain ramping (every 32 frames -> zero zipper noise)
        if state.pointee.controlCounter == 0 {
            let targetCutoff = paramsPtr.pointee.targetCutoffHz
            let targetGain = paramsPtr.pointee.targetGain
            state.pointee.smoothedCutoff += 0.0085 * (targetCutoff - state.pointee.smoothedCutoff)
            state.pointee.smoothedGain += 0.0085 * (targetGain - state.pointee.smoothedGain)
            let clamped = min(max(state.pointee.smoothedCutoff, 200.0), sr * 0.42)
            state.pointee.lpAlpha = 1.0 - exp(-twoPi * clamped * invSR)
            state.pointee.controlCounter = 32
        }
        state.pointee.controlCounter -= 1

        // 2-stage cascaded one-pole low-pass (12 dB/oct, warm music-box lullaby sweep)
        let alpha = state.pointee.lpAlpha
        state.pointee.lp1L += alpha * (mixedL - state.pointee.lp1L)
        state.pointee.lp2L += alpha * (state.pointee.lp1L - state.pointee.lp2L)
        state.pointee.lp1R += alpha * (mixedR - state.pointee.lp1R)
        state.pointee.lp2R += alpha * (state.pointee.lp1R - state.pointee.lp2R)

        let gain = state.pointee.smoothedGain
        let outL = Float(tanh(state.pointee.lp2L * 1.45) * gain)
        let outR = Float(tanh(state.pointee.lp2R * 1.45) * gain)
        return (outL, outR)
    }

    deinit {
        paramsPtr.deallocate()
        statePtr.deallocate()
        delayLeftPtr.deallocate()
        delayRightPtr.deallocate()
        marimbaSeqPtr.deallocate()
        harpSeqPtr.deallocate()
        bassSeqPtr.deallocate()
        fluteSeqPtr.deallocate()
        midiFreqPtr.deallocate()
    }
}

private final class PastoralSynthEngine: @unchecked Sendable {
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var dspBuffer: PastoralDSPBuffer?
    private var desiredLullaby: Bool = false

    func setLullaby(_ isLullaby: Bool) {
        desiredLullaby = isLullaby
        guard let dspBuffer else { return }
        applyLullaby(isLullaby, to: dspBuffer)
    }

    private func applyLullaby(_ isLullaby: Bool, to dsp: PastoralDSPBuffer) {
        dsp.paramsPtr.pointee.targetCutoffHz = isLullaby ? 950.0 : 2400.0
        dsp.paramsPtr.pointee.targetGain = isLullaby ? 0.14 : 0.24
    }

    func start() -> Bool {
        if engine?.isRunning == true {
            return true
        }

        let engine = AVAudioEngine()
        let hwRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = (hwRate >= 8_000 && hwRate <= 192_000) ? hwRate : 44_100.0

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            return false
        }

        let dsp = dspBuffer ?? PastoralDSPBuffer(sampleRate: sampleRate)
        applyLullaby(desiredLullaby, to: dsp)
        dsp.resetState()
        self.dspBuffer = dsp

        let node = AVAudioSourceNode(format: format) { isSilence, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let frames = Int(frameCount)
            guard !abl.isEmpty else {
                isSilence.pointee = true
                return noErr
            }

            isSilence.pointee = false
            if abl.count >= 2,
               let leftData = abl[0].mData?.assumingMemoryBound(to: Float.self),
               let rightData = abl[1].mData?.assumingMemoryBound(to: Float.self) {
                for frame in 0..<frames {
                    let (l, r) = dsp.renderSample()
                    leftData[frame] = l
                    rightData[frame] = r
                }
            } else if let data = abl[0].mData?.assumingMemoryBound(to: Float.self) {
                let channels = Int(abl[0].mNumberChannels)
                if channels >= 2 {
                    for frame in 0..<frames {
                        let (l, r) = dsp.renderSample()
                        let base = frame * channels
                        data[base] = l
                        data[base + 1] = r
                    }
                } else {
                    for frame in 0..<frames {
                        let (l, r) = dsp.renderSample()
                        data[frame] = (l + r) * 0.5
                    }
                }
            }
            return noErr
        }

        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)

        do {
            try engine.start()
        } catch {
            engine.detach(node)
            return false
        }

        self.engine = engine
        self.sourceNode = node
        return true
    }

    func stop() {
        engine?.stop()
        if let engine, let sourceNode {
            engine.detach(sourceNode)
        }
        sourceNode = nil
        engine = nil
    }

    deinit {
        stop()
    }
}
