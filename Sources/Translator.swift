import Foundation
import MLKitTranslate
import MLKitCommon

/// Translates lyrics / transcripts into Arabic line by line, and keeps the result with the song so it's only done once.
/// Primary: Google ML Kit on-device translation (free, unlimited, offline after a one-time ~30 MB model download).
/// Fallback: the free MyMemory web service, used only if ML Kit fails.
@MainActor
final class Translator: ObservableObject {
    static let shared = Translator()
    @Published private(set) var working = Set<String>()
    @Published var error: String?
    /// Short progress text while working (e.g. the one-time model download).
    @Published var status: String?

    /// Optional: an email given to MyMemory raises its free daily limit from about 5,000 to 50,000 characters.
    static var email: String {
        get { UserDefaults.standard.string(forKey: "translateEmail") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "translateEmail") }
    }

    func translate(_ id: String) {
        guard !working.contains(id), let t = Library.shared.track(id), !t.transcript.isEmpty else { return }
        if t.isRTL { error = "These lyrics are already in Arabic."; return }
        working.insert(id)
        error = nil
        let lines = t.transcript.map(\.text)
        let source = String((t.transcriptLanguage ?? "en").prefix(2))
        var out = t.translation ?? []
        if out.count != lines.count { out = [String](repeating: "", count: lines.count) }
        Task {
            defer { working.remove(id); status = nil }
            // 1) on-device ML Kit
            if let done = await Self.translateOnDevice(lines, existing: out, source: source, id: id, onStatus: { self.status = $0 }) {
                out = done
                Library.shared.update(id) { $0.translation = out }
                Library.shared.save()
                return
            }
            status = nil
            // 2) fallback: MyMemory. Only lines still missing; group them into requests of up to ~450 characters
            let todo = lines.indices.filter { out[$0].isEmpty && !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }
            var batches: [[Int]] = [], cur: [Int] = [], len = 0
            for i in todo {
                if len + lines[i].count + 1 > 450, !cur.isEmpty { batches.append(cur); cur = []; len = 0 }
                cur.append(i); len += lines[i].count + 1
            }
            if !cur.isEmpty { batches.append(cur) }
            var failures = 0
            for batch in batches {
                let joined = batch.map { lines[$0] }.joined(separator: "\n")
                var parts: [String]? = nil
                if let r = await Self.fetchRetrying(joined, from: source) {
                    let split = r.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    if split.count == batch.count { parts = split }
                }
                if parts == nil {
                    // the service merged lines: do this group one line at a time
                    var single: [String] = []
                    for i in batch { single.append(await Self.fetchRetrying(lines[i], from: source) ?? "") }
                    parts = single
                }
                for (k, i) in batch.enumerated() {
                    let v = parts![k]
                    if v.isEmpty { failures += 1 } else { out[i] = v }
                }
                Library.shared.update(id) { $0.translation = out }     // lines appear as they arrive
                if failures >= 3 && failures == batch.count { break }    // service is refusing: stop and explain
            }
            Library.shared.save()
            if failures > 0 {
                error = out.allSatisfy({ $0.isEmpty })
                    ? "Translation isn't responding right now. The free daily limit may be used up; adding an email in Settings › Translation raises it."
                    : "Some lines couldn't be translated. Tap translate again later to fill them in."
            }
        }
    }

    /// ML Kit source language for a stored language code ("en-US" -> .english); English when unknown.
    nonisolated static func mlLanguage(_ code: String) -> TranslateLanguage {
        let c = TranslateLanguage(rawValue: String(code.lowercased().prefix(2)))
        return (TranslateLanguage.allLanguages().contains(c) && c != .arabic) ? c : .english
    }

    /// Translates every missing line on the device. Returns the filled array, or nil if ML Kit failed (caller falls back).
    static func translateOnDevice(_ lines: [String], existing: [String], source: String, id: String,
                                  onStatus: @escaping (String?) -> Void) async -> [String]? {
        let src = mlLanguage(source)
        let translator = MLKitTranslate.Translator.translator(options: TranslatorOptions(sourceLanguage: src, targetLanguage: .arabic))
        let needed = Set([src, TranslateLanguage.arabic].filter { $0 != .english }.map { TranslateRemoteModel.translateRemoteModel(language: $0) })
        if !needed.isSubset(of: ModelManager.modelManager().downloadedTranslateModels) {
            onStatus("Downloading translator (one time, ~30 MB)…")
        }
        let conditions = ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: true)
        let ok: Bool = await withCheckedContinuation { c in
            translator.downloadModelIfNeeded(with: conditions) { err in c.resume(returning: err == nil) }
        }
        guard ok else { return nil }
        onStatus("Translating…")
        var out = existing
        var memo: [String: String] = [:]
        var failures = 0
        for i in lines.indices where out[i].isEmpty {
            let text = lines[i].trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            if let m = memo[text] { out[i] = m; continue }
            let r: String? = await withCheckedContinuation { c in
                translator.translate(text) { res, err in c.resume(returning: err == nil ? res : nil) }
            }
            if let r, !r.isEmpty { out[i] = r; memo[text] = r } else { failures += 1; if failures >= 3 && out.allSatisfy({ $0.isEmpty }) { return nil } }
            if i % 4 == 0 { let snap = out; Library.shared.update(id) { $0.translation = snap } }   // lines appear as they arrive
        }
        return failures > 0 && out.allSatisfy({ $0.isEmpty }) ? nil : out
    }

    nonisolated static func fetchRetrying(_ text: String, from: String) async -> String? {
        for attempt in 0..<2 {
            if let r = await fetch(text, from: from) { return r }
            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_200_000_000)
        }
        return nil
    }

    nonisolated static func fetch(_ text: String, from: String) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return "" }
        guard var c = URLComponents(string: "https://api.mymemory.translated.net/get") else { return nil }
        var items = [URLQueryItem(name: "q", value: String(clean.prefix(490))),
                     URLQueryItem(name: "langpair", value: "\(from)|ar")]
        let mail = await MainActor.run { Translator.email }
        if !mail.isEmpty { items.append(URLQueryItem(name: "de", value: mail)) }
        c.queryItems = items
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              "\(obj["responseStatus"] ?? "")" == "200",
              let txt = (obj["responseData"] as? [String: Any])?["translatedText"] as? String,
              !txt.uppercased().contains("MYMEMORY WARNING") else { return nil }
        return txt
    }
}

