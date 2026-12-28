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
        var rate: Float = Float(Narrator.defaultRate)   // AVSpeechUtterance rate (0…1, 0.5 = default)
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

    /// One sentence as one utterance. 3.0.1: plain utterances only (no SSML pitch drift, which made voices sound
    /// robotic); the pacing comes from real silence written between sentences, paragraphs and headings.
    static func utterance(_ text: String, voice: AVSpeechSynthesisVoice?, o: Options, index: Int, heading: Bool) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.voice = voice
        u.rate = heading ? o.rate * 0.95 : o.rate
        u.pitchMultiplier = o.pitch
        u.postUtteranceDelay = 0.15        // honoured by live speech; for the file we write the pause ourselves
        return u
    }

    // MARK: Rendering

    /// Renders a PDF to an m4a. Returns the audio URL, the timed words/lines, chapters and the language.
    struct Output { let audio: URL; let words: [TranscriptSegment]; let lines: [TranscriptSegment]; let chapters: [TimedText]; let language: String; let title: String; let author: String }

    @MainActor
    static func render(pdf: URL, options o: Options, progress: @escaping (Progress) -> Void, sentence: @escaping (String, Bool) -> Void = { _, _ in },
                       cancelled: @escaping () -> Bool) async throws -> Output {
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
        var base = safe
        if FileManager.default.fileExists(atPath: dir.appendingPathComponent(base + ".m4a").path) ||
            FileManager.default.fileExists(atPath: dir.appendingPathComponent(base + ".caf").path) { base += " " + String(UUID().uuidString.prefix(4)) }
        // render to uncompressed CAF first (always works), then convert to AAC .m4a
        let caf = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
        let writer: SpeechFileWriter
        do { writer = try SpeechFileWriter(url: caf) } catch { throw Err.write }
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
            progress(Progress(page: p + 1, pages: pages, fraction: Double(p) / Double(pages), status: "Recording page \(p + 1) of \(pages)…"))
            var pageChapterAdded = false
            let pageSentences = max(1, bs.reduce(0) { $0 + sentences($1.text).count })
            var doneOnPage = 0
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
                    sentence(s, b.kind == .heading)
                    let start = writer.seconds
                    let u = utterance(s, voice: voice, o: o, index: index, heading: b.kind == .heading)
                    index += 1
                    try await writer.speak(u, cancelled: cancelled)
                    let end = writer.seconds
                    addTimed(s, start: start, end: end, words: &words, lines: &lines)
                    doneOnPage += 1
                    progress(Progress(page: p + 1, pages: pages, fraction: (Double(p) + Double(doneOnPage) / Double(pageSentences)) / Double(pages),
                                      status: "Recording page \(p + 1) of \(pages)…"))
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
        if cancelled() { try? FileManager.default.removeItem(at: caf); throw Err.cancelled }
        guard !words.isEmpty else { try? FileManager.default.removeItem(at: caf); throw Err.noText }
        progress(Progress(page: pages, pages: pages, fraction: 1, status: "Saving the audio file…"))
        let m4a = dir.appendingPathComponent(base + ".m4a")
        let out: URL
        if await convertToM4A(caf, m4a) { out = m4a; try? FileManager.default.removeItem(at: caf) }
        else {      // keep the lossless file if AAC export isn't available
            out = dir.appendingPathComponent(base + ".caf")
            do { try FileManager.default.moveItem(at: caf, to: out) } catch { throw Err.write }
        }
        let lang = langCount.max { $0.value < $1.value }?.key ?? "en"
        return Output(audio: out, words: words, lines: lines, chapters: chapters, language: lang.hasPrefix("ar") ? "ar-SA" : (lang == "en" ? "en-US" : lang),
                      title: title, author: author)
    }

    /// Words get times spread over the sentence by length. Each sentence is one synced line (long ones are split
    /// at commas or every ~20 words), so the transcript highlights sentence by sentence while it plays.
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
            if line.count >= 20 || (line.count >= 12 && ",;،".contains(w.last ?? " ")) { flushLine() }
        }
        flushLine()
    }

    /// CAF (PCM) → AAC .m4a with AVAssetExportSession.
    static func convertToM4A(_ src: URL, _ dst: URL) async -> Bool {
        try? FileManager.default.removeItem(at: dst)
        let asset = AVURLAsset(url: src)
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return false }
        ex.outputURL = dst; ex.outputFileType = .m4a
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in ex.exportAsynchronously { c.resume() } }
        return ex.status == .completed && FileManager.default.fileExists(atPath: dst.path)
    }

    /// Adds the rendered audio to the library with its cover, transcript (synced lines) and chapters. The track is
    /// inserted directly with its transcript already done, so the background transcriber never touches it
    /// (3.0's version waited for a library scan, which was skipped when one was already running).
    @MainActor static func save(_ o: Output, cover: UIImage?) async -> String? {
        let rel = "/PDF Audiobooks/" + o.audio.lastPathComponent
        let id = await Task.detached { Library.docsTrackID(for: o.audio) }.value ?? ("file-docs-" + rel)
        let dur = (try? await AVURLAsset(url: o.audio).load(.duration)).map(CMTimeGetSeconds) ?? (o.lines.last.map { $0.start + $0.duration } ?? 0)
        let existing = Library.shared.track(id)
        var t = existing ?? Track(id: id, source: .files, title: o.title, artist: "", album: "PDF Audiobooks", genre: "Audiobook",
                                  duration: dur.isFinite ? dur : 0, location: String(id.dropFirst("file-docs-".count)), rootKey: nil,
                                  persistentID: nil, addedAt: Date())
        t.title = o.title; t.artist = o.author.isEmpty ? "PDF Audiobook" : o.author; t.album = "PDF Audiobooks"
        t.theme = "PDF Audiobooks"; t.words = o.words; t.transcript = o.lines; t.transcriptState = .done
        t.transcriptLanguage = o.language; t.captionSource = "pdf"; t.noLyrics = true; t.transcriptVersion = 6
        if dur.isFinite, dur > 0 { t.duration = dur }
        t.summary = TalkSummary(points: [], chapters: o.chapters, transcriptLines: o.lines.count, createdAt: Date())
        Library.shared.adopt(t)
        if let c = cover, let d = c.jpegData(compressionQuality: 0.88) { Artwork.shared.setImported(d, id: id) }
        Library.shared.save()
        return id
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

/// Collects synthesizer buffers into one PCM CAF file at a fixed format (voices differ in sample rate).
/// 3.0.1: each utterance has its own token, so a late "finished" from one sentence can no longer end the next one
/// early (in 3.0 that cut sentences short and pushed the transcript out of step); a watchdog ends a sentence that
/// never reports back, and cancel stops right away.
@MainActor
final class SpeechFileWriter: NSObject, AVSpeechSynthesizerDelegate {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let file: AVAudioFile
    private let synth = AVSpeechSynthesizer()
    private(set) var frames: AVAudioFramePosition = 0
    var seconds: Double { Double(frames) / format.sampleRate }
    private var converters: [String: AVAudioConverter] = [:]
    private var current: AVSpeechUtterance?
    private var finish: (() -> Void)?
    private var lastBuffer = Date()

    init(url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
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

    private func end(_ u: AVSpeechUtterance) {
        guard current === u else { return }       // a late signal from an earlier sentence: ignore
        current = nil
        let f = finish; finish = nil; f?()
    }

    /// Speaks one utterance into the file and returns when all of its audio is written.
    func speak(_ u: AVSpeechUtterance, cancelled: @escaping () -> Bool = { false }) async throws {
        if cancelled() { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            current = u
            lastBuffer = Date()
            finish = { c.resume() }
            synth.write(u) { [weak self] buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                Task { @MainActor in
                    guard let self, self.current === u else { return }
                    self.lastBuffer = Date()
                    if pcm.frameLength == 0 { self.end(u) } else { self.append(pcm) }
                }
            }
            // watchdog: no audio for 8 s (or cancel) ends this sentence so the render never hangs
            Task { @MainActor [weak self] in
                while let self, self.current === u {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if cancelled() { self.synth.stopSpeaking(at: .immediate); self.end(u); break }
                    if Date().timeIntervalSince(self.lastBuffer) > 8 { self.end(u); break }
                }
            }
        }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        // backup for iOS versions that don't send the empty end buffer; wait so queued buffers land first
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            self.end(u)
        }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.end(u) }
    }

    func close() { synth.stopSpeaking(at: .immediate) }
}

