import SwiftUI
import PDFKit
import Vision
import NaturalLanguage
import AVFoundation
import UniformTypeIdentifiers

/// W. PDF to audio. Text comes from PDFKit (OCR with Vision for pages without a text layer), is cleaned
/// (hyphenation, repeated headers/footers, page numbers, URLs, citation marks, a trailing References section),
/// split into paragraphs and sentences, and read with Apple's on-device voices through
/// AVSpeechSynthesizer.write(_:toBufferCallback:). Every sentence's start time is recorded while the audio is
/// written, so the saved transcript follows the voice. Pages are handled one at a time to keep memory low.
enum PdfAudio {
    struct Options {
        var englishVoice: String?       // AVSpeechSynthesisVoice identifier
        var arabicVoice: String?
        var otherVoice: String?
        var rate: Float = 0.48          // AVSpeechUtterance rate (0…1, 0.5 = default)
        var story = true                // storytelling pacing vs plain reading
        var pitch: Float = 1            // narrator pitch (AVSpeechUtterance.pitchMultiplier, 0.5…2)
    }

    struct Progress { var page: Int; var pages: Int; var fraction: Double; var status: String }

    enum Err: LocalizedError {
        case open, noText, cancelled, write
        var errorDescription: String? {
            switch self {
            case .open: return "Couldn't open this PDF."
            case .noText: return "No readable text was found in this PDF."
            case .cancelled: return "Cancelled."
            case .write: return "Couldn't write the audio file."
            }
        }
    }

    // MARK: Voices

