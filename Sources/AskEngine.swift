import Foundation
import NaturalLanguage
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - "Ask this episode": transcript sources, search index, and the answer engine.
//
// Answers come only from the phone:
// - With Apple Intelligence (iOS 26+, iPhone 15 Pro or newer) the on-device Foundation Model writes the answer from
//   transcript excerpts. This code is compiled only when the SDK has FoundationModels (Xcode 26); the Linux build
//   uses the iOS 16.5 SDK, so its IPA always takes the transcript-search path.
// - Everywhere else Ask finds the best-matching moments in the transcript (keyword search with timestamps).

enum AskText {
    /// HTML show notes -> plain text.
    static func plain(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<br ?/?>|</p>|</li>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&#8217;", "’")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\n\\s*\\n+", with: "\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isArabic(_ s: String) -> Bool { Transcriber.looksArabic(s) }

    /// Lower-case, Arabic letters unified (alef/yaa/taa marbuta, no diacritics), punctuation removed.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        t = t.replacingOccurrences(of: "[\\u064B-\\u0652\\u0640]", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[أإآ]", with: "ا", options: .regularExpression)
        t = t.replacingOccurrences(of: "ى", with: "ي").replacingOccurrences(of: "ة", with: "ه")
        t = t.replacingOccurrences(of: "[^\\p{L}\\p{N}]+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    static let stop: Set<String> = ["the", "a", "an", "and", "or", "of", "to", "in", "on", "for", "is", "are", "was", "were", "it", "that",
        "this", "what", "did", "do", "does", "they", "he", "she", "about", "say", "said", "with", "how", "why", "who", "when", "where",
        "you", "we", "i", "be", "been", "at", "as", "by", "from", "his", "her", "their", "them", "there", "so", "but", "not", "have", "has",
        "في", "من", "على", "عن", "الى", "إلى", "ان", "أن", "ما", "ماذا", "هل", "هو", "هي", "قال", "قالوا", "اللي", "ده", "دي", "كان", "و", "يا", "لا", "مع"]

    static func terms(_ s: String) -> [String] {
        normalize(s).split(separator: " ").map(String.init).filter { $0.count > 1 && !stop.contains($0) }
            .map { w in
                // light Arabic prefix stripping: "ال", "وال", "بال"
                for p in ["وال", "بال", "فال", "ال"] where w.hasPrefix(p) && w.count > p.count + 2 { return String(w.dropFirst(p.count)) }
                return w
            }
    }

    /// "[12:30]" / "[1:02:03]" stamps inside an answer, as seconds.
    static let stampPattern = "\\[(?:(\\d{1,2}):)?(\\d{1,2}):(\\d{2})\\]"
    static func seconds(fromStamp m: NSTextCheckingResult, in s: String) -> Double? {
        let ns = s as NSString
        func g(_ i: Int) -> Double? { let r = m.range(at: i); return r.location == NSNotFound ? nil : Double(ns.substring(with: r)) }
        guard let mm = g(2), let ss = g(3) else { return nil }
        return (g(1) ?? 0) * 3600 + mm * 60 + ss
    }
    static func stripStamps(_ s: String) -> String {
        s.replacingOccurrences(of: stampPattern, with: "", options: .regularExpression)
         .replacingOccurrences(of: "[*#_`]", with: "", options: .regularExpression)
    }
}

// MARK: Target

/// What Ask is about: a library track (downloaded episode, audiobook) or an online episode not downloaded yet.
struct AskTarget: Identifiable {
    let id: String            // cache key
    let title: String
    let show: String
    let trackID: String?
    let transcriptURL: URL?
    let transcriptType: String
    let notes: String
    let duration: Double

