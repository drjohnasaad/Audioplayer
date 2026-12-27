import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// What the listener hears from the song.
enum VoiceMode: String, CaseIterable, Identifiable {
    case original, karaoke, vocals
    var id: String { rawValue }
    var title: String {
        switch self { case .original: return "Original"; case .karaoke: return "Karaoke (Music Only)"; case .vocals: return "Vocals Only" }
    }
    var icon: String {
        switch self { case .original: return "music.note"; case .karaoke: return "music.mic"; case .vocals: return "person.wave.2.fill" }
    }
}

/// Playback v2 on AVAudioEngine so sound can be shaped:
/// file → left/right players → (stereo mixer | 3D environment) → 10-band EQ + boost → limiter → speaker.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var current: Track?
    @Published private(set) var isPlaying = false
    @Published var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var shuffle = false
    @Published var repeatOne = false
    @Published private(set) var loading = false
    @Published private(set) var voiceMode: VoiceMode = .original
    @Published var loadError: String?

    // Sound settings (saved)
    static let bandFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    @Published var bandGains: [Float] = (UserDefaults.standard.array(forKey: "eqGains") as? [Float]) ?? Array(repeating: 0, count: 10) {
        didSet { UserDefaults.standard.set(bandGains, forKey: "eqGains"); applyEQ() }
    }
    @Published var eqEnabled: Bool = UserDefaults.standard.object(forKey: "eqOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(eqEnabled, forKey: "eqOn"); applyEQ() }
    }
    @Published var boostDB: Float = UserDefaults.standard.object(forKey: "boostDB") as? Float ?? 0 {
        didSet { UserDefaults.standard.set(boostDB, forKey: "boostDB"); applyEQ() }
    }
    @Published var spatial3D: Bool = UserDefaults.standard.bool(forKey: "spatial3D") {
        didSet { UserDefaults.standard.set(spatial3D, forKey: "spatial3D"); rebuildGraphKeepingPosition() }
    }
    @Published var spatialWidth: Float = UserDefaults.standard.object(forKey: "spatialWidth") as? Float ?? 0.6 {
        didSet { UserDefaults.standard.set(spatialWidth, forKey: "spatialWidth"); applySpatial() }
    }
    @Published var roomAmount: Float = UserDefaults.standard.object(forKey: "roomAmount") as? Float ?? 0.25 {
        didSet { UserDefaults.standard.set(roomAmount, forKey: "roomAmount"); applySpatial() }
    }

    private var queue: [Track] = []
    private var index = 0

    // Engine
    private let engine = AVAudioEngine()
    private let left = AVAudioPlayerNode()
    private let right = AVAudioPlayerNode()
    private let stereoMix = AVAudioMixerNode()
    private let env = AVAudioEnvironmentNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 10)
    private let limiter: AVAudioUnitEffect = {
        let d = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
                                          componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        return AVAudioUnitEffect(audioComponentDescription: d)
    }()

    private var reader: StereoReader?
    private var sampleRate: Double = 44100
    private var baseFrame: AVAudioFramePosition = 0
    private var generation = 0
    private var pendingBuffers = 0
    private var readerFinished = false
    private var ticker: Timer?
    private var releaseAccess: (() -> Void)?
    private var sourceURL: URL?

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        engine.attach(left); engine.attach(right); engine.attach(stereoMix); engine.attach(env)
        engine.attach(eq); engine.attach(limiter)
        for (i, f) in Self.bandFrequencies.enumerated() {
            let b = eq.bands[i]
            b.filterType = i == 0 ? .lowShelf : (i == 9 ? .highShelf : .parametric)
            b.frequency = f
            b.bandwidth = 1.0
            b.bypass = false
        }
        connectGraph(sampleRate: 44100)
        applyEQ(); applySpatial()
        Spectrum.shared.attach(to: engine.mainMixerNode)

        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            Task { @MainActor in if type == .began { Player.shared.pause() } }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            Task { @MainActor in if reason == .oldDeviceUnavailable { Player.shared.pause() } }
        }
        nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            Task { @MainActor in Player.shared.rebuildGraphKeepingPosition() }
        }
        setupRemote()
    }

    // MARK: Graph

    private func connectGraph(sampleRate sr: Double) {
        sampleRate = sr
        let mono = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        let stereo = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
        for n in [left, right, stereoMix, env, eq, limiter] as [AVAudioNode] { engine.disconnectNodeOutput(n) }
        if spatial3D {
            engine.connect(left, to: env, format: mono)
            engine.connect(right, to: env, format: mono)
            engine.connect(env, to: eq, format: stereo)
        } else {
            engine.connect(left, to: stereoMix, format: mono)
            engine.connect(right, to: stereoMix, format: mono)
            engine.connect(stereoMix, to: eq, format: stereo)
            left.pan = -1; right.pan = 1
        }
        engine.connect(eq, to: limiter, format: stereo)
        engine.connect(limiter, to: engine.mainMixerNode, format: stereo)
        applySpatial()
    }

    private func applyEQ() {
        for (i, g) in bandGains.enumerated() where i < eq.bands.count {
            eq.bands[i].gain = eqEnabled ? max(-12, min(12, g)) : 0
        }
        eq.globalGain = boostDB
    }

    private func applySpatial() {
        env.renderingAlgorithm = .HRTFHQ
        let w = 0.6 + spatialWidth * 2.4
        left.position = AVAudio3DPoint(x: -w, y: 0, z: -1.2)
        right.position = AVAudio3DPoint(x: w, y: 0, z: -1.2)
        env.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        env.distanceAttenuationParameters.distanceAttenuationModel = .inverse
        env.distanceAttenuationParameters.referenceDistance = 3
        env.reverbParameters.enable = roomAmount > 0.01
        env.reverbParameters.loadFactoryReverbPreset(.mediumRoom)
        env.reverbParameters.level = -30 + roomAmount * 24
        left.reverbBlend = roomAmount * 0.6
        right.reverbBlend = roomAmount * 0.6
        env.outputVolume = 1.0
    }

    private func rebuildGraphKeepingPosition() {
        guard current != nil else { engine.stop(); connectGraph(sampleRate: sampleRate); return }
        let t = time, wasPlaying = isPlaying
        stopNodes()
        engine.stop()
        connectGraph(sampleRate: sampleRate)
        startFrom(t, play: wasPlaying)
    }

    // MARK: Queue

    func play(_ track: Track, in list: [Track]) {
        queue = shuffle ? list.shuffled() : list
        index = queue.firstIndex(where: { $0.id == track.id }) ?? 0
        if shuffle, let i = queue.firstIndex(where: { $0.id == track.id }) { queue.swapAt(0, i); index = 0 }
        load(startAt: Library.shared.track(track.id)?.resumeAt ?? 0)
    }

    // MARK: Last played & resume

    private var lastSave = Date.distantPast
    func savePosition(force: Bool = false) {
        guard let c = current, duration > 0 else { return }
        guard force || Date().timeIntervalSince(lastSave) > 5 else { return }
        lastSave = Date()
        let t = time
        let keep = t > 10 && t < duration - 10
        Library.shared.update(c.id) { $0.resumeAt = keep ? t : nil }
    }

    /// On launch: put the last song back in the mini player, paused where it stopped.
    func restoreLast() {
        guard current == nil, let id = UserDefaults.standard.string(forKey: "lastTrackID"),
              let t = Library.shared.track(id) else { return }
        queue = Library.shared.tracks
        index = queue.firstIndex(where: { $0.id == id }) ?? 0
        load(startAt: t.resumeAt ?? 0, autoplay: false)
    }

    private func load(startAt: Double = 0, autoplay: Bool = true) {
        guard queue.indices.contains(index) else { return }
        if current != nil { savePosition(force: true) }
        let track = Library.shared.track(queue[index].id) ?? queue[index]
        current = track
        if autoplay { Library.shared.update(track.id) { $0.lastPlayedAt = Date() } }
        UserDefaults.standard.set(track.id, forKey: "lastTrackID")
        duration = track.duration
        time = startAt
        loadError = nil
        loading = true
        stopNodes()
        generation += 1
        let gen = generation
        if track.transcriptState != .done { Transcriber.shared.prioritize(track.id) }
        Task {
            do {
                let url = try await self.playableURL(for: track, mode: self.voiceMode)
                guard gen == self.generation else { return }
                try self.open(url)
                self.loading = false
                self.startFrom(startAt, play: autoplay)
            } catch {
                guard gen == self.generation else { return }
                self.loading = false
                self.loadError = "Couldn't play this file."
                self.isPlaying = false
            }
        }
    }

    /// The file to read for this mode: the AI stem when it exists, otherwise the original (exported once if it's a Music-app song).
    private func playableURL(for track: Track, mode: VoiceMode) async throws -> URL {
        if mode != .original, let stem = Separator.shared.stemURL(track.id, vocals: mode == .vocals) { return stem }
        releaseAccess?(); releaseAccess = nil
        guard let resolved = Library.shared.resolveURL(for: track) else { throw Transcriber.TranscribeError.unreadable }
        releaseAccess = resolved.1
        return try await Self.cachedReadable(resolved.0, id: track.id)
    }

    /// AVAudioFile can't open Music-library (ipod-library://) URLs; export them once and keep the copy.
    static func cachedReadable(_ url: URL, id: String) async throws -> URL {
        if url.isFileURL { return url }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("exports")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = id.replacingOccurrences(of: "/", with: "_")
        let out = dir.appendingPathComponent(safe + ".m4a")
        if FileManager.default.fileExists(atPath: out.path), (try? AVAudioFile(forReading: out)) != nil { return out }
        if let f = try? AVAudioFile(forReading: url) { _ = f; return url }
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Transcriber.TranscribeError.unreadable }
        let tmp = dir.appendingPathComponent(UUID().uuidString + ".m4a")
        export.outputURL = tmp
        export.outputFileType = .m4a
        await export.export()
        guard export.status == .completed else { throw Transcriber.TranscribeError.unreadable }
        try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: tmp, to: out)
        return out
    }

    private func open(_ url: URL) throws {
        let r = try StereoReader(url: url)
        reader = r
        sourceURL = url
        if r.sampleRate != sampleRate || !engine.isRunning {
            engine.stop()
            connectGraph(sampleRate: r.sampleRate)
        }
        let d = Double(r.length) / r.sampleRate
        if d > 0 { duration = d }
    }

    // MARK: Transport

    private func stopNodes() {
        generation += 1
        left.stop(); right.stop()
        pendingBuffers = 0
        ticker?.invalidate(); ticker = nil
    }

    private func startFrom(_ seconds: Double, play: Bool) {
        guard let reader else { return }
        stopNodes()
        let gen = generation
        let frame = AVAudioFramePosition(max(0, min(seconds, max(duration - 0.2, 0))) * reader.sampleRate)
        reader.seek(frame)
        baseFrame = frame
        time = Double(frame) / reader.sampleRate
        readerFinished = false
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
        } catch { loadError = "Audio output is busy."; return }
        for _ in 0..<4 { scheduleNext(gen) }
        if play {
            left.play(); right.play()
            isPlaying = true
        } else {
            isPlaying = false
        }
        startTicker()
        updateNowPlaying()
    }

    private func scheduleNext(_ gen: Int) {
        guard gen == generation, let reader else { return }
        guard let pair = reader.next(frames: AVAudioFrameCount(reader.sampleRate * 0.5), mode: Separator.shared.stemURL(current?.id ?? "", vocals: voiceMode == .vocals) == nil ? voiceMode : .original) else {
            readerFinished = true
            if pendingBuffers == 0 { trackEnded() }
            return
        }
        pendingBuffers += 1
        right.scheduleBuffer(pair.1, completionHandler: nil)
        left.scheduleBuffer(pair.0, completionCallbackType: .dataPlayedBack) { _ in
            Task { @MainActor in
                let me = Player.shared
                guard gen == me.generation else { return }
                me.pendingBuffers -= 1
                me.scheduleNext(gen)
                if me.readerFinished && me.pendingBuffers == 0 { me.trackEnded() }
            }
        }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            Task { @MainActor in Player.shared.tick() }
        }
    }

    private func tick() {
        guard isPlaying, let nodeTime = left.lastRenderTime, let pt = left.playerTime(forNodeTime: nodeTime) else { return }
        let t = Double(baseFrame + pt.sampleTime) / sampleRate
        if t.isFinite, t >= 0 { time = min(t, duration) }
        savePosition()
    }

    /// Used by the sleep timer to fade out (0...1), applied on top of the user's volume.
    func setFadeVolume(_ v: Float) { engine.mainMixerNode.outputVolume = max(0, min(v, 1)) }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        guard current != nil, isPlaying else { return }
        tick()
        engine.pause()
        isPlaying = false
        savePosition(force: true)
        Spectrum.shared.fadeOut()
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        if reader == nil { load(startAt: time); return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
        } catch { return }
        if !left.isPlaying { left.play(); right.play() }
        isPlaying = true
        if let c = current { Library.shared.update(c.id) { $0.lastPlayedAt = Date() } }
        updateNowPlaying()
    }

    func next() {
        guard !queue.isEmpty else { return }
        index = (index + 1) % queue.count
        load()
    }

    func previous() {
        if time > 3 { seek(0); return }
        guard !queue.isEmpty else { return }
        index = (index - 1 + queue.count) % queue.count
        load()
    }

    func seek(_ seconds: Double) {
        guard current != nil, reader != nil else { return }
        startFrom(seconds, play: isPlaying)
    }

    func skip(_ delta: Double) { seek(time + delta) }

    func setVoiceMode(_ mode: VoiceMode) {
        guard mode != voiceMode else { return }
        voiceMode = mode
        guard let c = current else { return }
        let t = time, playing = isPlaying
        load(startAt: t, autoplay: playing)
        _ = c
    }

    /// Called by the separator when stems finish for the song that's playing.
    func stemsReady(for id: String) {
        guard current?.id == id, voiceMode != .original else { return }
        load(startAt: time, autoplay: isPlaying)
    }

    private func trackEnded() {
        if let c = current { Library.shared.update(c.id) { $0.resumeAt = nil } }
        time = 0
        if repeatOne { startFrom(0, play: true); return }
        next()
    }

    func refreshCurrent() {
        if let c = current, let fresh = Library.shared.track(c.id) { current = fresh; updateNowPlaying() }
    }

    private func updateNowPlaying() {
        guard let t = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.title,
            MPMediaItemPropertyArtist: t.displayArtist,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let img = Artwork.shared.image(for: t) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { _ in Task { @MainActor in Player.shared.resume() }; return .success }
        c.pauseCommand.addTarget { _ in Task { @MainActor in Player.shared.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { _ in Task { @MainActor in Player.shared.toggle() }; return .success }
        c.nextTrackCommand.addTarget { _ in Task { @MainActor in Player.shared.next() }; return .success }
        c.previousTrackCommand.addTarget { _ in Task { @MainActor in Player.shared.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { e in
            if let e = e as? MPChangePlaybackPositionCommandEvent {
                let pos = e.positionTime
                Task { @MainActor in Player.shared.seek(pos) }
            }
            return .success
        }
    }

    // MARK: Presets
    static let presets: [(String, String, [Float])] = [
        ("Flat", "slider.horizontal.below.rectangle", [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        ("Bass Boost", "speaker.wave.3.fill", [7, 6, 4.5, 2, 0, 0, 0, 0, 0, 0]),
        ("Vocal / Speech", "mic.fill", [-3, -2, -1, 1, 3, 4, 4, 3, 1, 0]),
        ("Arabic Tarab", "music.quarternote.3", [2, 2, 1, 0, 1, 2, 3, 2, 1, 1]),
        ("Pop", "sparkles", [-1, 1, 3, 4, 2, 0, -1, -1, 1, 2]),
        ("Rock", "guitars.fill", [5, 4, 2, -1, -2, 0, 2, 4, 5, 5]),
        ("Hip-Hop", "headphones", [6, 5, 2, 1, -1, -1, 1, 0, 2, 3]),
        ("Classical", "pianokeys", [4, 3, 2, 1, -1, -1, 0, 2, 3, 4]),
        ("Treble Boost", "waveform.path.ecg", [0, 0, 0, 0, 0, 1, 3, 5, 6, 7]),
        ("Late Night", "moon.stars.fill", [-2, -1, 0, 1, 2, 2, 1, 0, -2, -3])
    ]
}

/// Reads a file in blocks and hands back separate left/right mono buffers, optionally
/// with a quick center-channel karaoke / vocal filter (used until the AI stems are ready).
final class StereoReader {
    let file: AVAudioFile
    let sampleRate: Double
    let length: AVAudioFramePosition
    private let mono: AVAudioFormat
    private var lowL: Float = 0, lowR: Float = 0, hp: Float = 0, hpPrev: Float = 0, lp: Float = 0

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        sampleRate = file.processingFormat.sampleRate
        length = file.length
        mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    }

    func seek(_ frame: AVAudioFramePosition) {
        file.framePosition = max(0, min(frame, length))
        lowL = 0; lowR = 0; hp = 0; hpPrev = 0; lp = 0
    }

    func next(frames: AVAudioFrameCount, mode: VoiceMode) -> (AVAudioPCMBuffer, AVAudioPCMBuffer)? {
        guard file.framePosition < length,
              let src = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
        do { try file.read(into: src, frameCount: frames) } catch { return nil }
        let n = Int(src.frameLength)
        guard n > 0, let ch = src.floatChannelData,
              let l = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(n)),
              let r = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        l.frameLength = AVAudioFrameCount(n); r.frameLength = AVAudioFrameCount(n)
        let inL = ch[0]
        let inR = src.format.channelCount > 1 ? ch[1] : ch[0]
        let oL = l.floatChannelData![0], oR = r.floatChannelData![0]
        let aLow = Float(1 - exp(-2 * Double.pi * 160 / sampleRate))     // bass kept in karaoke
        let aHP = Float(exp(-2 * Double.pi * 180 / sampleRate))          // voice band for vocals mode
        let aLP = Float(1 - exp(-2 * Double.pi * 6000 / sampleRate))
        switch mode {
        case .original:
            memcpy(oL, inL, n * 4); memcpy(oR, inR, n * 4)
        case .karaoke:
            for i in 0..<n {
                let mid = (inL[i] + inR[i]) * 0.5
                lowL += aLow * (mid - lowL)                // low-passed center = bass & kick
                let side = (inL[i] - inR[i]) * 0.5         // center-panned voice cancels out here
                oL[i] = side * 1.4 + lowL
                oR[i] = -side * 1.4 + lowL
            }
        case .vocals:
            for i in 0..<n {
                let mid = (inL[i] + inR[i]) * 0.5
                let side = (inL[i] - inR[i]) * 0.5
                let center = mid - abs(side) * (mid >= 0 ? 1 : -1) * 0.7
                hp = aHP * (hp + center - hpPrev); hpPrev = center   // high-pass 180 Hz
                lp += aLP * (hp - lp)                                 // low-pass 6 kHz
                oL[i] = lp * 1.3; oR[i] = lp * 1.3
            }
        }
        return (l, r)
    }
}
