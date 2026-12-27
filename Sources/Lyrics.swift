import ShazamKit
import AVFoundation
import Foundation

/// Real, time-synced song lyrics from LRCLIB (lrclib.net, free and open, no key).
/// Many songs have word-by-word timing; the rest have line timing, spread across the line's words.
enum Lyrics {
    struct Result { let words: [TranscriptSegment]; let lines: [TranscriptSegment]; let arabic: Bool }

    private struct Item: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let syncedLyrics: String?
        let plainLyrics: String?
        let lyricsfile: String?
    }

    /// Names first; then recognise the song by its sound (ShazamKit); the caller tries heard words later.
    static func find(for t: Track) async -> Result? {
        if let r = await find(for: t, guesses: nil) { return r }
        if let id = await SongID.identify(t) {
            await MainActor.run {
                Library.shared.update(t.id) {
                    if $0.artist.isEmpty || $0.artist.lowercased() == "unknown artist" { $0.artist = id.artist }
                    $0.album = $0.album.isEmpty ? id.album : $0.album
                }
            }
            if let r = await find(for: t, guesses: [Artwork.Guess(artist: id.artist, title: id.title, kind: "song")], strictDuration: false) { return r }
        }
        return nil
    }

    /// After speech transcription: search the heard lines on Genius (needs a free token), then fetch synced lyrics.
    static func findByHeardWords(_ t: Track) async -> Result? {
        let lines = t.transcript.map(\.text).filter { $0.split(separator: " ").count >= 4 }
        guard !lines.isEmpty else { return nil }
        let picks = Array(lines.sorted { $0.count > $1.count }.prefix(3))
        for phrase in picks {
            for hit in await Genius.search(String(phrase.prefix(90))) {
                if let r = await find(for: t, guesses: [Artwork.Guess(artist: hit.artist, title: hit.title, kind: "song")], strictDuration: false) { return r }
            }
        }
        return nil
    }

    static func find(for t: Track, guesses given: [Artwork.Guess]?, strictDuration: Bool = true) async -> Result? {
        var guesses = given ?? Artwork.guesses(for: t).filter { $0.kind == "song" }
        let cleanTitle = Artwork.clean(t.title)
        if guesses.isEmpty { guesses = [Artwork.Guess(artist: Artwork.clean(t.artist), title: cleanTitle, kind: "song")] }

        // Gather candidates from several searches: structured, title-only, and free text.
        var items: [Item] = []
        var seen = Set<String>()
        func add(_ xs: [Item]) {
            for x in xs {
                let k = "\(x.trackName ?? "")|\(x.artistName ?? "")|\(x.duration ?? 0)|\(x.syncedLyrics?.count ?? 0)"
                if seen.insert(k).inserted { items.append(x) }
            }
        }
        for g in guesses.prefix(3) {
            if !g.artist.isEmpty { add(await search(["track_name": g.title, "artist_name": g.artist])) }
            add(await search(["q": [g.artist, g.title].filter { !$0.isEmpty }.joined(separator: " ")]))
            if items.count < 5 { add(await search(["q": g.title])) }
        }

        // Score each candidate against every guess; names may be in Arabic or English script.
        struct Scored { let item: Item; let score: Double; let synced: Bool }
        var scored: [Scored] = []
        for item in items where item.instrumental != true {
            let names = splitClipTitle(item.trackName ?? "", artist: item.artistName ?? "")
            var best = 0.0
            for g in guesses {
                var ts = 0.0, ars = g.artist.isEmpty ? 0.7 : 0.0
                for n in names.titles { ts = max(ts, nameMatch(g.title, n)) }
                if !g.artist.isEmpty { for n in names.artists { ars = max(ars, nameMatch(g.artist, n)) } }
                best = max(best, ts * 0.7 + ars * 0.3)
                if ts < 0.55 { best = min(best, 0.3) }
            }
            let synced = (item.syncedLyrics?.isEmpty == false) || (item.lyricsfile?.contains("start_ms") == true)
            var score = best
            if let d = item.duration, t.duration > 0 {
                let diff = abs(d - t.duration)
                if synced && diff > (strictDuration ? 8 : 12) { score -= 0.5 }       // timings would be off
                else if diff <= 3 { score += 0.15 }
                else if diff > 30 { score -= 0.1 }
            }
            if synced { score += 0.1 }
            scored.append(Scored(item: item, score: score, synced: synced))
        }
        scored.sort { $0.score > $1.score }
        for c in scored where c.score >= 0.6 {
            if c.synced {
                if let f = c.item.lyricsfile, let r = parseLyricsFile(f, duration: t.duration), !r.words.isEmpty { return r }
                if let s = c.item.syncedLyrics, let r = parseLRC(s, duration: t.duration), !r.words.isEmpty { return r }
            }
        }
        // No timed lyrics: use plain lyrics, paced across the song.
        for c in scored where c.score >= 0.65 {
            if let p = c.item.plainLyrics, let r = pacePlain(p, duration: t.duration) { return r }
        }
        return nil
    }

    /// "Elissa - Aa Bali Habibi (Official Clip) / إليسا - ع بالي حبيبي" -> titles [Aa Bali Habibi, ع بالي حبيبي], artists [Elissa, إليسا]
    static func splitClipTitle(_ name: String, artist: String) -> (titles: [String], artists: [String]) {
        var titles: [String] = [], artists: [String] = [artist]
        for part in name.components(separatedBy: " / ") {
            let p = Artwork.clean(Library.tidyTitle(part))
            let bits = p.components(separatedBy: " - ")
            if bits.count >= 2 { artists.append(bits[0]); titles.append(bits.dropFirst().joined(separator: " - ")) }
            titles.append(p)
        }
        return (titles.filter { !$0.isEmpty }, artists.filter { !$0.isEmpty })
    }

    /// Compares names across scripts: direct similarity, or Arabic letters turned into Latin consonant skeletons.
    static func nameMatch(_ a: String, _ b: String) -> Double {
        let direct = max(Artwork.similarity(a, b), Artwork.similarity(b, a))
        let sa = skeleton(a), sb = skeleton(b)
        guard sa.count >= 2, sb.count >= 2 else { return direct }
        let skel = levenshteinRatio(sa, sb)
        return max(direct, skel * 0.95)
    }

    static func skeleton(_ s: String) -> String {
        let map: [Character: String] = [
            "ا": "", "أ": "", "إ": "", "آ": "", "ء": "", "ئ": "", "ؤ": "w", "ى": "", "ة": "",
            "ب": "b", "ت": "t", "ث": "t", "ج": "g", "ح": "h", "خ": "k", "د": "d", "ذ": "d", "ر": "r", "ز": "z",
            "س": "s", "ش": "s", "ص": "s", "ض": "d", "ط": "t", "ظ": "z", "ع": "", "غ": "g", "ف": "f", "ق": "k",
            "ك": "k", "ل": "l", "م": "m", "ن": "n", "ه": "h", "و": "w", "ي": "y"]
        var out = ""
        for ch in s.lowercased() {
            if let m = map[ch] { out += m; continue }
            switch ch {
            case "a", "e", "i", "o", "u", "'", "`", "3", "2", "7": continue     // vowels and Arabizi ain/hamza/ha
            case "j": out += "g"
            case "q", "c": out += "k"
            case "v": out += "f"
            case "p": out += "b"
            case "x": out += "ks"
            default: if ch.isLetter && ch.isASCII { out.append(ch) }
            }
        }
        // collapse doubles (Tamally -> tmly) and drop "h" after consonants (Sh, Kh, Th, Dh)
        out = out.replacingOccurrences(of: #"([sktdg])h"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "w", with: "").replacingOccurrences(of: "y", with: "")
        var res = ""
        for ch in out where res.last != ch { res.append(ch) }
        return res
    }

    static func levenshteinRatio(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        if x.isEmpty || y.isEmpty { return 0 }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }

    /// Plain (untimed) lyrics, spread across the song by line length.
    static func pacePlain(_ text: String, duration: Double) -> Result? {
        let ls = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard ls.count >= 3, duration > 30 else { return nil }
        let start = duration * 0.07, end = duration * 0.95
        let total = Double(ls.reduce(0) { $0 + $1.count + 6 })
        var t = start
        var lines: [(Double, Double, String, [TranscriptSegment]?)] = []
        for l in ls {
            let d = (end - start) * Double(l.count + 6) / total
            lines.append((t, t + d, l, nil))
            t += d
        }
        return build(lines)
    }

    private static func search(_ params: [String: String]) async -> [Item] {
        guard var c = URLComponents(string: "https://lrclib.net/api/search") else { return [] }
        c.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = c.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("AudioScribe/2.7 (personal iOS app)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items.filter { ($0.syncedLyrics?.isEmpty == false) || ($0.lyricsfile?.isEmpty == false) || ($0.plainLyrics?.isEmpty == false) }
    }

    // MARK: LRC  "[01:23.45] text"

    static func parseLRC(_ s: String, duration: Double) -> Result? {
        var timed: [(Double, String)] = []
        let rx = try! NSRegularExpression(pattern: #"\[(\d+):(\d+(?:\.\d+)?)\]"#)
        for raw in s.components(separatedBy: .newlines) {
            let ns = raw as NSString
            let ms = rx.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            guard !ms.isEmpty else { continue }
            let text = ns.substring(from: ms.last!.range.upperBound).trimmingCharacters(in: .whitespaces)
            for m in ms {
                let t = (Double(ns.substring(with: m.range(at: 1))) ?? 0) * 60 + (Double(ns.substring(with: m.range(at: 2))) ?? 0)
                timed.append((t, text))
            }
        }
        timed.sort { $0.0 < $1.0 }
        var lines: [(Double, Double, String, [TranscriptSegment]?)] = []
        for (i, l) in timed.enumerated() where !l.1.isEmpty {
            let end = i + 1 < timed.count ? timed[i + 1].0 : (duration > l.0 ? min(duration, l.0 + 8) : l.0 + 5)
            lines.append((l.0, end, l.1, nil))
        }
        return build(lines)
    }

    // MARK: lrclib "lyricsfile" (YAML with optional word timing)

    static func parseLyricsFile(_ s: String, duration: Double) -> Result? {
        var lines: [(Double, Double, String, [TranscriptSegment]?)] = []
        var lineText: String?, lineStart: Double?, lineEnd: Double?
        var words: [(String, Double)] = []
        var pendingWord: String?
        var inLines = false

        func flushLine() {
            if let t = lineText, let st = lineStart {
                var ws: [TranscriptSegment]? = nil
                let end = lineEnd ?? st + 4
                if !words.isEmpty {
                    ws = words.enumerated().map { i, w in
                        let next = i + 1 < words.count ? words[i + 1].1 : end
                        return TranscriptSegment(start: w.1, duration: max(next - w.1, 0.12),
                                                 text: w.0.trimmingCharacters(in: .whitespaces))
                    }.filter { !$0.text.isEmpty }
                }
                if !t.trimmingCharacters(in: .whitespaces).isEmpty { lines.append((st, end, t, ws)) }
            }
            lineText = nil; lineStart = nil; lineEnd = nil; words = []; pendingWord = nil
        }

        for raw in s.components(separatedBy: .newlines) {
            if raw.hasPrefix("lines:") { inLines = true; continue }
            guard inLines else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " }.count
            if raw.hasPrefix("- text:") {
                flushLine()
                lineText = value(after: "- text:", in: raw)
            } else if indent >= 2, trimmed.hasPrefix("- text:") {
                pendingWord = value(after: "- text:", in: trimmed)
            } else if trimmed.hasPrefix("start_ms:") {
                let v = (Double(trimmed.dropFirst(9).trimmingCharacters(in: .whitespaces)) ?? 0) / 1000
                if let w = pendingWord { words.append((w, v)); pendingWord = nil }
                else if indent <= 2 { lineStart = v }
            } else if trimmed.hasPrefix("end_ms:"), indent <= 2 {
                lineEnd = (Double(trimmed.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0) / 1000
            } else if !raw.hasPrefix(" ") && !raw.hasPrefix("-") && !trimmed.isEmpty {
                break   // next top-level key
            }
        }
        flushLine()
        return build(lines)
    }

    private static func value(after key: String, in line: String) -> String {
        var v = String(line.dropFirst(line.range(of: key)!.upperBound.utf16Offset(in: line))).trimmingCharacters(in: .whitespaces)
        if v.hasPrefix("'") && v.hasSuffix("'") && v.count >= 2 { v = String(v.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'") }
        else if v.hasPrefix("\"") && v.hasSuffix("\"") && v.count >= 2 {
            v = String(v.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: " ")
        }
        return v
    }

    private static func build(_ lines: [(Double, Double, String, [TranscriptSegment]?)]) -> Result? {
        guard !lines.isEmpty else { return nil }
        var allWords: [TranscriptSegment] = []
        var allLines: [TranscriptSegment] = []
        for (start, end, text, ws) in lines {
            let lineWords: [TranscriptSegment]
            if let ws, !ws.isEmpty { lineWords = ws }
            else {
                // spread the line's words over its time, weighted by word length
                let parts = text.split(separator: " ").map(String.init)
                let span = max(min(end - start, 12) - 0.2, 0.5)
                let total = Double(parts.reduce(0) { $0 + $1.count + 2 })
                var t = start
                lineWords = parts.map { p in
                    let d = span * Double(p.count + 2) / max(total, 1)
                    defer { t += d }
                    return TranscriptSegment(start: t, duration: d, text: p)
                }
            }
            allWords += lineWords
            allLines.append(TranscriptSegment(start: start, duration: max((lineWords.last.map { $0.start + $0.duration } ?? end) - start, 0.3), text: text))
        }
        let arabic = Transcriber.looksArabic(allLines.prefix(10).map(\.text).joined())
        return Result(words: allWords, lines: allLines, arabic: arabic)
    }
}


// MARK: - Recognise a song by its sound (Apple ShazamKit)


enum SongID {
    struct Found { let title: String; let artist: String; let album: String }

    static func identify(_ t: Track) async -> Found? {
        guard let resolved = await MainActor.run(body: { Library.shared.resolveURL(for: t) }) else { return nil }
        defer { resolved.1() }
        guard let url = try? await Player.cachedReadable(resolved.0, id: t.id),
              let file = try? AVAudioFile(forReading: url) else { return nil }
        // three 12-second samples: 25%, 50%, 70% through the song
        for f in [0.25, 0.5, 0.7] {
            if let sig = signature(file, at: f), let m = await match(sig) { return m }
        }
        return nil
    }

    private static func signature(_ file: AVAudioFile, at fraction: Double) -> SHSignature? {
        let inFmt = file.processingFormat
        guard let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: inFmt, to: outFmt) else { return nil }
        let frames = AVAudioFrameCount(12 * inFmt.sampleRate)
        file.framePosition = max(0, AVAudioFramePosition(Double(file.length) * fraction) - AVAudioFramePosition(frames / 2))
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inFmt, frameCapacity: frames), (try? file.read(into: inBuf, frameCount: frames)) != nil,
              inBuf.frameLength > 0,
              let outBuf = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(12 * 44100 + 4096)) else { return nil }
        var fed = false
        var err: NSError?
        conv.convert(to: outBuf, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuf
        }
        guard err == nil, outBuf.frameLength > 0 else { return nil }
        let gen = SHSignatureGenerator()
        guard (try? gen.append(outBuf, at: nil)) != nil else { return nil }
        return gen.signature()
    }

    private static func match(_ sig: SHSignature) async -> Found? {
        await withCheckedContinuation { cont in
            let d = Delegate(cont)
            let session = SHSession()
            session.delegate = d
            d.session = session
            session.match(sig)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { d.finish(nil) }   // safety timeout
        }
    }

    private final class Delegate: NSObject, SHSessionDelegate {
        var cont: CheckedContinuation<Found?, Never>?
        var session: SHSession?        // keep the session alive until it answers
        private let lock = NSLock()
        init(_ c: CheckedContinuation<Found?, Never>) { cont = c }
        func finish(_ f: Found?) {
            lock.lock(); let c = cont; cont = nil; session = nil; lock.unlock()
            c?.resume(returning: f)
        }
        func session(_ session: SHSession, didFind match: SHMatch) {
            let item = match.mediaItems.first
            if let title = item?.title, let artist = item?.artist { finish(Found(title: title, artist: artist, album: "")) }
            else { finish(nil) }
        }
        func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) { finish(nil) }
    }
}

// MARK: - Find a song from a line of its lyrics (Genius search, free personal token)

enum Genius {
    struct Hit { let title: String; let artist: String }
    static var token: String { UserDefaults.standard.string(forKey: "geniusToken")?.trimmingCharacters(in: .whitespaces) ?? "" }

    static func search(_ phrase: String) async -> [Hit] {
        let tok = token
        guard !tok.isEmpty, var c = URLComponents(string: "https://api.genius.com/search") else { return [] }
        c.queryItems = [URLQueryItem(name: "q", value: phrase)]
        guard let url = c.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 12
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = (obj["response"] as? [String: Any])?["hits"] as? [[String: Any]] else { return [] }
        return hits.prefix(3).compactMap { h in
            guard let r = h["result"] as? [String: Any], let title = r["title"] as? String,
                  let artist = (r["primary_artist"] as? [String: Any])?["name"] as? String else { return nil }
            return Hit(title: title, artist: artist)
        }
    }
}
