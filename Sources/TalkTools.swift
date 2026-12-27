import SwiftUI
import NaturalLanguage

// MARK: - O. Talk summaries (on-device, extractive)

/// Builds an "auto summary" of long speech: sentences from the timed words, scored by TF-IDF of their
/// content words (NaturalLanguage lemmas), the best 5–8 kept in time order; and chapters where the
/// vocabulary shifts between neighbouring blocks (TextTiling-style) or at long pauses.
enum TalkSummarizer {
    struct Sentence { let start: Double; let end: Double; let text: String }

    static func sentences(_ t: Track) -> [Sentence] {
        let words = t.words ?? []
        if words.isEmpty { return t.transcript.map { Sentence(start: $0.start, end: $0.start + $0.duration, text: $0.text) } }
        var out: [Sentence] = []
        var cur: [TranscriptSegment] = []
        func flush() {
            guard let f = cur.first, let l = cur.last else { return }
            out.append(Sentence(start: f.start, end: l.start + l.duration, text: cur.map(\.text).joined(separator: " ")))
            cur = []
        }
        for w in words {
            if let l = cur.last, w.start - (l.start + l.duration) > 1.6, cur.count >= 4 { flush() }
            cur.append(w)
            if let c = w.text.last, ".?!؟".contains(c), cur.count >= 4 { flush() }
            if cur.count >= 40 { flush() }
        }
        flush()
        return out
    }

    /// Content-word lemmas of a sentence (nouns, verbs, adjectives; stop words dropped).
    static func terms(_ s: String) -> [String] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = s
        var out: [String] = []
        let keep: Set<NLTag> = [.noun, .verb, .adjective, .otherWord]
        tagger.enumerateTags(in: s.startIndex..<s.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            let raw = String(s[range]).lowercased()
            guard raw.count > 2, !Wiktionary.stop.contains(raw) else { return true }
            if let tag, !keep.contains(tag) { return true }
            let lemma = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue.lowercased()
            out.append(lemma ?? raw)
            return true
        }
        return out
    }

    static func summarize(_ t: Track) -> TalkSummary? {
        let ss = sentences(t).filter { $0.text.split(separator: " ").count >= 5 }
        guard ss.count >= 6 else { return nil }
        let docs = ss.map { terms($0.text) }
        var df: [String: Int] = [:]
        for d in docs { for w in Set(d) { df[w, default: 0] += 1 } }
        let n = Double(ss.count)
        func idf(_ w: String) -> Double { log(n / Double(1 + (df[w] ?? 0))) + 1 }
        // global term weight: frequency across the whole talk × idf
        var tf: [String: Int] = [:]
        for d in docs { for w in d { tf[w, default: 0] += 1 } }
        let scores: [Double] = docs.map { d in
            guard !d.isEmpty else { return 0 }
            let s = Set(d).reduce(0.0) { $0 + log(1 + Double(tf[$1] ?? 0)) * idf($1) }
            return s / pow(Double(d.count), 0.5)
        }
        let k = min(8, max(5, ss.count / 12))
        let top = scores.enumerated().sorted { $0.element > $1.element }.prefix(k).map(\.offset).sorted()
        let points = top.map { TimedText(start: ss[$0].start, text: ss[$0].text) }
        return TalkSummary(points: points, chapters: chapters(ss, docs, idf: idf), transcriptLines: t.transcript.count, createdAt: Date())
    }

    static func chapters(_ ss: [Sentence], _ docs: [[String]], idf: (String) -> Double) -> [TimedText] {
        let block = 5
        guard ss.count >= block * 3 else { return [TimedText(start: ss.first?.start ?? 0, text: title(docs, idf: idf))] }
        func vec(_ r: Range<Int>) -> [String: Double] {
            var v: [String: Double] = [:]
            for i in r { for w in docs[i] { v[w, default: 0] += idf(w) } }
            return v
        }
        func cos(_ a: [String: Double], _ b: [String: Double]) -> Double {
            let dot = a.reduce(0.0) { $0 + $1.value * (b[$1.key] ?? 0) }
            let na = sqrt(a.values.reduce(0) { $0 + $1 * $1 }), nb = sqrt(b.values.reduce(0) { $0 + $1 * $1 })
            return na > 0 && nb > 0 ? dot / (na * nb) : 0
        }
        var gaps: [(Int, Double)] = []
        for i in block..<(ss.count - block) {
            var sim = cos(vec((i - block)..<i), vec(i..<(i + block)))
            if ss[i].start - ss[i - 1].end > 4 { sim -= 0.25 }          // long pause: likely a new part
            gaps.append((i, sim))
        }
        let mean = gaps.map(\.1).reduce(0, +) / Double(max(gaps.count, 1))
        let sd = sqrt(gaps.map { ($0.1 - mean) * ($0.1 - mean) }.reduce(0, +) / Double(max(gaps.count, 1)))
        var bounds: [Int] = [0]
        let minGap = 120.0           // chapters at least 2 minutes long
        for (j, g) in gaps.enumerated() {
            let isMin = (j == 0 || g.1 <= gaps[j - 1].1) && (j == gaps.count - 1 || g.1 <= gaps[j + 1].1)
            if isMin, g.1 < mean - 0.5 * sd, ss[g.0].start - ss[bounds.last!].start >= minGap { bounds.append(g.0) }
        }
        if bounds.count > 12 { bounds = Array(bounds.prefix(12)) }
        return bounds.enumerated().map { idx, b in
            let end = idx + 1 < bounds.count ? bounds[idx + 1] : ss.count
            return TimedText(start: ss[b].start, text: title(Array(docs[b..<end]), idf: idf))
        }
    }

    static func title(_ docs: [[String]], idf: (String) -> Double) -> String {
        var c: [String: Double] = [:]
        for d in docs { for w in d { c[w, default: 0] += idf(w) } }
        let words = c.sorted { $0.value > $1.value }.prefix(3).map { $0.key.prefix(1).uppercased() + $0.key.dropFirst() }
        return words.isEmpty ? "Part" : words.joined(separator: " · ")
    }
}