    @MainActor static func online(_ ep: Episode, show: PodcastShow) -> AskTarget {
        // If this episode is already downloaded, use the library copy (it can be played and transcribed).
        let file = Downloads.safe(ep.title)
        let lib = Library.shared.tracks.first { $0.id.contains("/Podcasts/") && $0.location.contains(file) }
        return AskTarget(id: "ep-" + String(ep.audioURL.absoluteString.hashValue.magnitude), title: ep.title, show: show.collectionName,
                         trackID: lib?.id, transcriptURL: ep.transcriptURL, transcriptType: ep.transcriptType, notes: ep.notes,
                         duration: lib?.duration ?? 0)
    }

    @MainActor static func track(_ t: Track) -> AskTarget {
        let meta = EpisodeMeta.lookup(location: t.location)
        let streamed = t.id.hasPrefix("stream-podcast-")   // an online episode started from Ask: same cache as before
        return AskTarget(id: streamed ? String(t.id.dropFirst("stream-podcast-".count)) : "tr-" + t.id, title: t.title, show: t.displayArtist, trackID: t.id,
                         transcriptURL: meta?.transcriptURL, transcriptType: meta?.transcriptType ?? "", notes: meta?.notes ?? "",
                         duration: t.duration)
    }

    /// Podcast-like items get the Ask button in Now Playing.
    static func eligible(_ t: Track) -> Bool {
        t.theme == "Talks & Podcasts" || t.id.contains("/Podcasts/") || t.genre.lowercased().contains("podcast")
            || t.genre.lowercased().contains("audiobook") || t.duration > 900
    }
}

/// Feed details kept for downloaded episodes (file name -> transcript link + show notes).
enum EpisodeMeta {
    struct Info { let transcriptURL: URL?; let transcriptType: String; let notes: String }
    private static let key = "episodeMeta"
    static func save(fileName: String, episode ep: Episode) {
        guard ep.transcriptURL != nil || !ep.notes.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
        all[fileName] = ["t": ep.transcriptURL?.absoluteString ?? "", "y": ep.transcriptType, "n": String(ep.notes.prefix(4000))]
        UserDefaults.standard.set(all, forKey: key)
    }
    static func saveRaw(location: String, transcriptURL: URL?, type: String, notes: String) {
        guard transcriptURL != nil || !notes.isEmpty else { return }
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]] ?? [:]
        all[(location as NSString).lastPathComponent] = ["t": transcriptURL?.absoluteString ?? "", "y": type, "n": String(notes.prefix(4000))]
        UserDefaults.standard.set(all, forKey: key)
    }
    static func lookup(location: String) -> Info? {
        let name = (location as NSString).lastPathComponent
        guard let all = UserDefaults.standard.dictionary(forKey: key) as? [String: [String: String]], let d = all[name] else { return nil }
        return Info(transcriptURL: URL(string: d["t"] ?? ""), transcriptType: d["y"] ?? "", notes: d["n"] ?? "")
    }
}

// MARK: Transcript

struct AskLine: Codable, Hashable { let start: Double; let text: String }   // start < 0 = untimed

enum AskTranscriptSource: String, Codable { case published, device, notes }

struct AskTranscript: Codable {
    var lines: [AskLine]
    var source: AskTranscriptSource
    var timed: Bool { lines.contains { $0.start > 0 } }
    var language: String { AskText.isArabic(lines.prefix(40).map(\.text).joined(separator: " ")) ? "ar" : "en" }
    var characterCount: Int { lines.reduce(0) { $0 + $1.text.count } }
}

enum AskTranscripts {
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AskTranscripts")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static func file(_ key: String) -> URL { dir.appendingPathComponent(key.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression).suffix(120) + ".json") }

    static func cached(_ key: String) -> AskTranscript? {
        guard let d = try? Data(contentsOf: file(key)) else { return nil }
        return try? JSONDecoder().decode(AskTranscript.self, from: d)
    }
    static func store(_ t: AskTranscript, key: String) {
        if let d = try? JSONEncoder().encode(t) { try? d.write(to: file(key)) }
    }

