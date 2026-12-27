import SwiftUI
import AVFoundation
import Speech

/// J. Sing Along: records the microphone while the song plays (music-only stem when AI karaoke exists),
/// recognises the singer's words with Apple speech recognition (on-device when the language supports it)
/// and compares them with the lyric words and their timing → a 0–100 score with stars.
@MainActor
final class SingAlong: ObservableObject {
    static let shared = SingAlong()
    @Published private(set) var active = false
    @Published private(set) var heard: [Transcriber.Word] = []
    @Published private(set) var liveText = ""
    @Published var result: Result?
    @Published var error: String?

    struct Result { let score: Int; let matched: Int; let total: Int; let timing: Double; var stars: Int { max(1, min(5, Int((Double(score) / 20).rounded(.up)))) } }

    private let mic = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var segmentStartSong: Double = 0
    private var segmentTimer: Timer?
    private var startSong: Double = 0
    private var trackID: String?
    private var previousMode: VoiceMode = .original

    func start() async {
        guard !active, let t = Player.shared.current.flatMap({ Library.shared.track($0.id) }) else { return }
        guard !t.transcript.isEmpty else { error = "This song needs lyrics or a transcript first."; return }
        error = nil; result = nil; heard = []; liveText = ""
        // permissions
        let micOK: Bool = await withCheckedContinuation { c in AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) } }
        guard micOK else { error = "Allow the microphone for Melodia in iPhone Settings to sing along."; return }
        if SFSpeechRecognizer.authorizationStatus() != .authorized { await Transcriber.shared.requestAuthorization() }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { error = "Allow speech recognition for Melodia in iPhone Settings."; return }
        let locale = t.isRTL ? Transcriber.arabicLocale : (t.transcriptLanguage ?? "en-US")
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)), rec.isAvailable else { error = "Speech recognition isn't available for this language right now."; return }
        recognizer = rec
        trackID = t.id
        previousMode = Player.shared.voiceMode
        if Separator.shared.isReady(t.id) { Player.shared.setVoiceMode(.karaoke) }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try s.setActive(true)
        } catch { self.error = "Couldn't start the microphone."; return }
        let input = mic.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { buf, _ in
            Task { @MainActor in SingAlong.shared.request?.append(buf) }
        }
        do { mic.prepare(); try mic.start() } catch { self.error = "Couldn't start the microphone."; restoreSession(); return }
        active = true
        startSong = Player.shared.time
        if !Player.shared.isPlaying { Player.shared.resume() }
        newSegment()
        // speech requests are limited to about a minute: start a fresh one every 45 s
        segmentTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { _ in Task { @MainActor in SingAlong.shared.newSegment() } }
    }

    private func newSegment() {
        request?.endAudio()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer?.supportsOnDeviceRecognition == true { req.requiresOnDeviceRecognition = true }
        request = req
        let offset = Player.shared.time
        segmentStartSong = offset
        var lastFinal: [Transcriber.Word] = []
        task = recognizer?.recognitionTask(with: req) { result, _ in
            guard let result else { return }
            let words = result.bestTranscription.segments.map {
                Transcriber.Word(start: offset + $0.timestamp, duration: max($0.duration, 0.15), text: $0.substring, confidence: $0.confidence)
            }
            let text = result.bestTranscription.formattedString
            Task { @MainActor in
                let me = SingAlong.shared
                me.liveText = String(text.suffix(80))
                // replace this segment's words with the latest hypothesis
                me.heard.removeAll { w in lastFinal.contains { $0.start == w.start && $0.text == w.text } }
                me.heard.append(contentsOf: words)
                lastFinal = words
            }
        }
    }

    func stop() {
        guard active else { return }
        segmentTimer?.invalidate(); segmentTimer = nil
        request?.endAudio()
        let endSong = Player.shared.time
        mic.inputNode.removeTap(onBus: 0)
        mic.stop()
        active = false
        // give the recogniser a moment to deliver the last words
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let me = SingAlong.shared
            me.task?.cancel(); me.task = nil; me.request = nil
            me.restoreSession()
            if let id = me.trackID, let t = Library.shared.track(id) {
                let r = Self.score(track: t, heard: me.heard, from: me.startSong, to: endSong)
                me.result = r
                if r.score > (t.karaokeBest ?? -1) { Library.shared.update(id) { $0.karaokeBest = r.score } }
            }
        }
    }

    private func restoreSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        if Player.shared.voiceMode != previousMode { Player.shared.setVoiceMode(previousMode) }
    }

    nonisolated static func norm(_ s: String) -> String {
        let folded = s.lowercased().folding(options: [.diacriticInsensitive], locale: nil)
        let arabicFix = folded.replacingOccurrences(of: "[أإآ]", with: "ا", options: .regularExpression)
            .replacingOccurrences(of: "ة", with: "ه").replacingOccurrences(of: "ى", with: "ي")
        return arabicFix.components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    /// Word hit rate (70%) + timing closeness of the hits (30%), over the lyric words sung in [from, to].
    nonisolated static func score(track t: Track, heard: [Transcriber.Word], from: Double, to: Double) -> Result {
        let sync = t.sync
        var lyric: [(String, Double)] = []
        if let ws = t.words, !ws.isEmpty {
            lyric = ws.map { (norm($0.text), sync.toAudio($0.start)) }
        } else {
            for l in t.transcript {
                let parts = l.text.split(separator: " ")
                let step = l.duration / Double(max(parts.count, 1))
                for (j, p) in parts.enumerated() { lyric.append((norm(String(p)), sync.toAudio(l.start + Double(j) * step))) }
            }
        }
        lyric = lyric.filter { !$0.0.isEmpty && $0.1 >= from && $0.1 <= to }
        guard !lyric.isEmpty else { return Result(score: 0, matched: 0, total: 0, timing: 0) }
        var used = Set<Int>()
        let h = heard.map { (norm($0.text), $0.start) }
        var matched = 0
        var timing = 0.0
        for (w, time) in lyric {
            var best: (Int, Double)? = nil
            for (k, x) in h.enumerated() where !used.contains(k) && abs(x.1 - time) <= 3 {
                let same = x.0 == w || (w.count > 3 && Lyrics.levenshteinRatio(x.0, w) >= 0.75)
                if same, best == nil || abs(x.1 - time) < best!.1 { best = (k, abs(x.1 - time)) }
            }
            if let b = best { used.insert(b.0); matched += 1; timing += max(0, 1 - b.1 / 3) }
        }
        let hit = Double(matched) / Double(lyric.count)
        let tim = matched > 0 ? timing / Double(matched) : 0
        let wordPart: Double = min(1.0, hit * 1.15) * 70.0
        let timePart: Double = tim * 30.0 * min(1.0, hit * 2.0)
        let score = Int((wordPart + timePart).rounded())
        return Result(score: min(100, score), matched: matched, total: lyric.count, timing: tim)
    }
}

