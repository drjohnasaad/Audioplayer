import SwiftUI
import Speech
import AVFoundation

// MARK: - "Ask this episode": chat sheet, voice input, read-aloud, and hands-free Talk mode.

// MARK: Listening (speech to text, on-device when the iPhone supports it for that language)

@MainActor
final class AskListener: ObservableObject {
    @Published var partial = ""
    @Published var level: Float = 0
    @Published private(set) var onDevice = true
    private let engine = AVAudioEngine()
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var finish: ((String?) -> Void)?

    static func authorize() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        let mic: Bool = await withCheckedContinuation { c in AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) } }
        return speech && mic
    }

    static func useVoiceSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth, .allowBluetoothA2DP])
        try? s.setActive(true)
    }
    static func restorePlaybackSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    /// Listens until the speaker pauses (`endSilence`) or nobody speaks for `noSpeech` seconds (then nil).
    func listen(locale: String, noSpeech: Double, endSilence: Double = 1.4) async -> String? {
        stop()
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: locale)) else { return nil }
        if OfflineMode.isOn && !rec.supportsOnDeviceRecognition { return nil }   // offline: on-device speech only
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        onDevice = rec.supportsOnDeviceRecognition
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.addsPunctuation = true
        request = req
        partial = ""
        Self.useVoiceSession()
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0 else { return nil }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            req.append(buf)
            if let ch = buf.floatChannelData?[0] {
                var peak: Float = 0
                for i in stride(from: 0, to: Int(buf.frameLength), by: 8) { peak = max(peak, abs(ch[i])) }
                Task { @MainActor in self?.level = peak }
            }
        }
        engine.prepare()
        do { try engine.start() } catch { stop(); return nil }

        let started = Date()
        var lastChange = Date()
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            var done = false
            finish = { [weak self] text in
                guard !done else { return }
                done = true
                self?.stop()
                c.resume(returning: text)
            }
            task = rec.recognitionTask(with: req) { [weak self] result, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let r = result {
                        let t = r.bestTranscription.formattedString
                        if t != self.partial { self.partial = t; lastChange = Date() }
                        if r.isFinal { self.finish?(t.isEmpty ? nil : t) }
                    } else if error != nil {
                        self.finish?(self.partial.isEmpty ? nil : self.partial)
                    }
                }
            }
            // silence watchdog
            Task { @MainActor [weak self] in
                while let self, !done {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    let p = self.partial.trimmingCharacters(in: .whitespaces)
                    if p.isEmpty, Date().timeIntervalSince(started) > noSpeech { self.finish?(nil) }
                    else if !p.isEmpty, Date().timeIntervalSince(lastChange) > endSilence { self.finish?(p) }
                }
            }
        }
    }

    func stop() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        task = nil; request = nil
        let f = finish; finish = nil
        f?(nil)
        level = 0
    }
}

// MARK: Speaking (system voices, sentence by sentence while the answer is still being written)