    /// Downloads and parses a published transcript (WebVTT, SRT, Podcasting 2.0 JSON, HTML or plain text).
    static func fetchPublished(_ url: URL, type: String) async -> AskTranscript? {
        var req = URLRequest(url: url); req.timeoutInterval = 25
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let body = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        let lines = parse(body, type: type.isEmpty ? url.pathExtension.lowercased() : type)
        return lines.count >= 3 ? AskTranscript(lines: lines, source: .published) : nil
    }

    static func parse(_ body: String, type: String) -> [AskLine] {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if type.contains("json") || trimmed.hasPrefix("{") {
            struct Seg: Decodable { let startTime: Double?; let body: String? }
            struct Doc: Decodable { let segments: [Seg]? }
            if let d = trimmed.data(using: .utf8), let doc = try? JSONDecoder().decode(Doc.self, from: d), let segs = doc.segments {
                return merge(segs.compactMap { s in s.body.map { AskLine(start: s.startTime ?? -1, text: $0) } })
            }
        }
        if type.contains("vtt") || type.contains("srt") || type.contains("subrip") || trimmed.hasPrefix("WEBVTT")
            || trimmed.range(of: "\\d{2}:\\d{2}[:.,]\\d{2}.*-->", options: .regularExpression) != nil {
            var out: [AskLine] = []
            var start: Double?
            var buf: [String] = []
            func flush() { if let s = start, !buf.isEmpty { out.append(AskLine(start: s, text: buf.joined(separator: " "))) }; buf = []; start = nil }
            for raw in trimmed.components(separatedBy: .newlines) {
                let l = raw.trimmingCharacters(in: .whitespaces)
                if l.contains("-->") {
                    flush()
                    start = stamp(String(l.components(separatedBy: "-->")[0]))
                } else if l.isEmpty { flush() }
                else if start != nil, Int(l) == nil || !buf.isEmpty {
                    let clean = l.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    if !clean.isEmpty { buf.append(clean) }
                }
            }
            flush()
            return merge(out)
        }
        // HTML or plain text: paragraphs, untimed
        let text = type.contains("html") || trimmed.hasPrefix("<") ? AskText.plain(trimmed) : trimmed
        return text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { AskLine(start: -1, text: $0) }
    }

    /// "00:01:02.500" / "01:02,5" -> seconds
    static func stamp(_ s: String) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) }
        switch p.count { case 3: return p[0] * 3600 + p[1] * 60 + p[2]; case 2: return p[0] * 60 + p[1]; case 1: return p[0]; default: return nil }
    }

    /// Joins tiny cues into sentence-sized lines (keeps the first cue's time).
    static func merge(_ cues: [AskLine]) -> [AskLine] {
        var out: [AskLine] = []
        var cur: AskLine?
        for c in cues {
            let t = c.text.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if var x = cur {
                x = AskLine(start: x.start, text: x.text + " " + t)
                cur = x
            } else { cur = AskLine(start: c.start, text: t) }
            if let x = cur, x.text.count > 160 || (".?!؟".contains(x.text.last ?? " ") && x.text.count > 40) { out.append(x); cur = nil }
        }
        if let x = cur { out.append(x) }
        return out
    }

    /// The library track's own speech transcript (Melodia's on-device/Apple transcription).
    static func fromTrack(_ t: Track) -> AskTranscript? {
        let ss = TalkSummarizer.sentences(t)
        guard !ss.isEmpty else { return nil }
        return AskTranscript(lines: ss.map { AskLine(start: $0.start, text: $0.text) }, source: .device)
    }

    static func fromNotes(_ notes: String) -> AskTranscript? {
        let ls = notes.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count > 2 }
        return ls.isEmpty ? nil : AskTranscript(lines: ls.map { AskLine(start: -1, text: $0) }, source: .notes)
    }
}

// MARK: Index (passages + keyword search)

struct AskPassage: Hashable { let start: Double; let end: Double; let text: String; let index: Int }

struct AskIndex {
    let passages: [AskPassage]
    let timed: Bool
    private let termSets: [[String: Int]]
    private let idf: [String: Double]