// MARK: - P. Bible verse spotting

struct VerseRef: Identifiable, Hashable {
    var id: String { "\(time)-\(reference)" }
    let reference: String       // normalised English, e.g. "John 3:16"
    let heard: String           // as written in the transcript
    let time: Double
    var url: URL? {
        var c = URLComponents(string: "https://www.bible.com/search/bible")
        c?.queryItems = [URLQueryItem(name: "q", value: reference)]
        return c?.url
    }
}

enum VerseSpotter {
    static let english: [String: String] = {
        let books = ["Genesis", "Exodus", "Leviticus", "Numbers", "Deuteronomy", "Joshua", "Judges", "Ruth", "Samuel", "Kings", "Chronicles",
            "Ezra", "Nehemiah", "Esther", "Job", "Psalms", "Psalm", "Proverbs", "Ecclesiastes", "Song of Songs", "Song of Solomon", "Isaiah",
            "Jeremiah", "Lamentations", "Ezekiel", "Daniel", "Hosea", "Joel", "Amos", "Obadiah", "Jonah", "Micah", "Nahum", "Habakkuk",
            "Zephaniah", "Haggai", "Zechariah", "Malachi", "Matthew", "Mark", "Luke", "John", "Acts", "Romans", "Corinthians", "Galatians",
            "Ephesians", "Philippians", "Colossians", "Thessalonians", "Timothy", "Titus", "Philemon", "Hebrews", "James", "Peter", "Jude",
            "Revelation", "Revelations"]
        var d: [String: String] = [:]
        for b in books { d[b.lowercased()] = b == "Psalm" ? "Psalms" : (b == "Revelations" ? "Revelation" : b) }
        return d
    }()