@MainActor
final class AskSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var speaking = false
    private let synth = AVSpeechSynthesizer()
    private var pending = 0
    private var spokenUpTo = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    override init() { super.init(); synth.delegate = self }

    static func voice(_ lang: String) -> AVSpeechSynthesisVoice? {
        if lang == "ar" {
            let pref = Transcriber.arabicLocale
            let ar = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("ar") }
                .sorted { a, b in (PdfAudio.quality(a), a.language == pref ? 1 : 0) > (PdfAudio.quality(b), b.language == pref ? 1 : 0) }
            return ar.first ?? AVSpeechSynthesisVoice(language: "ar-SA")
        }
        return Narrator.voice
    }

    func reset() { spokenUpTo = 0 }

    /// Call with the whole answer so far; speaks each sentence once it is complete. `final` speaks the rest.
    func feed(_ full: String, final: Bool) {
        guard spokenUpTo <= full.count else { spokenUpTo = 0; return }   // answer was replaced (e.g. translated): start over
        let rest = String(full.dropFirst(spokenUpTo))
        var cut = 0
        if final { cut = rest.count }
        else if let r = rest.lastIndex(where: { ".!?؟\n".contains($0) }) { cut = rest.distance(from: rest.startIndex, to: r) + 1 }
        guard cut > 0 else { return }
        let piece = String(rest.prefix(cut))
        spokenUpTo += cut
        speak(piece)
    }

    func speak(_ text: String) {
        let clean = AskText.stripStamps(text).replacingOccurrences(of: "•", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let lang = AskText.isArabic(clean) ? "ar" : "en"
        let v = Self.voice(lang)
        for s in PdfAudio.sentences(clean) {
            let u = AVSpeechUtterance(string: s)
            u.voice = v
            u.rate = lang == "ar" ? AVSpeechUtteranceDefaultSpeechRate : Narrator.rate
            u.postUtteranceDelay = 0.08
            pending += 1
            speaking = true
            synth.speak(u)
        }
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        pending = 0; speaking = false; spokenUpTo = 0
        let w = waiters; waiters = []; w.forEach { $0.resume() }
    }

    func waitUntilDone() async {
        if pending == 0 { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in self.utteranceEnded() } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { Task { @MainActor in self.utteranceEnded() } }
    private func utteranceEnded() {
        pending = max(0, pending - 1)
        if pending == 0 { speaking = false; let w = waiters; waiters = []; w.forEach { $0.resume() } }
    }
}

// MARK: Model

@MainActor
final class AskModel: ObservableObject {
    enum TranscriptStatus: Equatable { case loading, transcribing(Double), ready, missing(String) }
    enum TalkPhase { case off, listening, thinking, speaking }

    let target: AskTarget
    @Published var turns: [AskTurn] = []
    @Published var status: String?
    @Published var transcriptStatus: TranscriptStatus = .loading
    @Published var transcript: AskTranscript?
    @Published var busy = false
    @Published var talk: TalkPhase = .off
    @Published var readAloud = UserDefaults.standard.bool(forKey: "askReadAloud") { didSet { UserDefaults.standard.set(readAloud, forKey: "askReadAloud") } }
    /// Speech language for the mic and Talk: "en" or "ar".
    @Published var voiceLang: String = UserDefaults.standard.string(forKey: "askVoiceLang") ?? (Locale.preferredLanguages.first?.hasPrefix("ar") == true ? "ar" : "en") {
        didSet { UserDefaults.standard.set(voiceLang, forKey: "askVoiceLang") }
    }
    let llm = AskLLM.status
    let listener = AskListener()
    let speaker = AskSpeaker()
    private var brain: AskBrain?
    private var watch: Task<Void, Never>?
    private var talkTask: Task<Void, Never>?
    private var resumeAfterTalk = false

    init(target: AskTarget) { self.target = target }

    var locale: String { voiceLang == "ar" ? Transcriber.arabicLocale : Transcriber.englishLocale }
    var track: Track? { target.trackID.flatMap { Library.shared.track($0) } }

    /// Seconds into the episode when it's the one playing (answers use what was heard up to here).
    var position: Double? {
        let p = Player.shared
        guard let c = p.current else { return nil }
        if c.id == target.trackID || c.id == streamID { return p.time }
        return nil
    }
    private var streamID: String { "stream-podcast-" + target.id }

    // Transcript: cached > published (RSS) > Melodia's own transcript (transcribing if needed) > show notes
    func load() async {
        if transcript != nil { return }
        if let c = AskTranscripts.cached(target.id), c.source != .notes { use(c); return }
        if let u = target.transcriptURL {
            status = "Getting the episode's transcript…"
            if let t = await AskTranscripts.fetchPublished(u, type: target.transcriptType) {
                AskTranscripts.store(t, key: target.id); status = nil; use(t); return
            }
            status = nil
        }
        if let t = track {
            if t.transcriptState == .done, let tr = AskTranscripts.fromTrack(t) {
                AskTranscripts.store(tr, key: target.id); use(tr); return
            }
            await startTranscribing(t.id)
            return
        }
        if let n = AskTranscripts.fromNotes(target.notes) {
            use(n)
            transcriptStatus = .missing("No transcript published for this episode. Answers use the show notes. Download it to transcribe the audio on your iPhone.")
            return
        }
        transcriptStatus = .missing("No transcript or show notes. Download the episode to transcribe it on your iPhone.")
    }

    private func use(_ t: AskTranscript) {
        transcript = t
        brain = AskBrain(transcript: t, title: target.title)
        if t.source != .notes { transcriptStatus = .ready }
    }

    private func startTranscribing(_ id: String) async {
        if !Transcriber.shared.authorized { await Transcriber.shared.requestAuthorization() }
        guard Transcriber.shared.authorized else {
            transcriptStatus = .missing("Allow Speech Recognition in Settings so Melodia can transcribe this episode.")
            return
        }
        transcriptStatus = .transcribing(0)
        Transcriber.shared.prioritize(id)
        Transcriber.shared.enqueue(id, front: true)
        watch?.cancel()
        watch = Task { [weak self] in
            var lastCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, let t = Library.shared.track(id) else { return }
                let dur = max(t.duration, 1)
                let covered = Double(t.doneChunks?.count ?? 0) * 45 / dur
                let live = Transcriber.shared.currentTrackID == id ? Transcriber.shared.progress : covered
                // Ask can already use what's transcribed so far.
                let n = t.words?.count ?? t.transcript.count
                if n != lastCount, n > 20, let tr = AskTranscripts.fromTrack(t) {
                    lastCount = n; self.transcript = tr; self.brain = AskBrain(transcript: tr, title: self.target.title)
                }
                if t.transcriptState == .done, let tr = AskTranscripts.fromTrack(t) {
                    AskTranscripts.store(tr, key: self.target.id); self.use(tr); return
                }
                if t.transcriptState == .failed {
                    self.transcriptStatus = .missing(Transcriber.shared.lastError ?? "Transcription failed. Try Transcribe Now from the ••• menu.")
                    return
                }
                self.transcriptStatus = .transcribing(min(max(live, covered), 0.99))
            }
        }
    }

    // MARK: Asking

    func send(_ raw: String, speak: Bool? = nil) {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        Task { await ask(q, speak: speak ?? readAloud) }
    }

    func ask(_ q: String, speak: Bool) async {
        guard let brain else {
            turns.append(AskTurn(question: q, answer: AskText.isArabic(q) ? "النص لسه بيتجهز…" : "The transcript isn't ready yet.", done: true))
            return
        }
        busy = true
        speaker.reset()
        let history = turns.filter(\.done)
        turns.append(AskTurn(question: q, answer: ""))
        let i = turns.count - 1
        let setStatus: @MainActor (String?) -> Void = { [weak self] s in self?.status = s }
        let onText: @MainActor (String) -> Void = { [weak self] text in self?.partialAnswer(i, text, speak: speak) }
        let final = await brain.answer(q, history: history, position: position, status: setStatus, onText: onText)
        if i < turns.count { turns[i].answer = final; turns[i].done = true }
        if speak { speaker.feed(final, final: true) }
        status = nil
        busy = false
    }

    private func partialAnswer(_ i: Int, _ text: String, speak: Bool) {
        guard i < turns.count else { return }
        var t = turns[i]; t.answer = text; turns[i] = t
        if speak { if talk != .off { talk = .speaking }; speaker.feed(text, final: false) }
    }

    func speakAnswer(_ t: AskTurn) { speaker.stop(); speaker.speak(t.answer) }

    /// Mic button: listen once, then send what was said.
    func dictate() async {
        guard await AskListener.authorize() else { status = "Allow Microphone and Speech Recognition in Settings."; return }
        let wasPlaying = Player.shared.isPlaying
        if wasPlaying { Player.shared.pause() }
        speaker.stop()
        talk = .listening
        let text = await listener.listen(locale: locale, noSpeech: 7)
        talk = .off
        AskListener.restorePlaybackSession()
        if let text { await ask(text, speak: readAloud) }
        if wasPlaying && !readAloud { Player.shared.resume() }
    }

    func seek(_ seconds: Double) {
        let p = Player.shared
        if let t = track {
            let s = t.captionSource == "lyrics" ? t.sync.toAudio(seconds) : seconds
            if p.current?.id == t.id { p.seek(s) } else { p.play(t, in: [t], startAt: s) }
        } else if let url = onlineURL {
            if p.current?.id == streamID { p.seek(seconds); return }
            var t = Track(id: streamID, source: .files, title: target.title, artist: target.show, album: target.show, genre: "Podcast",
                          duration: target.duration, location: url, rootKey: "stream", persistentID: nil, addedAt: Date())
            t.theme = "Talks & Podcasts"
            t.transcriptState = .done
            EpisodeMeta.saveRaw(location: url, transcriptURL: target.transcriptURL, type: target.transcriptType, notes: target.notes)
            p.play(t, in: [t], startAt: seconds)
        }
    }
    var onlineURL: String?
    var canSeek: Bool { (transcript?.timed ?? false) && (track != nil || onlineURL != nil) }

    // MARK: Talk mode (hands-free back-and-forth)

    static let resumeWords = ["continue", "resume", "keep playing", "go on", "play", "carry on", "back to the episode",
                              "كمل", "كملي", "كمّل", "استمر", "كمل الحلقه", "شغل", "رجعني للحلقه", "يلا كمل"]
    static let stopWords = ["stop", "stop talking", "that's all", "thats all", "thank you", "thanks", "خلاص", "بس كده", "شكرا", "اسكت", "بلاش"]

    static func matches(_ text: String, _ words: [String]) -> Bool {
        let n = AskText.normalize(text)
        guard n.split(separator: " ").count <= 5 else { return false }
        return words.contains { n == AskText.normalize($0) || n.hasPrefix(AskText.normalize($0) + " ") || n.hasSuffix(" " + AskText.normalize($0)) }
    }

    func startTalk() {
        guard talk == .off else { return }
        talkTask = Task {
            guard await AskListener.authorize() else { status = "Allow Microphone and Speech Recognition in Settings."; return }
            let p = Player.shared
            resumeAfterTalk = p.isPlaying
            if p.isPlaying { p.pause() }       // the episode pauses while you talk
            speaker.stop()
            var first = true
            var resume = true
            while !Task.isCancelled {
                talk = .listening
                guard let heard = await listener.listen(locale: locale, noSpeech: first ? 9 : 6) else { break }  // silence: back to the episode
                first = false
                if Self.matches(heard, Self.resumeWords) { break }
                if Self.matches(heard, Self.stopWords) { resume = false; break }
                talk = .thinking
                await ask(heard, speak: true)
                talk = .speaking
                await speaker.waitUntilDone()
            }
            endTalk(resume: resume)
        }
    }

    func endTalk(resume: Bool = true) {
        talkTask?.cancel(); talkTask = nil
        listener.stop()
        speaker.stop()
        AskListener.restorePlaybackSession()
        talk = .off
        if resume && resumeAfterTalk { Player.shared.resume() }
        resumeAfterTalk = false
    }

    func close() {
        watch?.cancel()
        if talk != .off { endTalk(resume: true) } else { listener.stop(); speaker.stop() }
    }
}