    init(_ t: AskTranscript, passageChars: Int = 600) {
        var ps: [AskPassage] = []
        var buf = "", start = -1.0, last = -1.0
        for l in t.lines {
            if buf.isEmpty { start = l.start }
            buf += (buf.isEmpty ? "" : " ") + l.text
            last = l.start
            if buf.count >= passageChars { ps.append(AskPassage(start: start, end: last, text: buf, index: ps.count)); buf = "" }
        }
        if !buf.isEmpty { ps.append(AskPassage(start: start, end: last, text: buf, index: ps.count)) }
        passages = ps
        timed = t.timed
        termSets = ps.map { p in AskText.terms(p.text).reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        var df: [String: Int] = [:]
        for s in termSets { for k in s.keys { df[k, default: 0] += 1 } }
        let n = Double(max(ps.count, 1))
        idf = df.mapValues { log(n / Double($0)) + 1 }
    }

    /// Best passages for a question, highest score first (score 0 = no word in common).
    func search(_ query: String, limit: Int = 6) -> [(AskPassage, Double)] {
        let q = Set(AskText.terms(query))
        guard !q.isEmpty else { return [] }
        var scored: [(AskPassage, Double)] = []
        for (i, p) in passages.enumerated() {
            var s = 0.0
            for w in q {
                if let c = termSets[i][w] { s += (idf[w] ?? 1) * (1 + log(Double(c))) }
                else if w.count >= 4, termSets[i].keys.contains(where: { $0.hasPrefix(w) || w.hasPrefix($0) && $0.count >= 4 }) { s += (idf[w] ?? 1) * 0.5 }
            }
            if s > 0 { scored.append((p, s)) }
        }
        return Array(scored.sorted { $0.1 > $1.1 }.prefix(limit))
    }

    /// Passages ending at or before `position` (the most recent ones), oldest first.
    func recent(before position: Double, maxChars: Int) -> [AskPassage] {
        guard timed else { return [] }
        var out: [AskPassage] = [], n = 0
        for p in passages.reversed() where p.start <= position {
            if n + p.text.count > maxChars { break }
            out.insert(p, at: 0); n += p.text.count
        }
        return out
    }

    /// Extractive key points: one high-weight sentence-ish passage per section, in time order.
    func keyPoints(_ count: Int = 6) -> [AskPassage] {
        guard !passages.isEmpty else { return [] }
        var global: [String: Double] = [:]
        for s in termSets { for (k, c) in s { global[k, default: 0] += Double(c) * (idf[k] ?? 1) } }
        func score(_ i: Int) -> Double {
            let s = termSets[i]; let len = Double(max(s.values.reduce(0, +), 1))
            return s.reduce(0) { $0 + (global[$1.key] ?? 0) } / len
        }
        let sections = min(count, passages.count)
        var out: [AskPassage] = []
        for k in 0..<sections {
            let lo = k * passages.count / sections, hi = max(lo + 1, (k + 1) * passages.count / sections)
            if let best = (lo..<hi).max(by: { score($0) < score($1) }) { out.append(passages[best]) }
        }
        return out
    }
}

// MARK: Answer engine

enum AskLLM {
    struct Status { let available: Bool; let message: String }

