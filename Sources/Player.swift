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

    // v3.0: speed (pitch kept), A–B loop, crossfade / gapless
    @Published private(set) var rate: Float = 1
    @Published var loopA: Double?
    @Published var loopB: Double?
    @Published var loopOn = false
    /// Seconds of fade-out / fade-in between songs (0 = off). Saved in Settings.
    static var crossfadeSeconds: Double { UserDefaults.standard.double(forKey: "crossfadeSeconds") }
    static var gapless: Bool { UserDefaults.standard.object(forKey: "gapless") as? Bool ?? true }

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

    // V. Free Music streams (internet radio, Archive / ccMixter / LibriVox) play through AVPlayer,
    // because AVAudioEngine can only read local files. Same session, Now Playing and remote commands.
    @Published private(set) var streaming = false
    @Published private(set) var isLive = false
    private var avp: AVPlayer?
    private var avpObserver: Any?
    private var avpEndObserver: NSObjectProtocol?
    private var streamQueue: [Track] = []
    private var streamIndex = 0
    private(set) var streamArtwork: UIImage?

    // Engine
    private let engine = AVAudioEngine()
    private let left = AVAudioPlayerNode()
    private let right = AVAudioPlayerNode()
    private let stereoMix = AVAudioMixerNode()
    private let env = AVAudioEnvironmentNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 10)
    private let timePitch = AVAudioUnitTimePitch()
    private var xfadeGain: Float = 1 { didSet { stereoMix.outputVolume = xfadeGain; env.outputVolume = xfadeGain } }
    private var fadeInStart: Date?
    // gapless: the next song's reader is scheduled right behind the current one
    private var scheduledFrames: AVAudioFramePosition = 0
    private var transitionSample: AVAudioFramePosition?
    private var transitionIndex: Int?
    private var transitionRelease: (() -> Void)?
    private var previousReader: StereoReader?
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
        engine.attach(eq); engine.attach(limiter); engine.attach(timePitch)
        timePitch.bypass = true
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
        for n in [left, right, stereoMix, env, eq, timePitch, limiter] as [AVAudioNode] { engine.disconnectNodeOutput(n) }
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
        engine.connect(eq, to: timePitch, format: stereo)
        engine.connect(timePitch, to: limiter, format: stereo)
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
        env.outputVolume = xfadeGain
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

    func play(_ track: Track, in list: [Track], startAt: Double? = nil) {
        queue = shuffle ? list.shuffled() : list
        if !queue.contains(where: { $0.id == track.id }) { queue.insert(track, at: 0) }
        index = queue.firstIndex(where: { $0.id == track.id }) ?? 0
        if shuffle, let i = queue.firstIndex(where: { $0.id == track.id }) { queue.swapAt(0, i); index = 0 }
        if KidsMode.shared.enabled { queue = queue.filter { Library.shared.track($0.id)?.kidsOK == true }; index = queue.firstIndex(where: { $0.id == track.id }) ?? 0 }
        load(startAt: startAt ?? Library.shared.track(track.id)?.resumeAt ?? PodcastStore.shared.resume(for: track) ?? 0)
    }

    // MARK: Speed (pitch kept)

    static let speeds: [Float] = [0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]
    /// Long audio (podcasts, talks, > 10 min) remembers its speed per item and per show.
    static func remembersSpeed(_ t: Track) -> Bool { t.duration > 600 || t.theme == "Talks & Podcasts" || t.id.contains("/Podcasts/") }
    private static func showKey(_ t: Track) -> String { "speed-show-" + (t.album.isEmpty ? t.artist : t.album) }

    func setRate(_ r: Float, remember: Bool = true) {
        rate = max(0.5, min(r, 2))
        timePitch.rate = rate
        timePitch.bypass = abs(rate - 1) < 0.01
        VideoMode.shared.setRate(rate)
        if streaming && !isLive && isPlaying { avp?.rate = rate }
        if remember, let c = current, Self.remembersSpeed(c) {
            Library.shared.update(c.id) { $0.speed = Double(self.rate) }
            UserDefaults.standard.set(Double(rate), forKey: Self.showKey(c))
        }
        updateNowPlaying()
    }

    private func restoreRate(for t: Track) {
        if Self.remembersSpeed(t) {
            let show = UserDefaults.standard.object(forKey: Self.showKey(t)) as? Double
            setRate(Float(t.speed ?? show ?? 1), remember: false)
        } else if !learning {
            setRate(1, remember: false)
        }
    }
    /// While the Learn panel is used, a song keeps the slowed speed across reloads.
    var learning = false

    // MARK: A–B loop

    func setLoopA() { loopA = time; if let b = loopB, b <= time + 0.3 { loopB = nil }; loopOn = loopB != nil }
    func setLoopB() { guard let a = loopA, time > a + 0.3 else { loopB = time; return }; loopB = time; loopOn = true }
    func clearLoop() { loopA = nil; loopB = nil; loopOn = false }
    /// Loops the lyric line under the playhead.
    func loopCurrentLineAt(_ a: Double, end: Double) {
        loopA = max(0, a - 0.15); loopB = end + 0.3; loopOn = true
        seek(loopA ?? 0)
    }
    func loopCurrentLine() {
        guard let t = current.flatMap({ Library.shared.track($0.id) }) else { return }
        let sync = t.sync
        let lt = sync.toLyrics(time)
        guard let i = t.transcript.lastIndex(where: { $0.start <= lt + 0.2 }) else { return }
        let l = t.transcript[i]
        let end = i + 1 < t.transcript.count ? min(t.transcript[i + 1].start, l.start + l.duration + 0.6) : l.start + l.duration + 0.6
        loopA = max(0, sync.toAudio(l.start) - 0.15); loopB = sync.toAudio(end); loopOn = true
        seek(loopA ?? 0)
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
        PodcastStore.shared.note(c, time: t, duration: duration, force: force)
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
        if VideoMode.shared.active { VideoMode.shared.stop() }
        stopStream()
        if current != nil { savePosition(force: true) }
        let track = Library.shared.track(queue[index].id) ?? queue[index]
        if current?.id != track.id { clearLoop() }
        clearTransition()
        current = track
        EpisodeLyrics.shared.attach(track)
        if autoplay { Library.shared.update(track.id) { $0.lastPlayedAt = Date(); $0.playCount = ($0.playCount ?? 0) + 1 } }
        restoreRate(for: track)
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
        // Files AVAudioFile can read are used as they are; others (e.g. the sound of a .mov video) are exported once.
        if url.isFileURL, (try? AVAudioFile(forReading: url)) != nil { return url }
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
        if transitionSample != nil, let prev = previousReader { reader = prev; transitionRelease?() }
        clearTransition()
        guard let reader else { return }
        stopNodes()
        scheduledFrames = 0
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
            if transitionSample == nil, let nxt = prepareGapless() {
                previousReader = reader
                self.reader = nxt.0
                transitionSample = scheduledFrames
                transitionIndex = nxt.1
                transitionRelease = nxt.2
                scheduleNext(gen)
                return
            }
            readerFinished = true
            if pendingBuffers == 0 { trackEnded() }
            return
        }
        pendingBuffers += 1
        scheduledFrames += AVAudioFramePosition(pair.0.frameLength)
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
        ticker = Timer.scheduledTimer(withTimeInterval: OfflineMode.isOn ? 0.25 : 0.1, repeats: true) { _ in
            Task { @MainActor in Player.shared.tick() }
        }
    }

    private func tick() {
        guard isPlaying, let nodeTime = left.lastRenderTime, let pt = left.playerTime(forNodeTime: nodeTime) else { return }
        if let b = transitionSample, pt.sampleTime >= b { commitTransition(boundary: b) }
        let t = Double(baseFrame + pt.sampleTime) / sampleRate
        if t.isFinite, t >= 0 { time = min(t, duration) }
        savePosition()
        // A–B loop
        if loopOn, let a = loopA, let b = loopB, b > a, time >= b { seek(a); return }
        // crossfade: fade out at the end, fade in after an automatic change of song
        let xf = Self.crossfadeSeconds
        if let s = fadeInStart, xf > 0 {
            let f = Date().timeIntervalSince(s) / xf
            xfadeGain = Float(min(1, max(0.05, f)))
            if f >= 1 { fadeInStart = nil }
        } else if xf > 0, !repeatOne, !loopOn, duration > xf * 2 + 5, duration - time <= xf {
            xfadeGain = Float(max(0, (duration - time) / xf))
        } else if xfadeGain != 1 {
            xfadeGain = 1
        }
    }

    // MARK: Gapless

    private func clearTransition() {
        transitionSample = nil; transitionIndex = nil; transitionRelease = nil; previousReader = nil
    }

    /// The next song's reader, when it can follow the current one without a gap
    /// (crossfade off, same sample rate, readable file, no loop / repeat / end-of-song sleep).
    private func prepareGapless() -> (StereoReader, Int, () -> Void)? {
        guard Self.gapless, Self.crossfadeSeconds == 0, !repeatOne, !loopOn, voiceMode == .original,
              SleepTimer.shared.mode != .endOfSong, queue.count > 1 else { return nil }
        let ni = (index + 1) % queue.count
        guard let t = Library.shared.track(queue[ni].id), let resolved = Library.shared.resolveURL(for: t) else { return nil }
        var url = resolved.0
        if !url.isFileURL {
            let cached = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("exports").appendingPathComponent(t.id.replacingOccurrences(of: "/", with: "_") + ".m4a")
            guard FileManager.default.fileExists(atPath: cached.path) else { resolved.1(); return nil }
            url = cached
        }
        guard let r = try? StereoReader(url: url), r.sampleRate == sampleRate else { resolved.1(); return nil }
        return (r, ni, resolved.1)
    }

    private func commitTransition(boundary: AVAudioFramePosition) {
        guard let ni = transitionIndex, queue.indices.contains(ni) else { clearTransition(); return }
        if let c = current { Library.shared.update(c.id) { $0.resumeAt = nil } }
        releaseAccess?()
        releaseAccess = transitionRelease
        index = ni
        let track = Library.shared.track(queue[ni].id) ?? queue[ni]
        current = track
        baseFrame = -boundary
        if let r = reader { duration = Double(r.length) / r.sampleRate }
        Library.shared.update(track.id) { $0.lastPlayedAt = Date(); $0.playCount = ($0.playCount ?? 0) + 1 }
        UserDefaults.standard.set(track.id, forKey: "lastTrackID")
        restoreRate(for: track)
        clearLoop()
        clearTransition()
        if track.transcriptState != .done { Transcriber.shared.prioritize(track.id) }
        updateNowPlaying()
    }

    /// Used by the sleep timer to fade out (0...1), applied on top of the user's volume.
    func setFadeVolume(_ v: Float) { engine.mainMixerNode.outputVolume = max(0, min(v, 1)); avp?.volume = max(0, min(v, 1)) }

    func toggle() { isPlaying ? pause() : resume() }

    func pause() {
        guard current != nil, isPlaying else { return }
        if VideoMode.shared.active { VideoMode.shared.pause(); isPlaying = false; savePosition(force: true); updateNowPlaying(); return }
        if streaming { avp?.pause(); isPlaying = false; PodcastStore.shared.note(current, time: time, duration: duration, force: true); updateNowPlaying(); return }
        tick()
        engine.pause()
        isPlaying = false
        savePosition(force: true)
        Spectrum.shared.fadeOut()
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        if VideoMode.shared.active {
            try? AVAudioSession.sharedInstance().setActive(true)
            VideoMode.shared.play(rate: rate); isPlaying = true; updateNowPlaying(); return
        }
        if streaming {
            try? AVAudioSession.sharedInstance().setActive(true)
            if isLive { avp?.currentItem?.seek(to: .positiveInfinity, completionHandler: nil) }   // radio: back to live
            avp?.playImmediately(atRate: isLive ? 1 : rate); isPlaying = true; updateNowPlaying(); return
        }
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
        if streaming { if streamQueue.count > 1 { startStream(at: (streamIndex + 1) % streamQueue.count) }; return }
        guard !queue.isEmpty else { return }
        index = (index + 1) % queue.count
        load()
    }

    func previous() {
        if streaming {
            if !isLive && time > 3 { seek(0) } else if streamQueue.count > 1 { startStream(at: (streamIndex - 1 + streamQueue.count) % streamQueue.count) }
            return
        }
        if time > 3 { seek(0); return }
        guard !queue.isEmpty else { return }
        index = (index - 1 + queue.count) % queue.count
        load()
    }

    func seek(_ seconds: Double) {
        if VideoMode.shared.active { VideoMode.shared.seek(seconds); time = seconds; updateNowPlaying(); return }
        if streaming {
            guard !isLive else { return }
            avp?.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600)); time = seconds; updateNowPlaying(); return
        }
        guard current != nil, reader != nil else { return }
        startFrom(seconds, play: isPlaying)
    }

    func skip(_ delta: Double) { seek(time + delta) }

    func setVoiceMode(_ mode: VoiceMode) {
        guard mode != voiceMode, !streaming else { return }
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
        if let c = current { Library.shared.update(c.id) { $0.resumeAt = nil }; PodcastStore.shared.finished(c) }
        time = 0
        if repeatOne { startFrom(0, play: true); return }
        if loopOn, let a = loopA { startFrom(a, play: true); return }
        if Self.crossfadeSeconds > 0 { xfadeGain = 0.05; fadeInStart = Date() }
        next()
    }

    // MARK: Video files (X)

    /// Switches the current video file from the audio engine to video playback at the same moment.
    func enterVideo() {
        guard let c = current, c.isVideo, !streaming, !VideoMode.shared.active else { return }
        let t = time, playing = isPlaying
        stopNodes()
        engine.pause()
        if VideoMode.shared.start(for: c, at: t, playing: playing, rate: rate) {
            isPlaying = playing
        } else {
            loadError = "Couldn't open the video."
            startFrom(t, play: playing)
        }
        updateNowPlaying()
    }

    /// Back to "Audio only": the audio engine continues from where the video was.
    func exitVideo() {
        guard VideoMode.shared.active else { return }
        let r = VideoMode.shared.stop()
        if reader == nil { load(startAt: r.time, autoplay: r.playing); return }
        startFrom(r.time, play: r.playing)
    }

    /// Called by the video player's clock: A–B loop and resume position.
    func videoTick() {
        savePosition()
        if loopOn, let a = loopA, let b = loopB, b > a, time >= b { seek(a) }
    }

    func videoEnded() {
        if repeatOne { seek(0); VideoMode.shared.play(rate: rate); return }
        if let c = current { Library.shared.update(c.id) { $0.resumeAt = nil } }
        VideoMode.shared.stop()
        time = 0
        next()
    }

    // MARK: Streams (V)

    /// Plays a list of stream tracks (location = remote URL). Radio stations have duration 0 (live).
    func playStream(_ items: [Track], startAt i: Int) {
        guard items.indices.contains(i) else { return }
        if OfflineMode.isOn { loadError = "Offline mode is on. Turn it off to stream."; return }
        streamQueue = items
        startStream(at: i)
    }

    private func startStream(at i: Int) {
        guard streamQueue.indices.contains(i), let url = URL(string: streamQueue[i].location) else { return }
        if streaming { PodcastStore.shared.note(current, time: time, duration: duration, force: true) }   // where the last episode stopped
        if VideoMode.shared.active { VideoMode.shared.stop() }
        if current != nil && !streaming { savePosition(force: true) }
        // stop the engine path
        stopNodes()
        generation += 1
        engine.pause()
        reader = nil
        releaseAccess?(); releaseAccess = nil
        clearLoop()
        stopStream(keepQueue: true)
        streamIndex = i
        let t = streamQueue[i]
        streaming = true
        isLive = t.rootKey == "stream-live"
        current = t
        duration = max(t.duration, 0)
        time = 0
        loadError = nil
        loading = true
        streamArtwork = nil
        setFadeVolume(1)
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": SongInfoService.userAgent]]))
        item.audioTimePitchAlgorithm = .timeDomain
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        avp = p
        avpObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { tm in
            Task { @MainActor in
                let me = Player.shared
                guard me.streaming, let p = me.avp else { return }
                me.time = tm.seconds.isFinite ? tm.seconds : 0
                if Int(me.time * 2) % 10 == 0 {
                    AudiobookResume.note(me.current, time: me.time, index: me.streamIndex)   // resume per book
                    PodcastStore.shared.note(me.current, time: me.time, duration: me.duration)   // resume per episode
                }
                if let d = p.currentItem?.duration.seconds, d.isFinite, d > 0, abs(d - me.duration) > 0.5 {
                    me.duration = d; me.updateNowPlaying()
                }
                let wasLoading = me.loading
                me.loading = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if p.currentItem?.status == .failed { me.loading = false; me.loadError = "This stream isn't available right now."; me.isPlaying = false }
                if wasLoading != me.loading { me.updateNowPlaying() }
            }
        }
        avpEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            Task { @MainActor in
                let me = Player.shared
                if me.repeatOne { me.seek(0); me.avp?.play(); return }
                PodcastStore.shared.finished(me.current)
                if me.streamQueue.count > 1, me.streamIndex + 1 < me.streamQueue.count { me.startStream(at: me.streamIndex + 1) }
                else { me.isPlaying = false; me.updateNowPlaying() }
            }
        }
        if t.id.hasPrefix("stream-podcast-"), let r = PodcastStore.shared.resume(for: t) {   // continue listening
            p.seek(to: CMTime(seconds: r, preferredTimescale: 600)); time = r
        }
        p.playImmediately(atRate: isLive ? 1 : rate)
        isPlaying = true
        updateNowPlaying()
        if t.id.hasPrefix("stream-podcast-") { EpisodeLyrics.shared.attach(t) }
        // artwork for the lock screen
        Task {
            let img = await RemoteArt.shared.load(t.info?.artworkURL) ?? Player.initialsCover(t)
            if self.current?.id == t.id { self.streamArtwork = img; self.updateNowPlaying() }
        }
    }

    /// Lock Screen cover when a stream has no image: the same colored initials tile the gallery shows.
    static func initialsCover(_ t: Track) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let cols = melodiaTileColors(t.title).map { UIColor($0).cgColor }
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols as CFArray, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 600, y: 600), options: [])
            }
            let text = t.rootKey == "stream-live" ? melodiaInitials(t.title) : "♪"
            let attr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 200, weight: .bold), .foregroundColor: UIColor.white.withAlphaComponent(0.92)]
            let s = (text as NSString).size(withAttributes: attr)
            (text as NSString).draw(at: CGPoint(x: (600 - s.width) / 2, y: (600 - s.height) / 2), withAttributes: attr)
        }
    }

    func stopStream(keepQueue: Bool = false) {
        if let o = avpObserver { avp?.removeTimeObserver(o) }
        avpObserver = nil
        if let e = avpEndObserver { NotificationCenter.default.removeObserver(e) }
        avpEndObserver = nil
        avp?.pause(); avp = nil
        if streaming { streaming = false; isLive = false }
        if !keepQueue { streamQueue = [] }
    }

    /// A streamed episode's transcript arrived: redraw Now Playing / Lock Screen.
    func lyricsChanged() { objectWillChange.send(); updateNowPlaying() }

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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0
        ]
        if streaming { info[MPNowPlayingInfoPropertyIsLiveStream] = isLive; if isLive { info.removeValue(forKey: MPMediaItemPropertyPlaybackDuration) } }
        if let img = Artwork.shared.image(for: t) ?? (streaming ? streamArtwork : nil) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
    }

    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        // car stereos, CarPlay's Now Playing screen, headphones and the Lock Screen all use these
        for cmd in [c.playCommand, c.pauseCommand, c.togglePlayPauseCommand, c.nextTrackCommand, c.previousTrackCommand, c.changePlaybackPositionCommand] { cmd.isEnabled = true }
        c.skipForwardCommand.isEnabled = false; c.skipBackwardCommand.isEnabled = false   // so cars show next/previous, not ±15 s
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
