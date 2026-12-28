import Foundation
import Speech
import AVFoundation
import Network

/// Transcription v2.
/// - Audio is cut into 50-second chunks that are recognised several at a time, so a 4-minute song
///   is done in roughly the time of one chunk.
/// - Words appear live: every finished chunk is saved straight away with word-level timing.
/// - When a track is playing, the chunk under the playhead goes first, then the rest.
/// - Arabic: picked automatically (Arabic title/artist, or a quick test of the audio), and Apple's
///   online recognizer is used whenever the phone has internet, which is faster and handles Arabic
///   without downloading anything. With no internet it falls back to the on-device recognizer.
@MainActor
final class Transcriber: ObservableObject {
    static let shared = Transcriber()

    @Published var currentTrackID: String?
    @Published var progress: Double = 0
    @Published var lastError: String?
    @Published var authorized: Bool = SFSpeechRecognizer.authorizationStatus() == .authorized

    private var queue: [String] = []
    private var running = false
    private var cancelCurrent = false
    private let chunkSeconds: Double = 45
    private var retriedGaps = Set<String>()

    private let monitor = NWPathMonitor()
    private(set) var online = true

    init() {
        monitor.pathUpdateHandler = { path in
            Task { @MainActor in Transcriber.shared.online = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "net"))
    }