// MARK: Sheet

struct AskEpisodeSheet: View {
    let target: AskTarget
    var onlineURL: String? = nil
    @StateObject private var model: AskModel
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(target: AskTarget, onlineURL: String? = nil) {
        self.target = target
        self.onlineURL = onlineURL
        let m = AskModel(target: target)
        m.onlineURL = onlineURL
        _model = StateObject(wrappedValue: m)
    }

    private var arabicUI: Bool { model.voiceLang == "ar" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if !model.llm.available { banner }
                            if model.turns.isEmpty { intro }
                            ForEach(model.turns) { t in
                                bubble(t.question, mine: true)
                                answerBubble(t)
                            }
                            if let s = model.status {
                                HStack(spacing: 8) { ProgressView().tint(.white); Text(s).font(.footnote).foregroundStyle(.secondary) }
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(16)
                    }
                    .onChange(of: model.turns) { _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                }
                if model.talk != .off { talkPanel }
                if model.talk == .off {
                    chips
                    inputBar
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(arabicUI ? "اسأل الحلقة" : "Ask this episode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { model.readAloud.toggle() } label: {
                        Image(systemName: model.readAloud ? "speaker.wave.2.fill" : "speaker.slash")
                    }
                    .accessibilityLabel(model.readAloud ? "Read answers aloud: on" : "Read answers aloud: off")
                }
                ToolbarItem(placement: .principal) {
                    Picker("Language", selection: $model.voiceLang) { Text("EN").tag("en"); Text("ع").tag("ar") }
                        .pickerStyle(.segmented).frame(width: 96)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { model.close(); dismiss() } }
            }
            .environment(\.openURL, OpenURLAction { url in
                if url.scheme == "melodia-seek" { model.seek(Double(url.host ?? "") ?? 0); return .handled }
                return .systemAction
            })
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .task { await model.load() }
        .onDisappear { model.close() }
    }

    // MARK: pieces

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(target.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            switch model.transcriptStatus {
            case .loading:
                Label(arabicUI ? "بيجهز النص…" : "Getting the transcript…", systemImage: "text.alignleft").font(.caption).foregroundStyle(.secondary)
            case .transcribing(let p):
                VStack(alignment: .leading, spacing: 4) {
                    Text((arabicUI ? "بيكتب نص الحلقة على الآيفون " : "Transcribing on your iPhone ") + "\(Int(p * 100))%")
                        .font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: p).tint(.white)
                }
            case .ready:
                let src = model.transcript?.source == .published ? (arabicUI ? "نص منشور مع الحلقة" : "Published transcript")
                                                                 : (arabicUI ? "نص من الآيفون" : "Transcribed on your iPhone")
                Label(src, systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
            case .missing(let why):
                Label(why, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.white.opacity(0.06))
    }

    private var banner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(model.llm.message, systemImage: "sparkles").font(.footnote.weight(.semibold))
            Text(arabicUI ? "تقدر برضه تدوّر في نص الحلقة: الإجابة هتكون أقرب المواضع مع الوقت، ودوس على الوقت عشان تسمع."
                          : "You can still search the transcript: answers show the closest moments with their times. Tap a time to hear it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(arabicUI ? "اسأل أي سؤال عن الحلقة، أو دوس «اتكلم» واسأل بصوتك." : "Ask anything about this episode, or tap Talk and just ask out loud.")
                .font(.subheadline)
            Text(arabicUI ? "الإجابات بتتعمل على الآيفون من نص الحلقة بس." : "Answers are made on your iPhone from the episode's transcript only.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 6)
    }

    private func bubble(_ s: String, mine: Bool) -> some View {
        HStack {
            if mine { Spacer(minLength: 40) }
            Text(s)
                .font(.body)
                .multilineTextAlignment(AskText.isArabic(s) ? .trailing : .leading)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .foregroundStyle(mine ? Color.black : Color.white)
                .background(RoundedRectangle(cornerRadius: 18).fill(mine ? Color.white : Color.white.opacity(0.1)))
            if !mine { Spacer(minLength: 40) }
        }
    }

    private func answerBubble(_ t: AskTurn) -> some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                if t.answer.isEmpty {
                    HStack(spacing: 4) { ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.white.opacity(0.6)).frame(width: 6, height: 6) } }
                } else {
                    Text(linked(t.answer))
                        .font(.body)
                        .multilineTextAlignment(AskText.isArabic(t.answer) ? .trailing : .leading)
                        .textSelection(.enabled)
                }
                if t.done && !t.answer.isEmpty {
                    HStack(spacing: 16) {
                        Button { model.speakAnswer(t) } label: { Image(systemName: "speaker.wave.2") }
                        Button { UIPasteboard.general.string = AskText.stripStamps(t.answer) } label: { Image(systemName: "doc.on.doc") }
                    }
                    .font(.caption).foregroundStyle(.secondary).buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.1)))
            Spacer(minLength: 30)
        }
    }

    /// [12:30] stamps become links that jump the player there.
    private func linked(_ s: String) -> AttributedString {
        var out = AttributedString()
        guard model.canSeek, let rx = try? NSRegularExpression(pattern: AskText.stampPattern) else { return AttributedString(s) }
        let ns = s as NSString
        var last = 0
        for m in rx.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            var stamp = AttributedString(ns.substring(with: m.range))
            if let sec = AskText.seconds(fromStamp: m, in: s), let u = URL(string: "melodia-seek://\(Int(sec))") {
                stamp.link = u
                stamp.font = .body.weight(.semibold)
                stamp.underlineStyle = .single
            }
            out += stamp
            last = m.range.location + m.range.length
        }
        out += AttributedString(ns.substring(from: last))
        return out
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(arabicUI ? "لخّص" : "Summarize") { model.send(arabicUI ? "لخّص الحلقة" : "Summarize this episode") }
                chip(arabicUI ? "أهم النقاط" : "Key points") { model.send(arabicUI ? "أهم النقاط الرئيسية" : "Key points") }
                chip(arabicUI ? "قالوا إيه عن…" : "What did they say about…") {
                    text = arabicUI ? "قالوا إيه عن " : "What did they say about "; focused = true
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .disabled(model.busy || model.transcript == nil)
    }

    private func chip(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().stroke(Color.white.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            Button { model.startTalk() } label: {
                Image(systemName: "waveform").font(.title3.weight(.bold)).foregroundStyle(.black)
                    .frame(width: 48, height: 48).background(Circle().fill(Color.white))
            }
            .accessibilityLabel(arabicUI ? "اتكلم" : "Talk")
            .disabled(model.transcript == nil)
            HStack {
                TextField(arabicUI ? "اسأل عن الحلقة…" : "Ask about this episode…", text: $text, axis: .vertical)
                    .lineLimit(1...4).focused($focused)
                    .onSubmit { model.send(text); text = "" }
                Button { Task { await model.dictate() } } label: { Image(systemName: "mic.fill") }
                    .accessibilityLabel(arabicUI ? "اسأل بصوتك" : "Speak a question")
                if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button { model.send(text); text = "" } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(model.busy)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 22).fill(Color.white.opacity(0.1)))
        }
        .padding(.horizontal, 16).padding(.bottom, 10).padding(.top, 2)
    }

    private var talkPanel: some View {
        VStack(spacing: 12) {
            let label: String = {
                switch model.talk {
                case .listening: return arabicUI ? "سامعك… اسأل" : "Listening… ask away"
                case .thinking: return arabicUI ? "بفكر…" : "Thinking…"
                case .speaking: return arabicUI ? "بجاوب… (اسأل تاني بعدها، أو قول «كمّل»)" : "Answering… (ask a follow-up, or say “continue”)"
                case .off: return ""
                }
            }()
            TalkOrb(phase: model.talk, level: model.listener.level)
                .frame(width: 120, height: 120)
                .onTapGesture { model.endTalk(resume: true) }
            Text(label).font(.subheadline.weight(.semibold))
            if model.talk == .listening && !model.listener.partial.isEmpty {
                Text(model.listener.partial).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(3)
            }
            Button { model.endTalk(resume: true) } label: {
                Label(arabicUI ? "كمّل الحلقة" : "Back to the episode", systemImage: "play.fill")
                    .font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().stroke(Color.white.opacity(0.4)))
            }
            .buttonStyle(.plain)
            if !model.listener.onDevice {
                Text(arabicUI ? "التعرّف على الكلام بالعربي مش متاح على الجهاز ده من غير إنترنت، فبيستخدم خدمة أبل."
                              : "On-device speech isn't available for this language on this iPhone, so Apple's speech service is used.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 18).padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.05))
    }
}

/// The big Talk circle: pulses with your voice while listening.
struct TalkOrb: View {
    let phase: AskModel.TalkPhase
    let level: Float
    @State private var pulse = false
    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.08))
                .scaleEffect(phase == .listening ? 1 + CGFloat(min(level * 3, 0.35)) : (pulse ? 1.08 : 0.96))
                .animation(.easeOut(duration: 0.12), value: level)
            Circle().fill(Color.white).padding(22)
            Image(systemName: phase == .listening ? "mic.fill" : phase == .thinking ? "ellipsis" : "waveform")
                .font(.system(size: 34, weight: .bold)).foregroundStyle(.black)
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true } }
        .accessibilityLabel("End Talk and go back to the episode")
    }
}