    static var status: Status {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return Status(available: true, message: "")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible: return Status(available: false, message: "Ask needs iPhone 15 Pro or newer with Apple Intelligence.")
                case .appleIntelligenceNotEnabled: return Status(available: false, message: "Turn on Apple Intelligence in Settings to get written answers.")
                case .modelNotReady: return Status(available: false, message: "Apple Intelligence is still getting ready on this iPhone. Try again in a while.")
                @unknown default: return Status(available: false, message: "Apple Intelligence isn't available right now.")
                }
            }
        }
        return Status(available: false, message: "Ask needs iPhone 15 Pro or newer with Apple Intelligence (iOS 26).")
        #else
        return Status(available: false, message: "Ask needs iPhone 15 Pro or newer with Apple Intelligence. This build answers with transcript search.")
        #endif
    }

    /// Whether the on-device model takes Arabic directly; if not, Melodia translates with ML Kit.
    static var speaksArabic: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.supportedLanguages.contains { $0.languageCode?.identifier == "ar" }
        }
        #endif
        return false
    }

    /// Streams one answer; `onText` gets the whole text so far. Throws `AskError.context` when the prompt was too long.
    static func generate(instructions: String, prompt: String, onText: @escaping @MainActor (String) -> Void) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: instructions)
            var last = ""
            do {
                for try await snap in session.streamResponse(to: prompt) {
                    last = snap.content
                    let s = last
                    await onText(s)
                }
            } catch let e as LanguageModelSession.GenerationError {
                if case .exceededContextWindowSize = e { throw AskError.context }
                throw e
            }
            return last
        }
        #endif
        throw AskError.unavailable
    }
}

enum AskError: Error { case context, unavailable }

struct AskTurn: Identifiable, Equatable {
    let id = UUID()
    let question: String
    var answer: String
    var done = false
    var spokenLanguage: String = "en"
}

/// Builds prompts from the transcript and runs the model (or the transcript-search fallback).
@MainActor
final class AskBrain {
    let index: AskIndex
    let transcript: AskTranscript
    let title: String
    init(transcript: AskTranscript, title: String) {
        self.transcript = transcript
        self.title = title
        self.index = AskIndex(transcript)
    }

    enum Kind { case question, summary, keyPoints }

    static func kind(of q: String) -> Kind {
        let l = q.lowercased()
        if l.hasPrefix("summarize") || l.hasPrefix("summary") || l.contains("لخص") || l.contains("ملخص") || l.contains("لخّص") { return .summary }
        if l.hasPrefix("key points") || l.contains("main points") || l.contains("أهم النقاط") || l.contains("النقاط الرئيسية") { return .keyPoints }
        return .question
    }

    /// Answers `question`; `onText` receives the answer so far (already in the question's language).
    func answer(_ question: String, history: [AskTurn], position: Double?, status: @escaping @MainActor (String?) -> Void,
                onText: @escaping @MainActor (String) -> Void) async -> String {
        let arabic = AskText.isArabic(question)
        let k = Self.kind(of: question)
        if !AskLLM.status.available {
            // Transcript search only; a question in the other language is translated first (ML Kit, on-device) so words can match.
            var searchQ = question
            if k == .question, arabic != (transcript.language == "ar") {
                status("Translating…")
                searchQ = await Translator.translateText(question, from: arabic ? "ar" : "en", to: arabic ? "en" : "ar") ?? question
                status(nil)
            }
            return fallback(searchQ, kind: k, arabic: arabic)
        }

        // Language plan: the model may not take Arabic; then ask it in English and translate both ways (ML Kit, on-device).
        let translate = !AskLLM.speaksArabic
        let srcArabic = transcript.language == "ar"
        var q = question
        if arabic && translate { status("Translating…"); q = await Translator.translateText(question, from: "ar", to: "en") ?? question }

        do {
            var english: String
            switch k {
            case .summary, .keyPoints:
                english = try await summarize(points: k == .keyPoints, translateSource: translate && srcArabic, status: status,
                                              onText: { t in if !(arabic && translate) { onText(t) } })
            case .question:
                // Search in the transcript's language.
                var searchQ = q
                if srcArabic && !arabic { searchQ = await Translator.translateText(q, from: "en", to: "ar") ?? q }
                if !srcArabic && arabic && !translate { searchQ = await Translator.translateText(question, from: "ar", to: "en") ?? question }
                english = try await ask(q, searchQuery: searchQ, history: history, position: position,
                                        replyArabic: arabic && !translate, translateSource: translate && srcArabic, status: status,
                                        onText: { t in if !(arabic && translate) { onText(t) } })
            }
            status(nil)
            if arabic && translate {
                status("Translating the answer…")
                let ar = await translateKeepingStamps(english)
                status(nil)
                onText(ar)
                return ar
            }
            return english
        } catch {
            status(nil)
            return fallback(q, kind: k, arabic: arabic)
        }
    }