    /// "auto", or a locale id like "en-US" / "ar-EG".
    static var languageSetting: String {
        get { UserDefaults.standard.string(forKey: "transcriptionLanguage") ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: "transcriptionLanguage") }
    }
    static var arabicLocale: String {
        get { UserDefaults.standard.string(forKey: "arabicLocale") ?? "ar-SA" }
        set { UserDefaults.standard.set(newValue, forKey: "arabicLocale") }
    }
    static var englishLocale: String { "en-US" }
    /// true = use Apple's online recognizer when there is internet (fast, Arabic works); false = always on-device.
    static var useOnline: Bool {
        get { UserDefaults.standard.object(forKey: "useOnlineSpeech") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "useOnlineSpeech") }
    }
    static var autoTranscribe: Bool {
        get { UserDefaults.standard.object(forKey: "autoTranscribe") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoTranscribe") }
    }

    func requestAuthorization() async {
        let status = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        authorized = status == .authorized
    }

    private var lyricsSweepRunning = false
    /// Songs captioned by speech recognition get one more try at finding real lyrics with the improved matcher.
    func lyricsSweep() {
        guard !lyricsSweepRunning, !OfflineMode.isOn else { return }
        lyricsSweepRunning = true
        let ids = Library.shared.tracks.filter { $0.isSongLike && $0.captionSource != "lyrics" && $0.noLyrics != true && ($0.transcriptVersion ?? 0) < 6 }.map(\.id)
        Task {
            defer { lyricsSweepRunning = false }
            for id in ids {
                guard let t = Library.shared.track(id), currentTrackID != id else { continue }
                var found = await Lyrics.find(for: t)
                if found == nil { found = await Lyrics.findByHeardWords(t) }
                if let lyr = found {
                    Library.shared.update(id) {
                        $0.words = lyr.words; $0.transcript = lyr.lines; $0.translation = nil; $0.syncAnchors = nil; $0.lyricsOffset = nil
                        $0.transcriptLanguage = lyr.arabic ? Self.arabicLocale : ($0.transcriptLanguage ?? "en-US")
                        $0.captionSource = "lyrics"; $0.transcriptState = .done
                    }
                }
                Library.shared.update(id) { $0.transcriptVersion = 6 }
            }
        }
    }

    /// Auto-sync: listen to ~35 s around `audioTime`, match the words heard to the lyric words,
    /// and return the shift (seconds) that lines the lyrics up with the singing.
    func autoSyncOffset(_ id: String, at audioTime: Double) async -> Double? {
        guard let track = Library.shared.track(id), let words = track.words, !words.isEmpty else { return nil }
        let url: URL
        if let v = Separator.shared.stemURL(id, vocals: true) { url = v }
        else {
            guard let resolved = Library.shared.resolveURL(for: track) else { return nil }
            defer { resolved.1() }
            guard let u = try? await Player.cachedReadable(resolved.0, id: id) else { return nil }
            url = u
        }
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let lang = track.isRTL ? Self.arabicLocale : (track.transcriptLanguage ?? Self.englishLocale)
        guard let rec = recognizer(lang) else { return nil }
        let sr = file.processingFormat.sampleRate
        let start = max(0, audioTime - 8)
        let startFrame = AVAudioFramePosition(start * sr)
        let frames = min(AVAudioFramePosition(40 * sr), file.length - startFrame)
        guard frames > 0, let heard = try? await recognizeChunk(file: file, start: startFrame, frames: frames,
                                                                  recognizer: rec.0, onDevice: rec.1, offset: start),
              !heard.isEmpty else { return nil }
        let sync = track.sync
        func norm(_ s: String) -> String {
            s.lowercased().folding(options: [.diacriticInsensitive], locale: nil)
                .unicodeScalars.filter { CharacterSet.letters.contains($0) }.map(String.init).joined()
                .replacingOccurrences(of: "أ", with: "ا").replacingOccurrences(of: "إ", with: "ا").replacingOccurrences(of: "ة", with: "ه")
        }
        // lyric words near this part of the song, at their current on-screen time
        let near = words.compactMap { w -> (String, Double)? in
            let at = sync.toAudio(w.start)
            guard abs(at - audioTime) < 60 else { return nil }
            let n = norm(w.text); return n.count >= 3 ? (n, at) : nil
        }
        var deltas: [Double] = []
        for h in heard {
            let n = norm(h.text)
            guard n.count >= 3 else { continue }
            let cands = near.filter { $0.0 == n }.map { h.start - $0.1 }.filter { abs($0) < 25 }
            if let best = cands.min(by: { abs($0) < abs($1) }) { deltas.append(best) }
        }
        guard deltas.count >= 3 else { return nil }
        // most common shift (0.4 s bins), then the median inside that bin
        var bins: [Int: [Double]] = [:]
        for d in deltas { bins[Int((d / 0.4).rounded()), default: []].append(d) }
        guard let top = bins.values.max(by: { $0.count < $1.count }), top.count >= 3 else { return nil }
        let sorted = top.sorted()
        return (track.lyricsOffset ?? 0) + sorted[sorted.count / 2]
    }

    func enqueueAll() {
        lyricsSweep()
        guard Self.autoTranscribe else { return }
        // Transcripts made by older versions had gaps: redo them once with the improved engine.
        for t in Library.shared.tracks where t.transcriptState == .done {
            let v = t.transcriptVersion ?? 0
            if v < 3 || (v < 3 && t.isSongLike && t.captionSource != "lyrics" && t.noLyrics != true) {
                Library.shared.update(t.id) { $0.transcriptState = .none; $0.doneChunks = []; $0.transcriptVersion = 6 }
            }
        }
        for t in Library.shared.tracks where t.transcriptState == .none || t.transcriptState == .queued || t.transcriptState == .running {
            enqueue(t.id)
        }
    }

    /// Start over in a given language (menu: "Transcribe in Arabic/English").
    func retranscribe(_ id: String, language: String?, useLyrics: Bool = false) {
        if currentTrackID == id { cancelCurrent = true }
        queue.removeAll { $0 == id }
        Library.shared.update(id) {
            $0.noLyrics = !useLyrics
            $0.words = []; $0.transcript = []; $0.doneChunks = []; $0.translation = nil; $0.syncAnchors = nil; $0.lyricsOffset = nil
            $0.transcriptLanguage = language
            $0.transcriptState = .none
        }
        enqueue(id, front: true)
    }

    func enqueue(_ id: String, front: Bool = false) {
        if currentTrackID == id { return }
        if queue.contains(id) { if front { queue.removeAll { $0 == id }; queue.insert(id, at: 0) }; return }
        Library.shared.update(id) { if $0.transcriptState != .done { $0.transcriptState = .queued } }
        if front { queue.insert(id, at: 0) } else { queue.append(id) }
        Task { await runQueue() }
    }

    /// A downloaded podcast episode with a published, timed transcript: use it as the lyrics and skip speech transcription.
    func adoptPublished(_ id: String, lines: [TranscriptSegment], arabic: Bool) {
        guard !lines.isEmpty else { return }
        queue.removeAll { $0 == id }
        if currentTrackID == id { cancelCurrent = true }
        Library.shared.update(id) {
            $0.words = nil; $0.transcript = lines; $0.translation = nil; $0.translationEN = nil; $0.syncAnchors = nil; $0.lyricsOffset = nil
            $0.transcriptLanguage = arabic ? Self.arabicLocale : "en-US"
            $0.captionSource = "published"; $0.transcriptState = .done; $0.transcriptVersion = 6; $0.doneChunks = nil
        }
    }

    /// Called when the user starts playing a track: it jumps the line.
    func prioritize(_ id: String) {
        guard let t = Library.shared.track(id), t.transcriptState != .done else { return }
        if currentTrackID != nil && currentTrackID != id { cancelCurrent = true; if let c = currentTrackID { queue.insert(c, at: 0) } }
        enqueue(id, front: true)
    }

    private func runQueue() async {
        guard !running else { return }
        running = true
        defer { running = false; currentTrackID = nil }
        if !authorized { await requestAuthorization() }
        guard authorized else { lastError = "Speech recognition permission is off. Turn it on in Settings › Melodia."; return }

        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard let track = Library.shared.track(id), track.transcriptState != .done else { continue }
            currentTrackID = id
            cancelCurrent = false
            progress = 0
            lastError = nil
            Library.shared.update(id) { $0.transcriptState = .running }
            // Songs: real synced lyrics first (speech recognition misses sung words over music).
            if track.isSongLike && track.noLyrics != true && !OfflineMode.isOn, let lyr = await Lyrics.find(for: track) {
                Library.shared.update(id) {
                    $0.words = lyr.words
                    $0.transcript = lyr.lines; $0.translation = nil; $0.syncAnchors = nil; $0.lyricsOffset = nil
                    $0.transcriptLanguage = lyr.arabic ? Self.arabicLocale : "en-US"
                    $0.captionSource = "lyrics"
                    $0.transcriptState = .done
                    $0.transcriptVersion = 6
                    $0.keywords = ThemeClassifier.keywords(from: $0.fullTranscript)
                    $0.theme = ThemeClassifier.classify(track: $0)
                }
                Artwork.shared.refreshIfGeneric(id)
                continue
            }
            do {
                let finished = try await transcribe(id)
                if !finished { // interrupted by a higher-priority track; keep partial words
                    Library.shared.update(id) { if $0.captionSource != "published" { $0.transcriptState = .queued } }
                    continue
                }
                // Songs with no lyrics found by name: look up the lines we heard, then use real lyrics if found.
                if let tr = Library.shared.track(id), tr.isSongLike, tr.noLyrics != true, !OfflineMode.isOn {
                    Task {
                        if let lyr = await Lyrics.findByHeardWords(tr) {
                            Library.shared.update(id) {
                                $0.words = lyr.words; $0.transcript = lyr.lines; $0.translation = nil; $0.syncAnchors = nil; $0.lyricsOffset = nil
                                $0.captionSource = "lyrics"
                            }
                        }
                    }
                }
                if Library.shared.track(id)?.captionSource == "published" { continue }
                Library.shared.update(id) {
                    $0.transcriptState = .done
                    $0.captionSource = "speech"
                    $0.transcriptVersion = 6
                    $0.keywords = ThemeClassifier.keywords(from: $0.fullTranscript)
                    $0.theme = ThemeClassifier.classify(track: $0)
                }
                Artwork.shared.refreshIfGeneric(id)
            } catch {
                lastError = error.localizedDescription
                Library.shared.update(id) { $0.transcriptState = .failed }
            }
        }
    }

    enum TranscribeError: LocalizedError {
        case noRecognizer(String), notOffline(String), unreadable
        var errorDescription: String? {
            switch self {
            case .noRecognizer(let l): return "Speech recognition isn't available for \(l) right now."
            case .notOffline(let l): return "No internet, and offline speech for \(l) isn't on this iPhone. Connect to Wi-Fi, or add the language in iOS Settings › General › Keyboard › Dictation Languages."
            case .unreadable: return "This audio file couldn't be read."
            }
        }
    }

    // MARK: Language

    nonisolated static func looksArabic(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }
    }

    private func chooseLanguage(_ track: Track, file: AVAudioFile) async -> String {
        if let l = track.transcriptLanguage, !l.isEmpty { return l }
        let setting = Self.languageSetting
        if setting != "auto" { return setting }
        if Self.looksArabic(track.title + track.artist + track.album) { return Self.arabicLocale }
        // Quick test: two 15-second samples (a third and two thirds in) in each candidate language;
        // keep the language the recognizer understood best. Candidates: English, Arabic, and the phone's own language.
        let sr = file.processingFormat.sampleRate
        let len = min(AVAudioFramePosition(15 * sr), file.length)
        let spots = [file.length / 3, file.length * 2 / 3].map { max(0, min($0, file.length - len)) }
        var candidates = [Self.englishLocale, Self.arabicLocale, "es-US", "de-DE"]
        let phone = Locale.current.identifier.replacingOccurrences(of: "_", with: "-")
        if !["en", "ar", "es", "de"].contains(where: { phone.hasPrefix($0) }), SFSpeechRecognizer(locale: Locale(identifier: phone)) != nil { candidates.append(phone) }
        var best = (Self.englishLocale, -1.0)
        for loc in candidates {
            var score = 0.0
            for sp in spots { score += await sampleScore(file.url, locale: loc, start: sp, frames: len) }
            if loc.hasPrefix("ar") { score *= 1.1 }      // Arabic recognizer tends to score a little lower
            if score > best.1 { best = (loc, score) }
        }
        return best.0
    }

    private func sampleScore(_ url: URL, locale: String, start: AVAudioFramePosition, frames: AVAudioFramePosition) async -> Double {
        guard let file = try? AVAudioFile(forReading: url),
              let rec = recognizer(locale) else { return 0 }
        guard let segs = try? await recognizeChunk(file: file, start: start, frames: frames, recognizer: rec.0, onDevice: rec.1, offset: 0) else { return 0 }
        // confidence-weighted word count
        return segs.reduce(0) { $0 + max(Double($1.confidence), 0.3) }
    }

    /// Returns a recognizer and whether it must run on-device.
    func recognizer(_ locale: String) -> (SFSpeechRecognizer, Bool)? {
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: locale)) else { return nil }
        let net = online && !OfflineMode.isOn
        if Self.useOnline && net && r.isAvailable { return (r, false) }
        if r.supportsOnDeviceRecognition { return (r, true) }
        if net && r.isAvailable { return (r, false) }
        return nil
    }

    // MARK: Transcription

    /// Returns false when interrupted for a higher-priority track.
    private func transcribe(_ id: String) async throws -> Bool {
        guard let track = Library.shared.track(id) else { return true }
        guard let resolved = Library.shared.resolveURL(for: track) else { throw TranscribeError.unreadable }
        let url = resolved.0
        defer { resolved.1() }

        // Transcribe from the AI vocals track when it exists: no music underneath means far fewer missed lines.
        let readableURL: URL
        if let v = Separator.shared.stemURL(id, vocals: true) { readableURL = v }
        else { readableURL = try await Player.cachedReadable(url, id: id) }
        let file = try AVAudioFile(forReading: readableURL)
        let sr = file.processingFormat.sampleRate
        let total = file.length
        let totalSeconds = Double(total) / sr

        let language = await chooseLanguage(track, file: file)
        Library.shared.update(id) { $0.transcriptLanguage = language }
        guard let rec = recognizer(language) else {
            if SFSpeechRecognizer(locale: Locale(identifier: language)) == nil { throw TranscribeError.noRecognizer(language) }
            throw TranscribeError.notOffline(language)
        }

        // Chunk plan, starting at the playhead if this track is playing.
        var starts: [Double] = stride(from: 0.0, to: totalSeconds, by: chunkSeconds).map { $0 }
        let done = Set(Library.shared.track(id)?.doneChunks ?? [])
        starts.removeAll { done.contains($0) }
        if Player.shared.current?.id == id {
            let t = Player.shared.time
            starts.sort { a, b in
                let da = a + chunkSeconds <= t ? 1e9 + a : abs(a - t)
                let db = b + chunkSeconds <= t ? 1e9 + b : abs(b - t)
                return da < db
            }
        }
        let parallel = 2
        var completed = done.count
        let totalChunks = max(Int(ceil(totalSeconds / chunkSeconds)), 1)
        progress = Double(completed) / Double(totalChunks)

        let cs = chunkSeconds
        var idx = 0
        var failedPieces = 0
        while idx < starts.count {
            if cancelCurrent { return false }
            let batch = Array(starts[idx..<min(idx + parallel, starts.count)])
            idx += batch.count
            let pad: Double = 2.5      // pieces overlap so no word is cut in half at a boundary
            let fallback: SFSpeechRecognizer? = rec.1 ? nil : (rec.0.supportsOnDeviceRecognition ? rec.0 : nil)
            await withTaskGroup(of: (Double, [Word]?).self) { group in
                for s in batch {
                    group.addTask {
                        let from = max(0, s - pad)
                        let startFrame = AVAudioFramePosition(from * sr)
                        let frames = min(AVAudioFramePosition((s + cs + pad - from) * sr), total - startFrame)
                        // up to 3 tries online, then one on-device try
                        for attempt in 0..<4 {
                            let onDevice = attempt == 3 ? true : rec.1
                            if attempt == 3 && fallback == nil { break }
                            do {
                                let f = try AVAudioFile(forReading: readableURL)
                                let words = try await self.recognizeChunk(file: f, start: startFrame, frames: frames,
                                                                          recognizer: rec.0, onDevice: onDevice, offset: from)
                                // keep only words that begin inside this piece's own window
                                return (s, words.filter { $0.start >= s - 0.05 && $0.start < s + cs - 0.05 })
                            } catch {
                                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
                            }
                        }
                        return (s, nil)
                    }
                }
                for await (s, words) in group {
                    guard let words else { failedPieces += 1; continue }   // stays not-done; retried below / next launch
                    completed += 1
                    progress = Double(completed) / Double(totalChunks)
                    Library.shared.update(id) { t in
                        guard t.captionSource != "published" else { return }
                        var all = (t.words ?? []).filter { $0.start < s - 0.05 || $0.start >= s + cs - 0.05 }
                        all += words.map { TranscriptSegment(start: $0.start, duration: $0.duration, text: $0.text) }
                        all.sort { $0.start < $1.start }
                        t.words = all
                        t.transcript = Self.mergeIntoLines(all); t.translation = nil; t.syncAnchors = nil; t.lyricsOffset = nil
                        t.doneChunks = (t.doneChunks ?? []) + [s]
                    }
                }
            }
        }
        if failedPieces > 0 {
            // Some pieces failed (usually network); try them once more before giving up.
            if !retriedGaps.contains(id) { retriedGaps.insert(id); try? await Task.sleep(nanoseconds: 3_000_000_000); return try await transcribe(id) }
            lastError = "\(failedPieces) part(s) couldn't be transcribed. Use Transcribe Now to fill them in."
        }
        retriedGaps.remove(id)
        return true
    }

    struct Word: Sendable { let start: Double; let duration: Double; let text: String; let confidence: Float }

    nonisolated func recognizeChunk(file: AVAudioFile, start: AVAudioFramePosition, frames: AVAudioFramePosition,
                                            recognizer: SFSpeechRecognizer, onDevice: Bool, offset: Double) async throws -> [Word] {
        guard frames > 0 else { return [] }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = onDevice
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        let format = file.processingFormat
        file.framePosition = start
        let end = start + frames
        while file.framePosition < end {
            let count = AVAudioFrameCount(min(AVAudioFramePosition(32768), end - file.framePosition))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else { break }
            try file.read(into: buffer, frameCount: count)
            if buffer.frameLength == 0 { break }
            request.append(buffer)
        }
        request.endAudio()

        return try await withCheckedThrowingContinuation { cont in
            let lock = NSLock()
            var finished = false
            func finish(_ r: Result<[Word], Error>) {
                lock.lock(); defer { lock.unlock() }
                if finished { return }
                finished = true
                cont.resume(with: r)
            }
            recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    finish(.success(result.bestTranscription.segments.map {
                        Word(start: offset + $0.timestamp, duration: max($0.duration, 0.15), text: $0.substring, confidence: $0.confidence)
                    }))
                } else if let error {
                    let ns = error as NSError
                    // "No speech detected" / music only / rate limited chunk: keep going.
                    if ns.code == 1110 { finish(.success([])) }   // genuinely no speech in this piece
                    else { finish(.failure(error)) }
                }
            }
        }
    }

    /// Groups words into lyric-like lines (a sentence, a pause, or ~7 words).
    nonisolated static func mergeIntoLines(_ words: [TranscriptSegment]) -> [TranscriptSegment] {
        var lines: [TranscriptSegment] = []
        var current: [TranscriptSegment] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            lines.append(TranscriptSegment(start: first.start, duration: last.start + last.duration - first.start,
                                           text: current.map(\.text).joined(separator: " ")))
            current = []
        }
        for w in words {
            if let last = current.last, w.start - (last.start + last.duration) > 1.2 { flush() }
            if current.count >= 8 { flush() }
            current.append(w)
            if let c = w.text.last, ".?!؟،,".contains(c), current.count >= 3 { flush() }
        }
        flush()
        return lines
    }

    /// Music library items (ipod-library://) and some formats can't be opened by AVAudioFile directly;
    /// export them to a temporary .m4a first.
    static func makeReadable(_ url: URL) async throws -> URL {
        if url.isFileURL, (try? AVAudioFile(forReading: url)) != nil { return url }
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw TranscribeError.unreadable
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        export.outputURL = out
        export.outputFileType = .m4a
        await export.export()
        guard export.status == .completed else { throw TranscribeError.unreadable }
        return out
    }
}