    /// Arabic (Van Dyck / Coptic usage) book names → English.
    static let arabic: [(String, String)] = [
        ("التكوين", "Genesis"), ("تكوين", "Genesis"), ("الخروج", "Exodus"), ("خروج", "Exodus"), ("اللاويين", "Leviticus"), ("لاويين", "Leviticus"),
        ("العدد", "Numbers"), ("التثنية", "Deuteronomy"), ("تثنية", "Deuteronomy"), ("يشوع", "Joshua"), ("القضاة", "Judges"), ("قضاة", "Judges"),
        ("راعوث", "Ruth"), ("صموئيل الأول", "1 Samuel"), ("صموئيل الثاني", "2 Samuel"), ("صموئيل", "Samuel"),
        ("الملوك الأول", "1 Kings"), ("الملوك الثاني", "2 Kings"), ("أخبار الأيام الأول", "1 Chronicles"), ("أخبار الأيام الثاني", "2 Chronicles"),
        ("عزرا", "Ezra"), ("نحميا", "Nehemiah"), ("أستير", "Esther"), ("استير", "Esther"), ("أيوب", "Job"), ("ايوب", "Job"),
        ("المزامير", "Psalms"), ("مزامير", "Psalms"), ("المزمور", "Psalms"), ("مزمور", "Psalms"), ("الأمثال", "Proverbs"), ("امثال", "Proverbs"), ("أمثال", "Proverbs"),
        ("الجامعة", "Ecclesiastes"), ("نشيد الأنشاد", "Song of Songs"), ("إشعياء", "Isaiah"), ("اشعياء", "Isaiah"), ("أشعياء", "Isaiah"),
        ("إرميا", "Jeremiah"), ("ارميا", "Jeremiah"), ("مراثي إرميا", "Lamentations"), ("حزقيال", "Ezekiel"), ("دانيال", "Daniel"),
        ("هوشع", "Hosea"), ("يوئيل", "Joel"), ("عاموس", "Amos"), ("عوبديا", "Obadiah"), ("يونان", "Jonah"), ("ميخا", "Micah"),
        ("ناحوم", "Nahum"), ("حبقوق", "Habakkuk"), ("صفنيا", "Zephaniah"), ("حجي", "Haggai"), ("زكريا", "Zechariah"), ("ملاخي", "Malachi"),
        ("متى", "Matthew"), ("مرقس", "Mark"), ("لوقا", "Luke"), ("يوحنا الأولى", "1 John"), ("يوحنا الثانية", "2 John"), ("يوحنا الثالثة", "3 John"),
        ("يوحنا", "John"), ("أعمال الرسل", "Acts"), ("أعمال", "Acts"), ("اعمال", "Acts"), ("رومية", "Romans"),
        ("كورنثوس الأولى", "1 Corinthians"), ("كورنثوس الثانية", "2 Corinthians"), ("كورنثوس", "Corinthians"), ("غلاطية", "Galatians"),
        ("أفسس", "Ephesians"), ("افسس", "Ephesians"), ("فيلبي", "Philippians"), ("كولوسي", "Colossians"),
        ("تسالونيكي الأولى", "1 Thessalonians"), ("تسالونيكي الثانية", "2 Thessalonians"), ("تيموثاوس الأولى", "1 Timothy"),
        ("تيموثاوس الثانية", "2 Timothy"), ("تيطس", "Titus"), ("فليمون", "Philemon"), ("العبرانيين", "Hebrews"), ("عبرانيين", "Hebrews"),
        ("يعقوب", "James"), ("بطرس الأولى", "1 Peter"), ("بطرس الثانية", "2 Peter"), ("يهوذا", "Jude"), ("الرؤيا", "Revelation"), ("رؤيا", "Revelation")
    ]

    static func westernDigits(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch.value {
            case 0x0660...0x0669: out.unicodeScalars.append(UnicodeScalar(ch.value - 0x0660 + 48)!)
            case 0x06F0...0x06F9: out.unicodeScalars.append(UnicodeScalar(ch.value - 0x06F0 + 48)!)
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    static let ordinals: [String: String] = ["first": "1", "1st": "1", "second": "2", "2nd": "2", "third": "3", "3rd": "3", "1": "1", "2": "2", "3": "3", "i": "1", "ii": "2", "iii": "3"]

    static func find(in t: Track) -> [VerseRef] {
        var out: [VerseRef] = []
        var seen = Set<String>()
        let names = english.keys.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        // English: "[1|First] John 3:16[-18]" or "John chapter 3 verse 16" or "Psalm 23"
        let en = try? NSRegularExpression(pattern: "(?i)\\b(?:(first|second|third|1st|2nd|3rd|[123]|iii|ii|i)\\s+)?(\(names))\\s+(?:chapter\\s+)?(\\d{1,3})(?:\\s*[:.]\\s*|\\s*,?\\s*verses?\\s+)?(\\d{1,3})?(?:\\s*(?:-|to|through|–)\\s*(\\d{1,3}))?")
        let arNames = arabic.map { NSRegularExpression.escapedPattern(for: $0.0) }.joined(separator: "|")
        // Arabic: "يوحنا ٣: ١٦" / "يوحنا 3 : 16" / "إنجيل يوحنا الإصحاح 3 العدد 16" / "مزمور ٢٣"
        let ar = try? NSRegularExpression(pattern: "(\(arNames))\\s*(?:الإصحاح|الاصحاح|إصحاح|اصحاح|أصحاح)?\\s*(\\d{1,3})(?:\\s*[:：.]\\s*|\\s*(?:العدد|عدد|آية|الآية)\\s*)?(\\d{1,3})?(?:\\s*[-–]\\s*(\\d{1,3}))?")
        for seg in t.transcript {
            let text = westernDigits(seg.text)
            let ns = text as NSString
            func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
                let r = m.range(at: i); return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            for m in en?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
                guard let bookRaw = group(m, 2), let book = english[bookRaw.lowercased()], let chap = group(m, 3) else { continue }
                let verse = group(m, 4)
                // names that are also first names need chapter:verse to count
                if verse == nil && book != "Psalms" { continue }
                var ref = book
                if let o = group(m, 1), let n = ordinals[o.lowercased()] { ref = n + " " + book }
                ref += " " + chap + (verse.map { ":" + $0 } ?? "") + (group(m, 5).map { "-" + $0 } ?? "")
                if seen.insert(ref).inserted { out.append(VerseRef(reference: ref, heard: ns.substring(with: m.range), time: seg.start)) }
            }
            for m in ar?.matches(in: text, range: NSRange(location: 0, length: ns.length)) ?? [] {
                guard let b = group(m, 1), let book = arabic.first(where: { $0.0 == b })?.1, let chap = group(m, 2) else { continue }
                let verse = group(m, 3)
                if verse == nil && book != "Psalms" { continue }
                let ref = book + " " + chap + (verse.map { ":" + $0 } ?? "") + (group(m, 4).map { "-" + $0 } ?? "")
                if seen.insert(ref).inserted { out.append(VerseRef(reference: ref, heard: ns.substring(with: m.range), time: seg.start)) }
            }
        }
        return out
    }
}

// MARK: - Talk tools screen: summary, chapters, verses

struct TalkToolsSheet: View {
    let trackID: String
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var working = false
    @State private var verse: VerseRef?