    /// Translates sentence by sentence and keeps [mm:ss] stamps where they were.
    func translateKeepingStamps(_ english: String) async -> String {
        var out: [String] = []
        for line in english.components(separatedBy: "\n") {
            let stamps = (try? NSRegularExpression(pattern: AskText.stampPattern))?.matches(in: line, range: NSRange(line.startIndex..., in: line))
                .map { (line as NSString).substring(with: $0.range) } ?? []
            let body = AskText.stripStamps(line).trimmingCharacters(in: .whitespaces)
            if body.isEmpty { out.append(stamps.joined(separator: " ")); continue }
            let tr = await Translator.translateText(body, from: "en", to: "ar") ?? body
            out.append((stamps.isEmpty ? "" : stamps.joined(separator: " ") + " ") + tr)
        }
        return out.joined(separator: "\n")
    }

    private func excerpt(_ p: AskPassage, translateSource: Bool) async -> String {
        let text = translateSource ? (await Translator.translateText(p.text, from: "ar", to: "en") ?? p.text) : p.text
        return (index.timed && p.start >= 0 ? "[\(fmtTime(p.start))] " : "") + text
    }

    private var budget: Int { AskLLM.speaksArabic && transcript.language == "ar" ? 3200 : 5200 }

    private func ask(_ q: String, searchQuery: String, history: [AskTurn], position: Double?, replyArabic: Bool, translateSource: Bool,
                     status: @escaping @MainActor (String?) -> Void, onText: @escaping @MainActor (String) -> Void) async throws -> String {
        var budget = self.budget
        for _ in 0..<2 {
            status("Reading the transcript…")
            var chosen: [AskPassage] = []
            var used = 0
            // 1) what was just said (up to the playhead)
            if let pos = position { for p in index.recent(before: pos, maxChars: budget / 3) { chosen.append(p); used += p.text.count } }
            // 2) best matches anywhere in the episode
            for (p, _) in index.search(searchQuery, limit: 8) where !chosen.contains(p) {
                if used + p.text.count > budget { break }
                chosen.append(p); used += p.text.count
            }
            // 3) nothing matched: the opening of the episode
            if chosen.isEmpty { for p in index.passages { if used + p.text.count > budget { break }; chosen.append(p); used += p.text.count } }
            chosen.sort { $0.index < $1.index }
            var parts: [String] = []
            for p in chosen { parts.append(await excerpt(p, translateSource: translateSource)) }

            let where_ = position.map { "The listener is at \(fmtTime($0)) in the episode. Excerpts after that point haven't been heard yet." } ?? ""
            let hist = history.suffix(2).map { "Q: \($0.question.prefix(200))\nA: \(AskText.stripStamps($0.answer).prefix(300))" }.joined(separator: "\n")
            let instructions = """
            You answer questions about the podcast episode "\(title)" using only the transcript excerpts given. \
            If the excerpts don't contain the answer, say you couldn't find it in the episode. Be brief: 2 to 5 sentences. \
            After each fact, cite the excerpt's time in square brackets exactly as written, like [12:30]. \
            \(replyArabic ? "Answer in Arabic." : "Answer in English.") \(where_)
            """
            let prompt = (hist.isEmpty ? "" : "Earlier in this conversation:\n\(hist)\n\n") +
                "Transcript excerpts:\n\(parts.joined(separator: "\n"))\n\nQuestion: \(q)"
            status("Thinking…")
            do { return try await AskLLM.generate(instructions: instructions, prompt: prompt, onText: onText) }
            catch AskError.context { budget /= 2; continue }
        }
        throw AskError.context
    }