    static func quality(_ v: AVSpeechSynthesisVoice) -> Int {
        switch v.quality { case .premium: return 3; case .enhanced: return 2; default: return 1 }
    }
    static func qualityName(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality { case .premium: return "Premium"; case .enhanced: return "Enhanced"; default: return "Default" }
    }
    /// Installed voices for a language ("en", "ar"), best quality first.
    static func voices(_ lang: String) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(lang) }
            .sorted { (quality($0), $0.language == (lang == "en" ? "en-US" : "ar-SA") ? 1 : 0, $0.name) > (quality($1), $1.language == (lang == "en" ? "en-US" : "ar-SA") ? 1 : 0, $1.name) }
    }
    static func bestVoice(_ lang: String) -> AVSpeechSynthesisVoice? {
        voices(lang).first ?? AVSpeechSynthesisVoice(language: lang)
    }
    static func onlyDefaultQuality(_ lang: String) -> Bool { !voices(lang).contains { quality($0) > 1 } }

    // MARK: Text extraction & cleaning

    struct Block { enum Kind { case heading, paragraph }; let kind: Kind; let text: String }

    static func normKey(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: #"[\d٠-٩]+"#, with: "#", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// First pass: header/footer lines that repeat on many pages (digits ignored, so "Page 3" matches "Page 4").
    static func repeatedLines(_ doc: PDFDocument) -> Set<String> {
        var counts: [String: Int] = [:]
        let n = doc.pageCount
        guard n >= 3 else { return [] }
        for i in 0..<n {
            autoreleasepool {
                guard let s = doc.page(at: i)?.string else { return }
                let lines = s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                var edge = Set<String>()
                for l in lines.prefix(2) + lines.suffix(2) where l.count < 90 { edge.insert(normKey(l)) }
                for k in edge { counts[k, default: 0] += 1 }
            }
        }
        return Set(counts.filter { Double($0.value) >= max(3, Double(n) * 0.4) }.map(\.key))
    }

    static func ocr(_ page: PDFPage) -> String {
        let box = page.bounds(for: .mediaBox)
        let scale = min(2.5, 2200 / max(box.width, box.height, 1))
        let img = page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
        guard let cg = img.cgImage else { return "" }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        let supported = (try? req.supportedRecognitionLanguages()) ?? ["en-US"]
        req.recognitionLanguages = ["en-US", "ar-SA"].filter { supported.contains($0) }
        let h = VNImageRequestHandler(cgImage: cg, options: [:])
        try? h.perform([req])
        let obs = (req.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
        return obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Cleans one page's raw text into headings and paragraphs.
    static func blocks(_ raw: String, repeated: Set<String>, inReferences: inout Bool) -> [Block] {
        var lines = raw.replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        // drop repeated headers/footers and bare page numbers
        lines = lines.filter { l in
            if l.isEmpty { return true }
            if repeated.contains(normKey(l)) { return false }
            if l.range(of: #"^(page\s*)?[\d٠-٩ivxlc]{1,4}(\s*(of|/)\s*\d+)?$"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
            return true
        }
        let lengths = lines.filter { !$0.isEmpty }.map(\.count).sorted()
        let median = lengths.isEmpty ? 60 : lengths[lengths.count / 2]
        var out: [Block] = []
        var para = ""
        func flush() {
            let t = clean(para)
            if !t.isEmpty { out.append(Block(kind: .paragraph, text: t)) }
            para = ""
        }
        for (i, l) in lines.enumerated() {
            if inReferences { break }
            if l.isEmpty { flush(); continue }
            let lower = l.lowercased()
            if ["references", "bibliography", "works cited", "المراجع"].contains(lower.trimmingCharacters(in: .punctuationCharacters)) {
                flush(); inReferences = true; break
            }
            let isHeading = l.count < 70 && l.count >= 2 && !".,;:!?،؛".contains(l.last!) && para.isEmpty &&
                (l == l.uppercased() && l.rangeOfCharacter(from: .letters) != nil && l.count > 3 ||
                 lower.hasPrefix("chapter ") || lower.hasPrefix("part ") || l.hasPrefix("الفصل") || l.hasPrefix("الباب") ||
                 (l.split(separator: " ").count <= 8 && l.split(separator: " ").allSatisfy { $0.first?.isUppercase ?? false || $0.count <= 3 } && l.count < Int(Double(median) * 0.7)))
            if isHeading { flush(); out.append(Block(kind: .heading, text: clean(l))); continue }
            if para.hasSuffix("-"), let f = l.first, f.isLowercase { para.removeLast(); para += l }      // hyphenated line break
            else { para += para.isEmpty ? l : " " + l }
            // a short line ending a sentence closes the paragraph
            let next = i + 1 < lines.count ? lines[i + 1] : ""
            if l.count < Int(Double(median) * 0.75), let c = l.last, ".!?؟:\"”".contains(c), next.first?.isUppercase ?? true { flush() }
        }
        flush()
        return out
    }

    static func clean(_ s: String) -> String {
        var x = s
        x = x.replacingOccurrences(of: #"https?://\S+|www\.\S+"#, with: "", options: .regularExpression)
        x = x.replacingOccurrences(of: #"\[\d+(?:[,–-]\s*\d+)*\]"#, with: "", options: .regularExpression)        // [12], [3-5]
        x = x.replacingOccurrences(of: #"\((?:[A-Z][A-Za-z-]+(?: et al\.)?,? \d{4}[a-z]?(?:; )?)+\)"#, with: "", options: .regularExpression)  // (Smith, 2004)
        x = x.replacingOccurrences(of: "\u{00AD}", with: "")
        x = x.replacingOccurrences(of: #"\s+([,.;:!?])"#, with: "$1", options: .regularExpression)
        x = x.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        x = x.replacingOccurrences(of: "ﬁ", with: "fi").replacingOccurrences(of: "ﬂ", with: "fl")
        return x.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func language(_ s: String) -> String {
        let r = NLLanguageRecognizer()
        r.processString(s)
        return r.dominantLanguage?.rawValue ?? "en"
    }

    static func sentences(_ s: String) -> [String] {
        let tok = NLTokenizer(unit: .sentence)
        tok.string = s
        var out: [String] = []
        tok.enumerateTokens(in: s.startIndex..<s.endIndex) { r, _ in
            let t = s[r].trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(t) }
            return true
        }
        return out
    }

    // MARK: Utterances

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// One sentence as an utterance. Story style: SSML with short breaks at commas, a slightly slower rate,
    /// a small pitch drift between sentences and a slightly different pitch for quoted dialogue.
    static func utterance(_ text: String, voice: AVSpeechSynthesisVoice?, o: Options, index: Int, heading: Bool) -> AVSpeechUtterance {
        if o.story {
            let drift = [0, 2, -1, 1, -2, 0, 1][index % 7]
            let rate = Int(o.rate / 0.5 * 100) - (heading ? 6 : 0)
            var body = xml(text)
            body = body.replacingOccurrences(of: #"([,،;؛:])\s"#, with: "$1<break time=\"220ms\"/> ", options: .regularExpression)
            body = body.replacingOccurrences(of: #"(&quot;|“)(.+?)(&quot;|”)"#, with: "<prosody pitch=\"+6%\">$1$2$3</prosody>", options: .regularExpression)
            let p = drift + Int(((o.pitch - 1) * 100).rounded())
            let ssml = "<speak><prosody rate=\"\(rate)%\" pitch=\"\(p >= 0 ? "+" : "")\(p)%\">\(body)</prosody></speak>"
            if let u = AVSpeechUtterance(ssmlRepresentation: ssml) {
                u.voice = voice
                return u
            }
        }
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = o.story ? o.rate * 0.97 : o.rate
        if !o.story { u.pitchMultiplier = o.pitch }
        if o.story {
            u.pitchMultiplier = o.pitch * (1 + Float([0, 0.02, -0.01, 0.01, -0.02][index % 5]) + (text.contains("\"") || text.contains("“") ? 0.05 : 0))
            u.postUtteranceDelay = heading ? 0.6 : 0.2
        }
        return u
    }

    // MARK: Rendering

    /// Renders a PDF to an m4a. Returns the audio URL, the timed words/lines, chapters and the language.
    struct Output { let audio: URL; let words: [TranscriptSegment]; let lines: [TranscriptSegment]; let chapters: [TimedText]; let language: String; let title: String; let author: String }

    @MainActor
    static func render(pdf: URL, options o: Options, progress: @escaping (Progress) -> Void, cancelled: @escaping () -> Bool) async throws -> Output {
        guard let doc = PDFDocument(url: pdf) else { throw Err.open }
        let attrs = doc.documentAttributes ?? [:]
        let title = ((attrs[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 })
            ?? pdf.deletingPathExtension().lastPathComponent
        let author = (attrs[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
        let pages = doc.pageCount
        progress(Progress(page: 0, pages: pages, fraction: 0, status: "Reading the PDF…"))
        let repeated = await Task.detached(priority: .userInitiated) { repeatedLines(doc) }.value
        let dir = Library.documentsURL.appendingPathComponent("PDF Audiobooks")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = String(title.replacingOccurrences(of: "[/\\\\:?*\"<>|]", with: "-", options: .regularExpression).prefix(100))
        var out = dir.appendingPathComponent(safe + ".m4a")
        if FileManager.default.fileExists(atPath: out.path) { out = dir.appendingPathComponent(safe + " " + String(UUID().uuidString.prefix(4)) + ".m4a") }
        let writer = try SpeechFileWriter(url: out)
        var words: [TranscriptSegment] = [], lines: [TranscriptSegment] = [], chapters: [TimedText] = []
        var langCount: [String: Int] = [:]
        var inRefs = false
        var index = 0
        let voiceFor: (String) -> AVSpeechSynthesisVoice? = { lang in
            if lang.hasPrefix("ar") { return o.arabicVoice.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? bestVoice("ar") }
            if lang.hasPrefix("en") { return o.englishVoice.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? Narrator.voice ?? bestVoice("en") }
            return o.otherVoice.flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? bestVoice(lang) ?? bestVoice("en")
        }
        for p in 0..<pages {
            if cancelled() || inRefs { break }
            guard let page = doc.page(at: p) else { continue }
            var raw = page.string ?? ""
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).count < 20 {
                progress(Progress(page: p + 1, pages: pages, fraction: Double(p) / Double(pages), status: "Recognising text on page \(p + 1)…"))
                raw = await Task.detached(priority: .userInitiated) { ocr(page) }.value
            }
            let bs = blocks(raw, repeated: repeated, inReferences: &inRefs)
            progress(Progress(page: p + 1, pages: pages, fraction: Double(p) / Double(pages), status: "Reading page \(p + 1) of \(pages)…"))
            var pageChapterAdded = false
            for b in bs {
                if cancelled() { break }
                let lang = language(b.text)
                langCount[lang, default: 0] += b.text.count
                let voice = voiceFor(lang)
                if b.kind == .heading {
                    if o.story { writer.silence(0.9) }
                    chapters.append(TimedText(start: writer.seconds, text: b.text)); pageChapterAdded = true
                }
                for s in sentences(b.text) {
                    if cancelled() { break }
                    let start = writer.seconds
                    let u = utterance(s, voice: voice, o: o, index: index, heading: b.kind == .heading)
                    index += 1
                    try await writer.speak(u)
                    let end = writer.seconds
                    addTimed(s, start: start, end: end, words: &words, lines: &lines)
                    if o.story { writer.silence(b.kind == .heading ? 0.7 : (s.hasSuffix("?") || s.hasSuffix("!") ? 0.45 : 0.35)) }
                    else { writer.silence(0.15) }
                }
                if o.story && b.kind == .paragraph { writer.silence(0.55) }       // paragraph pause
            }
            if !pageChapterAdded && chapters.isEmpty && !words.isEmpty { chapters.append(TimedText(start: 0, text: "Page 1")) }
            if !pageChapterAdded, pages > 1, p > 0, p % max(1, pages / 12) == 0, !words.isEmpty, chapters.count < 40 {
                chapters.append(TimedText(start: max(0, words.last!.start), text: "Page \(p + 1)"))
            }
        }
        writer.close()
        if cancelled() { try? FileManager.default.removeItem(at: out); throw Err.cancelled }
        guard !words.isEmpty else { try? FileManager.default.removeItem(at: out); throw Err.noText }
        progress(Progress(page: pages, pages: pages, fraction: 1, status: "Saving…"))
        let lang = langCount.max { $0.value < $1.value }?.key ?? "en"
        return Output(audio: out, words: words, lines: lines, chapters: chapters, language: lang.hasPrefix("ar") ? "ar-SA" : (lang == "en" ? "en-US" : lang),
                      title: title, author: author)
    }

    /// Words get times spread over the sentence by length; long sentences become several caption lines.
    static func addTimed(_ s: String, start: Double, end: Double, words: inout [TranscriptSegment], lines: inout [TranscriptSegment]) {
        let parts = s.split(separator: " ").map(String.init)
        guard !parts.isEmpty else { return }
        let total = Double(parts.reduce(0) { $0 + $1.count + 1 })
        let span = max(end - start, 0.2)
        var t = start
        var line: [TranscriptSegment] = []
        func flushLine() {
            guard let f = line.first, let l = line.last else { return }
            lines.append(TranscriptSegment(start: f.start, duration: l.start + l.duration - f.start, text: line.map(\.text).joined(separator: " ")))
            line = []
        }
        for w in parts {
            let d = span * Double(w.count + 1) / total
            let seg = TranscriptSegment(start: t, duration: d, text: w)
            words.append(seg); line.append(seg)
            t += d
            if line.count >= 12 || (line.count >= 6 && ",;،".contains(w.last ?? " ")) { flushLine() }
        }
        flushLine()
    }

    /// Adds the rendered audio to the library with its cover, transcript and chapters.
    @MainActor static func save(_ o: Output, cover: UIImage?) async -> String? {
        await Library.shared.scan()
        guard let t = Library.shared.tracks.first(where: { $0.source == .files && $0.rootKey == nil && $0.location.hasSuffix("/PDF Audiobooks/" + o.audio.lastPathComponent) }) else { return nil }
        Library.shared.update(t.id) { x in
            x.title = o.title; x.artist = o.author.isEmpty ? "PDF Audiobook" : o.author; x.album = "PDF Audiobooks"
            x.theme = "PDF Audiobooks"; x.words = o.words; x.transcript = o.lines; x.transcriptState = .done
            x.transcriptLanguage = o.language; x.captionSource = "pdf"; x.noLyrics = true; x.transcriptVersion = 6
            x.summary = TalkSummary(points: [], chapters: o.chapters, transcriptLines: o.lines.count, createdAt: Date())
        }
        if let c = cover, let d = c.jpegData(compressionQuality: 0.88) { Artwork.shared.setImported(d, id: t.id) }
        Library.shared.save()
        return t.id
    }

    static func cover(_ pdf: URL) -> UIImage? {
        guard let page = PDFDocument(url: pdf)?.page(at: 0) else { return nil }
        let box = page.bounds(for: .mediaBox)
        let side: CGFloat = 900
        let pageImg = page.thumbnail(of: CGSize(width: side * box.width / max(box.height, 1), height: side), for: .mediaBox)
        // square cover: the page centred on black
        let r = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        return r.image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let w = pageImg.size.width * (side * 0.9 / max(pageImg.size.height, 1))
            pageImg.draw(in: CGRect(x: (side - w) / 2, y: side * 0.05, width: w, height: side * 0.9))
        }
    }
}

/// Collects synthesizer buffers into one AAC file at a fixed format (voices differ in sample rate).
@MainActor
final class SpeechFileWriter: NSObject, AVSpeechSynthesizerDelegate {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let file: AVAudioFile
    private let synth = AVSpeechSynthesizer()
    private(set) var frames: AVAudioFramePosition = 0
    var seconds: Double { Double(frames) / format.sampleRate }
    private var converters: [String: AVAudioConverter] = [:]
    private var finish: (() -> Void)?

    init(url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64000]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        super.init()
        synth.delegate = self
        synth.usesApplicationAudioSession = false
    }

    func silence(_ s: Double) {
        let n = AVAudioFrameCount(s * format.sampleRate)
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { return }
        b.frameLength = n
        memset(b.floatChannelData![0], 0, Int(n) * 4)
        try? file.write(from: b)
        frames += AVAudioFramePosition(n)
    }

    private func append(_ buf: AVAudioPCMBuffer) {
        guard buf.frameLength > 0 else { return }
        var src = buf
        if buf.format != format {
            let key = "\(buf.format.sampleRate)-\(buf.format.commonFormat.rawValue)-\(buf.format.channelCount)-\(buf.format.isInterleaved)"
            let conv = converters[key] ?? AVAudioConverter(from: buf.format, to: format)
            converters[key] = conv
            guard let conv else { return }
            let cap = AVAudioFrameCount(Double(buf.frameLength) * format.sampleRate / buf.format.sampleRate) + 64
            guard let dst = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return }
            var fed = false
            var err: NSError?
            conv.convert(to: dst, error: &err) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buf
            }
            src = dst
        }
        guard src.frameLength > 0 else { return }
        try? file.write(from: src)
        frames += AVAudioFramePosition(src.frameLength)
    }

    /// Speaks one utterance into the file and returns when it's done.
    func speak(_ u: AVSpeechUtterance) async throws {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var done = false
            let end: () -> Void = { if !done { done = true; c.resume() } }
            finish = end
            synth.write(u) { [weak self] buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                Task { @MainActor in
                    guard let self else { return }
                    if pcm.frameLength == 0 { self.finish?(); self.finish = nil } else { self.append(pcm) }
                }
            }
        }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        // backup for iOS versions that don't send the empty end buffer; wait so queued buffers land first
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self.finish?(); self.finish = nil
        }
    }

    func close() { synth.stopSpeaking(at: .immediate) }
}

// MARK: - UI

struct PdfAudioSheet: View {
    let pdf: URL
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var player: Player
    @AppStorage("pdfStory") private var story = true
    @AppStorage("pdfRate") private var rate = 0.48
    @AppStorage(Narrator.pitchKey) private var pitch = 1.0
    @AppStorage("pdfVoiceEN") private var voiceEN = ""
    @AppStorage("pdfVoiceAR") private var voiceAR = ""
    @AppStorage("pdfVoiceTipShown") private var tipShown = false
    @State private var progress: PdfAudio.Progress?
    @State private var cancel = false
    @State private var error: String?
    @State private var doneID: String?
    @State private var pages = 0
    @State private var title = ""
    @State private var tip: String?
    @State private var preview = AVSpeechSynthesizer()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.richtext").font(.largeTitle)
                        VStack(alignment: .leading) {
                            Text(title.isEmpty ? pdf.lastPathComponent : title).font(.headline).lineLimit(2)
                            Text("\(pages) page\(pages == 1 ? "" : "s")").foregroundStyle(.secondary)
                        }
                    }
                }
                if let p = progress {
                    Section {
                        ProgressView(value: p.fraction) { Text(p.status) }
                        Button(role: .destructive) { cancel = true } label: { Label("Cancel", systemImage: "xmark.circle") }
                    }
                } else if let id = doneID {
                    Section {
                        Label("Saved to your library under PDF Audiobooks.", systemImage: "checkmark.circle.fill")
                        Button { if let t = Library.shared.track(id) { player.play(t, in: [t], startAt: 0) }; dismiss() } label: { Label("Play Now", systemImage: "play.fill") }
                    }
                } else {
                    Section {
                        Picker(selection: $story) {
                            Text("Story").tag(true)
                            Text("Plain").tag(false)
                        } label: { Label("Style", systemImage: "book") }
                        .pickerStyle(.segmented)
                        VStack(alignment: .leading) {
                            Text("Speed: " + String(format: "%.2f", rate / 0.5) + "×")
                            Slider(value: $rate, in: 0.3...0.62, step: 0.01)
                        }
                    } footer: { Text(story ? "Story: sentence-by-sentence pacing with pauses at commas, sentence ends, paragraphs and chapter titles, a slightly slower pace and small pitch changes; quoted dialogue is voiced a little differently." : "Plain: steady reading with short pauses.") }
                    Section {
                        NavigationLink { NarratorSettingsView() } label: {
                            LabeledContent("English narrator", value: voiceEN.isEmpty ? "Best available" : (AVSpeechSynthesisVoice(identifier: voiceEN)?.name ?? "Best available"))
                        }
                    } footer: { Text("Voice, speed and pitch for English text. More voices: iPhone Settings → Accessibility → Spoken Content → Voices → English (US).") }
                    voicePicker("Arabic voice", lang: "ar", selection: $voiceAR)
                    if let tip {
                        Section { Text(tip).font(.footnote) }
                    }
                    Section {
                        Button { start() } label: { Label("Make Audio", systemImage: "waveform").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    } footer: {
                        Text("Uses Apple's voices on your iPhone (not recordings of real people or cloned voices). Scanned pages are read with on-device text recognition. Captions follow the voice.")
                    }
                }
                if let e = error { Section { Text(e).foregroundStyle(.orange) } }
            }
            .navigationTitle("Make Audio from PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { cancel = true; dismiss() } } }
            .task {
                if let d = PDFDocument(url: pdf) {
                    pages = d.pageCount
                    title = (d.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) ?? pdf.deletingPathExtension().lastPathComponent
                }
                if !tipShown {
                    var langs: [String] = []
                    if PdfAudio.onlyDefaultQuality("en") { langs.append("English") }
                    if PdfAudio.onlyDefaultQuality("ar") { langs.append("Arabic") }
                    if !langs.isEmpty {
                        tip = "For a more natural voice: Settings › Accessibility › Spoken Content › Voices › \(langs.joined(separator: " (or ")) \(langs.count > 1 ? ")" : "")› download a Premium or Enhanced voice (e.g. Zoe/Ava Premium, Majed Enhanced)."
                        tipShown = true
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(progress != nil)
    }

    func voicePicker(_ title: String, lang: String, selection: Binding<String>) -> some View {
        let vs = PdfAudio.voices(lang)
        return Section {
            Picker(title, selection: selection) {
                Text("Best available" + (vs.first.map { " (\($0.name), \(PdfAudio.qualityName($0)))" } ?? "")).tag("")
                ForEach(vs, id: \.identifier) { v in Text("\(v.name) · \(PdfAudio.qualityName(v)) · \(v.language)").tag(v.identifier) }
            }
            Button {
                let v = selection.wrappedValue.isEmpty ? vs.first : AVSpeechSynthesisVoice(identifier: selection.wrappedValue)
                let u = AVSpeechUtterance(string: lang == "ar" ? "مرحبا، هذا صوت القراءة." : "Once upon a time, this is how your book will sound.")
                u.voice = v; u.rate = Float(rate)
                preview.stopSpeaking(at: .immediate); preview.speak(u)
            } label: { Label("Preview", systemImage: "play.circle") }
            .disabled(vs.isEmpty)
        } footer: { if vs.isEmpty { Text("No \(lang == "ar" ? "Arabic" : "English") voice installed.") } }
    }

    func start() {
        error = nil; cancel = false
        let o = PdfAudio.Options(englishVoice: voiceEN.isEmpty ? nil : voiceEN, arabicVoice: voiceAR.isEmpty ? nil : voiceAR, otherVoice: nil, rate: Float(rate), story: story, pitch: Float(pitch))
        progress = PdfAudio.Progress(page: 0, pages: pages, fraction: 0, status: "Starting…")
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer { progress = nil }
            do {
                let out = try await PdfAudio.render(pdf: pdf, options: o, progress: { progress = $0 }, cancelled: { cancel })
                doneID = await PdfAudio.save(out, cover: PdfAudio.cover(pdf))
                if doneID == nil { error = "The audio was made but couldn't be added to the library. It's in Files › Melodia › PDF Audiobooks." }
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension UTType { static let audioscribePackage = UTType(exportedAs: "com.johnsaad.audioscribe.package") }

extension PdfAudio {
    /// Copies a picked / shared PDF into the app's temporary folder so it stays readable after the
    /// security-scoped access ends (Files picker, "Open in Melodia", share sheet).
    static func localCopy(_ url: URL) -> URL? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PDF Import", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dst)
        var err: NSError?
        var ok = false
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &err) { src in
            ok = (try? FileManager.default.copyItem(at: src, to: dst)) != nil
        }
        return ok ? dst : nil
    }
}

/// Entry point used by the Library menu, Shortcuts and "Open in Melodia": asks for a PDF when none is given.
struct PdfRouteSheet: View {
    let initial: URL?
    @State private var pdf: URL?
    @State private var picking = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let pdf { PdfAudioSheet(pdf: pdf) }
            else {
                NavigationStack {
                    VStack(spacing: 18) {
                        Image(systemName: "doc.richtext").font(.system(size: 54)).accessibilityHidden(true)
                        Text("Turn a PDF into an audiobook").font(.title3.bold()).multilineTextAlignment(.center)
                        Text("Pick a PDF from Files. Melodia reads it aloud with Apple's on-device voices and saves the audio, with captions, to your library.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button { picking = true } label: { Label("Choose PDF", systemImage: "folder").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            .accessibilityHint("Opens Files to pick a PDF")
                        if let error { Text(error).foregroundStyle(.orange).font(.footnote) }
                    }
                    .padding(24)
                    .navigationTitle("PDF to Audio").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
                }
                .preferredColorScheme(.dark)
            }
        }
        .onAppear { if pdf == nil { if let initial { pdf = initial } else { picking = true } } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let u): if let c = PdfAudio.localCopy(u) { pdf = c } else { error = "Couldn't open that PDF." }
            case .failure(let e): error = e.localizedDescription
            }
        }
    }
}