// MARK: - v3.0: any-direction ML Kit translation (Arabic → English for Arabic lyrics, voice notes, line meanings)

extension Translator {
    /// One piece of text with ML Kit on the device. `from`/`to` are 2-letter codes ("ar", "en").
    static func translateText(_ text: String, from: String, to: String) async -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let src = TranslateLanguage(rawValue: from), dst = TranslateLanguage(rawValue: to)
        guard TranslateLanguage.allLanguages().contains(src), TranslateLanguage.allLanguages().contains(dst), src != dst else { return nil }
        let tr = MLKitTranslate.Translator.translator(options: TranslatorOptions(sourceLanguage: src, targetLanguage: dst))
        let conditions = ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: true)
        let ok: Bool = await withCheckedContinuation { c in tr.downloadModelIfNeeded(with: conditions) { c.resume(returning: $0 == nil) } }
        guard ok else { return nil }
        return await withCheckedContinuation { c in tr.translate(clean) { r, e in c.resume(returning: e == nil ? r : nil) } }
    }

    /// Translates an Arabic transcript into English line by line (saved in `Track.translationEN`).
    func translateToEnglish(_ id: String) {
        let key = id + "#en"
        guard !working.contains(key), !working.contains(id), let t = Library.shared.track(id), !t.transcript.isEmpty else { return }
        working.insert(id); working.insert(key)
        error = nil
        let lines = t.transcript.map(\.text)
        var out = t.translationEN ?? []
        if out.count != lines.count { out = [String](repeating: "", count: lines.count) }
        Task {
            defer { working.remove(id); working.remove(key); status = nil }
            status = "Translating to English…"
            var memo: [String: String] = [:], fails = 0
            for i in lines.indices where out[i].isEmpty {
                let s = lines[i].trimmingCharacters(in: .whitespaces)
                if s.isEmpty { continue }
                if let m = memo[s] { out[i] = m; continue }
                if let r = await Self.translateText(s, from: "ar", to: "en"), !r.isEmpty { out[i] = r; memo[s] = r }
                else { fails += 1; if fails >= 3 && out.allSatisfy({ $0.isEmpty }) { break } }
                if i % 4 == 0 { let snap = out; Library.shared.update(id) { $0.translationEN = snap } }
            }
            let done = out
            Library.shared.update(id) { $0.translationEN = done }
            Library.shared.save()
            if out.allSatisfy({ $0.isEmpty }) { error = "English translation needs a one-time model download. Check your connection and try again." }
        }
    }
}