// MARK: - UI

struct PdfAudioSheet: View {
    let pdf: URL
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var player: Player
    @AppStorage("pdfStory") private var story = true
    @AppStorage("pdfRate") private var rate = Narrator.defaultRate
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
    @State private var spoken: [String] = []          // extracted text, sentence by sentence, as it is recorded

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
                        ProgressView(value: p.fraction) { Text(p.status) } currentValueLabel: { Text("\(Int(p.fraction * 100))%") }
                        Button(role: .destructive) { cancel = true } label: { Label("Cancel", systemImage: "xmark.circle") }
                    } footer: { Text("Melodia is recording the narration into an audio file. Keep this screen open until it finishes.") }
                    Section { PdfTranscriptPane(lines: spoken, trackID: nil) } header: { Text("Transcript") }
                } else if let id = doneID {
                    Section {
                        Label("Downloaded to your library under PDF Audiobooks. It plays offline and in the background, with Lock Screen controls, speed and bookmarks.", systemImage: "checkmark.circle.fill")
                        Button { if let t = Library.shared.track(id) { player.play(t, in: [t], startAt: 0) } } label: { Label("Play", systemImage: "play.fill") }
                    }
                    Section { PdfTranscriptPane(lines: Library.shared.track(id)?.transcript.map(\.text) ?? spoken, trackID: id) } header: { Text("Transcript") } footer: {
                        Text("The current sentence is highlighted while it plays; tap a sentence to jump there. The same text shows as synced lyrics in Now Playing.")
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
        error = nil; cancel = false; spoken = []; doneID = nil
        let o = PdfAudio.Options(englishVoice: voiceEN.isEmpty ? nil : voiceEN, arabicVoice: voiceAR.isEmpty ? nil : voiceAR, otherVoice: nil, rate: Float(rate), story: story, pitch: Float(pitch))
        progress = PdfAudio.Progress(page: 0, pages: pages, fraction: 0, status: "Starting…")
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            defer { progress = nil }
            do {
                let out = try await PdfAudio.render(pdf: pdf, options: o, progress: { progress = $0 }, sentence: { s, _ in spoken.append(s) }, cancelled: { cancel })
                doneID = await PdfAudio.save(out, cover: PdfAudio.cover(pdf))
                if doneID == nil { error = "The audio was made but couldn't be added to the library. It's in Files › Melodia › PDF Audiobooks." }
            } catch { self.error = error.localizedDescription }
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

/// The PDF's text as a scrollable transcript. While recording it follows the newest sentence; once saved it highlights
/// the sentence that is playing (from the track's synced lines) and jumps there on tap.
struct PdfTranscriptPane: View {
    let lines: [String]
    let trackID: String?
    @EnvironmentObject var player: Player

    var playingIndex: Int? {
        guard let id = trackID, player.current?.id == id, let t = Library.shared.track(id) else { return nil }
        let tm = t.sync.toLyrics(player.time)
        return t.transcript.lastIndex { $0.start <= tm + 0.1 }
    }

    var body: some View {
        let hi = trackID == nil ? (lines.isEmpty ? nil : lines.count - 1) : playingIndex
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if lines.isEmpty { Text("The text appears here as it's read.").foregroundStyle(.secondary) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        Text(l)
                            .font(.body.weight(i == hi ? .semibold : .regular))
                            .foregroundStyle(i == hi ? Color.white : Color.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(i == hi ? Color.white.opacity(0.12) : .clear))
                            .id(i)
                            .onTapGesture {
                                guard let id = trackID, let t = Library.shared.track(id), t.transcript.indices.contains(i) else { return }
                                let at = t.sync.toAudio(t.transcript[i].start)
                                if player.current?.id == id { player.seek(at) } else { player.play(t, in: [t], startAt: at) }
                            }
                    }
                }
            }
            .frame(height: 280)
            .onChange(of: hi) { i in if let i { withAnimation { proxy.scrollTo(i, anchor: .center) } } }
        }
    }
}

extension UTType {
    static let melodiaPackage = UTType(exportedAs: "com.johnsaad.melodia.package")
    /// Packages from versions before 3.0.1, still opened.
    static let audioscribePackage = UTType(exportedAs: "com.johnsaad.audioscribe.package")
}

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
