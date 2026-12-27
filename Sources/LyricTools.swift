import SwiftUI
import UIKit

// MARK: - Presenting the system share sheet from anywhere (also from inside sheets)

@MainActor
func topViewController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
}

@MainActor
func presentShare(_ items: [Any]) {
    guard let top = topViewController() else { return }
    let av = UIActivityViewController(activityItems: items, applicationActivities: nil)
    av.popoverPresentationController?.sourceView = top.view
    av.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
    top.present(av, animated: true)
}

/// Things a lyric line's long-press menu opens (kept here so the line views stay small).
@MainActor
final class LyricActions: ObservableObject {
    static let shared = LyricActions()
    struct LineRef: Identifiable { let id = UUID(); let trackID: String; let index: Int; let text: String; let start: Double }
    @Published var meaning: LineRef?

    func shareLine(trackID: String, text: String) {
        guard let t = Library.shared.track(trackID) else { return }
        let card = ShareCard(track: t, line: text, cover: Artwork.shared.image(for: t))
        let r = ImageRenderer(content: card)
        r.scale = 3
        guard let img = r.uiImage else { presentShare([text]); return }
        presentShare([img, "“\(text)” — \(t.title), \(t.displayArtist)"])
    }
}

// MARK: - B. Lyric share card

struct ShareCard: View {
    let track: Track
    let line: String
    let cover: UIImage?
    var body: some View {
        let rtl = Franco.containsArabic(line)
        ZStack {
            Color.black
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill().frame(width: 360, height: 450).clipped()
                    .blur(radius: 28).opacity(0.75)
            }
            LinearGradient(colors: [.black.opacity(0.15), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            VStack(alignment: rtl ? .trailing : .leading, spacing: 18) {
                HStack(spacing: 10) {
                    if let cover { Image(uiImage: cover).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6)) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        Text(track.displayArtist).font(.system(size: 13, weight: .medium)).opacity(0.75).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .environment(\.layoutDirection, .leftToRight)
                Spacer(minLength: 0)
                Text(line)
                    .font(.system(size: line.count > 90 ? 24 : 32, weight: .heavy))
                    .multilineTextAlignment(rtl ? .trailing : .leading)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    Image(systemName: "waveform").font(.system(size: 12, weight: .bold))
                    Text("Melodia").font(.system(size: 12, weight: .bold))
                }
                .opacity(0.7)
            }
            .foregroundStyle(.white)
            .padding(26)
        }
        .frame(width: 360, height: 450)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - T. Line meaning: translation + Franco + dictionary definitions (not AI interpretation)

struct Wiktionary {
    struct Sense: Identifiable { let id = UUID(); let partOfSpeech: String; let definitions: [String] }

    static func define(_ word: String) async -> [Sense] {
        let w = word.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        guard w.count >= 2, let enc = w.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://en.wiktionary.org/api/rest_v1/page/definition/\(enc)") else { return [] }
        var req = URLRequest(url: url)
        req.setValue(SongInfoService.userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 10
        guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let en = obj["en"] as? [[String: Any]] else { return [] }
        return en.prefix(3).compactMap { e in
            let defs = (e["definitions"] as? [[String: Any]] ?? []).compactMap { ($0["definition"] as? String).map(stripHTML) }
                .filter { !$0.isEmpty }.prefix(2)
            guard !defs.isEmpty else { return nil }
            return Sense(partOfSpeech: e["partOfSpeech"] as? String ?? "", definitions: Array(defs))
        }
    }

    static func stripHTML(_ s: String) -> String {
        s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static let stop: Set<String> = ["the", "and", "you", "your", "for", "but", "with", "that", "this", "are", "was", "were", "have", "has",
        "had", "not", "all", "can", "she", "her", "him", "his", "they", "them", "our", "out", "its", "it's", "i'm", "don't", "from",
        "what", "when", "who", "how", "will", "just", "into", "than", "then", "there", "their", "been", "one", "let", "yeah", "ooh", "oh"]
}

struct LineMeaningSheet: View {
    let ref: LyricActions.LineRef
    @Environment(\.dismiss) private var dismiss
    @State private var translation: String?
    @State private var translating = true
    struct WordDef: Identifiable { let id: String; let senses: [Wiktionary.Sense] }
    @State private var words: [WordDef] = []
    @State private var loadingWords = false

    var isArabic: Bool { Franco.containsArabic(ref.text) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(ref.text).font(.title3.weight(.bold))
                        .multilineTextAlignment(isArabic ? .trailing : .leading)
                        .frame(maxWidth: .infinity, alignment: isArabic ? .trailing : .leading)
                        .textSelection(.enabled)
                }
                Section(isArabic ? "English translation" : "Arabic translation") {
                    if translating { HStack { ProgressView(); Text("Translating on your iPhone…").foregroundStyle(.secondary) } }
                    else if let tr = translation, !tr.isEmpty {
                        Text(tr).font(.body.weight(.semibold)).textSelection(.enabled)
                            .multilineTextAlignment(isArabic ? .leading : .trailing)
                            .frame(maxWidth: .infinity, alignment: isArabic ? .leading : .trailing)
                    } else { Text("Couldn't translate (the one-time ML Kit model download needs internet).").foregroundStyle(.secondary) }
                }
                Section("Franco (Latin letters)") {
                    let src = isArabic ? ref.text : (translation ?? "")
                    if Franco.containsArabic(src) { Text(Franco.transliterate(src)).textSelection(.enabled) }
                    else { Text("—").foregroundStyle(.tertiary) }
                }
                if !isArabic {
                    Section {
                        if loadingWords && words.isEmpty { HStack { ProgressView(); Text("Looking up words…").foregroundStyle(.secondary) } }
                        ForEach(words) { w in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(w.id).font(.headline)
                                ForEach(w.senses) { s in
                                    Text(s.partOfSpeech).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    ForEach(s.definitions, id: \.self) { d in Text("• " + d).font(.subheadline) }
                                }
                            }
                        }
                        if !loadingWords && words.isEmpty { Text("No dictionary entries found.").foregroundStyle(.secondary) }
                    } header: { Text("Word definitions (Wiktionary)") }
                }
                Section {
                    Text("This is a machine translation plus dictionary definitions of the words, not an interpretation of what the song means.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Meaning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
        .preferredColorScheme(.dark)
    }

    @MainActor func load() async {
        // saved translation first
        if let t = Library.shared.track(ref.trackID) {
            let saved = isArabic ? t.translationEN : t.translation
            if let s = saved, ref.index < s.count, !s[ref.index].isEmpty { translation = s[ref.index] }
        }
        if translation == nil {
            let lang = String((Library.shared.track(ref.trackID)?.transcriptLanguage ?? "en").prefix(2))
            translation = await Translator.translateText(ref.text, from: isArabic ? "ar" : (lang == "ar" ? "en" : lang), to: isArabic ? "en" : "ar")
        }
        translating = false
        guard !isArabic else { return }
        loadingWords = true
        var seen = Set<String>()
        let candidates = ref.text.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
            .map { $0.lowercased() }.filter { $0.count >= 3 && !Wiktionary.stop.contains($0) && seen.insert($0).inserted }
        for w in candidates.prefix(8) {
            let senses = await Wiktionary.define(w)
            if !senses.isEmpty { words.append(WordDef(id: w, senses: senses)) }
        }
        loadingWords = false
    }
}