    /// Map-reduce over the whole episode: a short note per section, then one summary.
    private func summarize(points: Bool, translateSource: Bool, status: @escaping @MainActor (String?) -> Void,
                           onText: @escaping @MainActor (String) -> Void) async throws -> String {
        let ps = index.passages
        let per = max(budget, 2400)
        var sections: [[AskPassage]] = []
        var cur: [AskPassage] = [], n = 0
        for p in ps { if n + p.text.count > per, !cur.isEmpty { sections.append(cur); cur = []; n = 0 }; cur.append(p); n += p.text.count }
        if !cur.isEmpty { sections.append(cur) }
        // Very long episodes: keep up to 8 sections, each trimmed to its strongest passages.
        if sections.count > 8 {
            let all = ps; sections = []
            let keys = index.keyPoints(24)
            for k in 0..<8 {
                let lo = k * all.count / 8, hi = (k + 1) * all.count / 8
                let pick = keys.filter { $0.index >= lo && $0.index < hi }
                sections.append(pick.isEmpty ? Array(all[lo..<min(hi, lo + 3)]) : pick)
            }
        }
        var notes: [String] = []
        if sections.count == 1 {
            var parts: [String] = []
            for p in sections[0] { parts.append(await excerpt(p, translateSource: translateSource)) }
            notes = parts
        } else {
            for (i, sec) in sections.enumerated() {
                status("Reading part \(i + 1) of \(sections.count)…")
                var parts: [String] = []
                for p in sec { parts.append(await excerpt(p, translateSource: translateSource)) }
                let first = sec.first.map { index.timed && $0.start >= 0 ? "[\(fmtTime($0.start))]" : "" } ?? ""
                let note = try await AskLLM.generate(
                    instructions: "Summarize this part of a podcast transcript in 2 short sentences of plain English. Start with the time stamp \(first) if one is given.",
                    prompt: parts.joined(separator: "\n"), onText: { _ in })
                notes.append(note)
            }
        }
        status("Writing…")
        let ask = points
            ? "List the 5 to 7 key points of the episode as short bullet lines starting with \"• \". Put the time in square brackets like [12:30] at the start of a line when the notes give one."
            : "Write a summary of the whole episode in one short paragraph (4 to 6 sentences), then a line \"Topics:\" with 3 to 6 topics. Keep time stamps like [12:30] where useful."
        return try await AskLLM.generate(
            instructions: "You summarize the podcast episode \"\(title)\" from notes taken while listening. Use only the notes. Answer in English.",
            prompt: "Notes:\n\(notes.joined(separator: "\n"))\n\n\(ask)", onText: onText)
    }

    /// No on-device model: the closest moments in the transcript, with times to tap.
    func fallback(_ question: String, kind: Kind, arabic: Bool) -> String {
        func line(_ p: AskPassage) -> String {
            let short = p.text.count > 260 ? String(p.text.prefix(260)) + "…" : p.text
            return (index.timed && p.start >= 0 ? "[\(fmtTime(p.start))] " : "• ") + short
        }
        switch kind {
        case .summary, .keyPoints:
            let pts = index.keyPoints(kind == .summary ? 5 : 7)
            if pts.isEmpty { return arabic ? "مفيش نص للحلقة لسه." : "There's no transcript text yet." }
            let head = arabic ? "أهم اللحظات في الحلقة (مختارة من النص نفسه):" : "Key moments, picked from the transcript itself:"
            return head + "\n" + pts.map(line).joined(separator: "\n")
        case .question:
            let hits = index.search(question, limit: 4)
            if hits.isEmpty { return arabic ? "ملقيتش الكلام ده في نص الحلقة. جرّب كلمة تانية." : "I couldn't find that in the transcript. Try another word." }
            let head = arabic ? "أقرب المواضع في النص:" : "Closest moments in the transcript:"
            return head + "\n" + hits.map { line($0.0) }.joined(separator: "\n")
        }
    }
}