    var body: some View {
        NavigationStack {
            if let t = library.track(trackID) {
                let verses = VerseSpotter.find(in: t)
                List {
                    if t.transcript.isEmpty {
                        Text("This needs a transcript first. Transcribe it from the ••• menu.").foregroundStyle(.secondary)
                    }
                    if let s = t.summary {
                        Section {
                            ForEach(s.points) { p in
                                Button { jump(t, p.start) } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(fmtTime(p.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                                        Text(p.text).font(.subheadline)
                                    }
                                }
                            }
                        } header: { Label("Key points · auto summary", systemImage: "list.bullet.rectangle") } footer: {
                            Text("Picked on your iPhone from the transcript's own sentences (word-frequency / TF-IDF scoring). It can miss context; tap a point to hear it.")
                        }
                        Section {
                            ForEach(s.chapters) { c in
                                Button { jump(t, c.start) } label: {
                                    HStack(spacing: 10) {
                                        Text(fmtTime(c.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                                        Text(c.text).font(.subheadline.weight(.semibold))
                                    }
                                }
                            }
                        } header: { Label("Auto chapters", systemImage: "list.number") }
                    } else if !t.transcript.isEmpty {
                        Section {
                            Button {
                                working = true
                                let id = t.id
                                Task {
                                    let s = await Task.detached(priority: .userInitiated) { TalkSummarizer.summarize(t) }.value
                                    if let s { Library.shared.update(id) { $0.summary = s }; Library.shared.save() }
                                    working = false
                                }
                            } label: {
                                HStack { if working { ProgressView() }; Label("Make Auto Summary & Chapters", systemImage: "text.redaction") }
                            }
                            .disabled(working)
                        } footer: { Text("Needs a few minutes of speech. Runs on your iPhone.") }
                    }
                    Section {
                        if verses.isEmpty { Text("No Bible references heard yet.").foregroundStyle(.secondary) }
                        ForEach(verses) { v in
                            Button { verse = v } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(v.reference).font(.headline)
                                        Text("“\(v.heard)” · \(fmtTime(v.time))").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "book").foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: { Label("Verses", systemImage: "book.closed") }
                    if t.summary != nil {
                        Section { Button(role: .destructive) { library.update(t.id) { $0.summary = nil } } label: { Label("Remove Summary", systemImage: "trash") } }
                    }
                }
                .navigationTitle("Summary & Verses")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .confirmationDialog(verse?.reference ?? "", isPresented: Binding(get: { verse != nil }, set: { if !$0 { verse = nil } }), titleVisibility: .visible) {
                    if let v = verse {
                        Button("Read on bible.com") { if let u = v.url { openURL(u) } }
                        Button("Play from \(fmtTime(v.time))") { jump(t, v.time) }
                        Button("Copy Reference") { UIPasteboard.general.string = v.reference }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    func jump(_ t: Track, _ s: Double) {
        let lyricT = t.captionSource == "lyrics" ? t.sync.toAudio(s) : s
        if player.current?.id == t.id { player.seek(lyricT) } else { player.play(t, in: [t], startAt: lyricT) }
    }
}