struct SingAlongSheet: View {
    @ObservedObject private var sing = SingAlong.shared
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                if let t = player.current.flatMap({ library.track($0.id) }) {
                    Text(t.title).font(.title3.bold()).lineLimit(1)
                    if let line = currentLine(t, time: player.time) {
                        Text(line).font(.system(size: 26, weight: .heavy)).multilineTextAlignment(.center).frame(minHeight: 90)
                    } else { Spacer().frame(height: 90) }
                    if let r = sing.result {
                        VStack(spacing: 8) {
                            Text("\(r.score)").font(.system(size: 72, weight: .black, design: .rounded))
                            HStack { ForEach(0..<5) { i in Image(systemName: i < r.stars ? "star.fill" : "star").font(.title2) } }
                            Text("\(r.matched) of \(r.total) words · timing \(Int(r.timing * 100))%").foregroundStyle(.secondary)
                            if let b = t.karaokeBest { Text("Best: \(b)").font(.footnote).foregroundStyle(.secondary) }
                        }
                    } else if sing.active {
                        VStack(spacing: 8) {
                            Image(systemName: "mic.fill").font(.system(size: 44)).symbolRenderingMode(.hierarchical)
                            Text(sing.liveText.isEmpty ? "Listening…" : sing.liveText).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.center)
                        }
                    }
                    Button {
                        if sing.active { sing.stop() } else { Task { await sing.start() } }
                    } label: {
                        Label(sing.active ? "Stop & Score" : (sing.result == nil ? "Start Singing" : "Sing Again"), systemImage: sing.active ? "stop.fill" : "mic.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).controlSize(.large)
                    if let e = sing.error { Text(e).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    Text(Separator.shared.isReady(t.id)
                         ? "The singer's voice is turned off while you sing (AI karaoke)."
                         : "Tip: make AI Karaoke first (••• menu) so only the music plays. Use headphones so the mic hears you, not the speaker.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Text("Scoring compares the words speech recognition heard with the lyrics and when they were sung. It doesn't judge pitch.")
                        .font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center)
                } else {
                    Text("Play a song first.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(24)
            .navigationTitle("Sing Along")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { if sing.active { sing.stop() }; dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}
