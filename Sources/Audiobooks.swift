import SwiftUI

// MARK: - Audiobooks: LibriVox (public domain) + Internet Archive LibriVox recordings and PD/CC audiobooks, English or Arabic.

struct AudiobookItem: Identifiable, Hashable {
    let id: String
    let title: String
    let author: String
    let art: String?
    let about: String
    let page: String?
    let total: String
    let license: String
    let licenseURL: String?
    let book: FreeMusic.Book?            // LibriVox
    let archive: FreeMusic.ArchiveItem?  // Internet Archive
    static func == (a: AudiobookItem, b: AudiobookItem) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

enum Audiobooks {
    private static let free = "(licenseurl:*creativecommons* OR licenseurl:*publicdomain* OR collection:librivoxaudio)"

    static func iaQuery(_ lang: String, _ search: String) -> String {
        let s = search.trimmingCharacters(in: .whitespaces)
        if lang == "ar" {
            let words = s.isEmpty ? "title:(كتاب مسموع) OR title:(كتب صوتية) OR subject:(كتاب مسموع) OR subject:(كتب صوتية) OR subject:(\"audiobook arabic\") OR (subject:(audiobook) AND language:(arabic OR ara))"
                                  : "title:(\(s)) OR subject:(\(s))"
            return "((\(words)) OR (collection:librivoxaudio AND language:(arabic OR ara)\(s.isEmpty ? "" : " AND title:(\(s))"))) AND mediatype:audio AND \(free)"
        }
        let base = "(collection:librivoxaudio OR collection:audio_bookspoetry) AND language:(english OR eng) AND mediatype:audio AND \(free)"
        return s.isEmpty ? base : "(\(base)) AND (title:(\(s)) OR creator:(\(s)))"
    }

    static func archive(_ lang: String, _ search: String) async -> [AudiobookItem] {
        var c = URLComponents(string: "https://archive.org/advancedsearch.php")!
        c.queryItems = [URLQueryItem(name: "q", value: iaQuery(lang, search))]
            + ["identifier", "title", "creator", "licenseurl", "description", "subject"].map { URLQueryItem(name: "fl[]", value: $0) }
            + [URLQueryItem(name: "rows", value: "40"), URLQueryItem(name: "output", value: "json"), URLQueryItem(name: "sort[]", value: "downloads desc")]
        guard let u = c.url, let d = await FreeMusic.get(u), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let docs = (obj["response"] as? [String: Any])?["docs"] as? [[String: Any]] else { return [] }
        func str(_ v: Any?) -> String { (v as? String) ?? ((v as? [String])?.joined(separator: ", ")) ?? "" }
        return docs.compactMap { doc in
            guard let id = doc["identifier"] as? String else { return nil }
            let title = str(doc["title"]).isEmpty ? id : str(doc["title"])
            let about = AskText.plain(str(doc["description"]))
            if ContentFilter.hides(title, str(doc["creator"]), str(doc["subject"]), String(about.prefix(400))) { return nil }
            let lic = doc["licenseurl"] as? String
            let item = FreeMusic.ArchiveItem(id: id, title: title, creator: str(doc["creator"]), licenseURL: lic ?? "https://librivox.org/pages/public-domain/")
            return AudiobookItem(id: "ia:" + id, title: title, author: str(doc["creator"]), art: "https://archive.org/services/img/\(id)",
                                 about: String(about.prefix(1200)), page: "https://archive.org/details/\(id)", total: "",
                                 license: FreeMusic.licenseName(lic) ?? "Public Domain (LibriVox recording)", licenseURL: lic ?? "https://librivox.org/pages/public-domain/",
                                 book: nil, archive: item)
        }
    }

    static func librivox(_ search: String) async -> [AudiobookItem] {
        await FreeMusic.librivox(search).map { b in
            AudiobookItem(id: "lv:" + b.id, title: b.title, author: b.author, art: b.art, about: "", page: b.page, total: b.total,
                          license: "Public Domain (LibriVox)", licenseURL: "https://librivox.org/pages/public-domain/", book: b, archive: nil)
        }
    }

    static func browse(_ lang: String, _ search: String) async -> [AudiobookItem] {
        async let ia = archive(lang, search)
        var lv: [AudiobookItem] = []
        if lang != "ar" {
            if !search.isEmpty { lv = await librivox(search) }
            else { for q in ["pride", "sherlock", "alice", "pilgrim", "bible"] { lv += await librivox(q).prefix(4) } }
        }
        var seen = Set<String>()
        return (lv + (await ia)).filter { seen.insert($0.title.lowercased()).inserted }
    }

    static func chapters(_ a: AudiobookItem) async -> [Track] {
        AudiobookResume.remember(a)
        var list: [Track]
        if let b = a.book { list = await FreeMusic.chapters(b) }
        else if let i = a.archive { list = await FreeMusic.archiveFiles(i) }
        else { list = [] }
        // Same album name for every chapter, so resume finds the book.
        return list.map { var t = $0; t.album = a.title
            if t.info?.license == nil || t.info?.license?.hasPrefix("No licence") == true { t.info?.license = a.license; t.info?.licenseURL = a.licenseURL }
            return t }
    }
}

/// Resume per book: the chapter and the second you were at (saved while it plays).
enum AudiobookResume {
    struct Spot: Codable { let index: Int; let time: Double; let title: String; let art: String?; let id: String; let date: Date }
    private static var titles: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "abTitles") ?? []) }
    static func remember(_ a: AudiobookItem) {
        var t = titles; t.insert(a.title); UserDefaults.standard.set(Array(t.suffix(300)), forKey: "abTitles")
        var meta = UserDefaults.standard.dictionary(forKey: "abMeta") as? [String: [String: String]] ?? [:]
        meta[a.title] = ["art": a.art ?? "", "id": a.id]
        UserDefaults.standard.set(meta, forKey: "abMeta")
    }
    static func isBook(_ album: String) -> Bool { titles.contains(album) }
    static func spot(_ title: String) -> Spot? {
        guard let d = UserDefaults.standard.data(forKey: "abSpot-" + title) else { return nil }
        return try? JSONDecoder().decode(Spot.self, from: d)
    }
    @MainActor static func note(_ t: Track?, time: Double, index: Int) {
        guard let t, t.rootKey == "stream", isBook(t.album), time > 5 else { return }
        let meta = (UserDefaults.standard.dictionary(forKey: "abMeta") as? [String: [String: String]])?[t.album]
        let s = Spot(index: index, time: time, title: t.album, art: meta?["art"], id: meta?["id"] ?? "", date: Date())
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: "abSpot-" + t.album) }
        var recent = UserDefaults.standard.stringArray(forKey: "abRecent") ?? []
        recent.removeAll { $0 == t.album }; recent.insert(t.album, at: 0)
        UserDefaults.standard.set(Array(recent.prefix(12)), forKey: "abRecent")
    }
    static var recent: [Spot] { (UserDefaults.standard.stringArray(forKey: "abRecent") ?? []).compactMap(spot) }
}

struct AudiobooksView: View {
    @AppStorage("abLang") private var lang = "en"
    @ObservedObject private var offline = OfflineMode.shared
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var query = ""
    @State private var searched = ""
    @State private var books: [AudiobookItem]?

    var body: some View {
        List {
            Section {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search audiobooks", text: $query).submitLabel(.search).onSubmit { searched = query.trimmingCharacters(in: .whitespaces) }
                    if !query.isEmpty { Button { query = ""; searched = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.borderless) }
                }
                Picker("Language", selection: $lang) { Text("English").tag("en"); Text("العربية").tag("ar") }.pickerStyle(.segmented)
            }
            let recent = AudiobookResume.recent
            if !recent.isEmpty {
                Section("Continue listening") {
                    ForEach(recent, id: \.title) { s in
                        NavigationLink { AudiobookView(item: nil, resumeTitle: s.title) } label: {
                            HStack(spacing: 12) {
                                RemoteArtView(url: s.art, name: s.title, size: 52, corner: 6)
                                VStack(alignment: .leading) {
                                    Text(s.title).lineLimit(2)
                                    Text("Chapter \(s.index + 1) · \(fmtTime(s.time))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            let saved = library.tracks.filter { $0.location.hasPrefix("/Free Music/LibriVox") || $0.location.hasPrefix("/PDF Audiobooks/") || ($0.rootKey == nil && AudiobookResume.isBook($0.album)) }
            if !saved.isEmpty {
                Section("Saved audiobooks") {
                    ForEach(saved) { t in DownloadRow(track: t).onTapGesture { player.play(t, in: saved) } }
                }
            }
            Section(searched.isEmpty ? (lang == "ar" ? "كتب مسموعة" : "Popular audiobooks") : "Results for “\(searched)”") {
                if offline.enabled { Text("Offline mode is on: browsing needs the internet. Saved audiobooks still play.").foregroundStyle(.secondary) }
                else if books == nil { ProgressView().frame(maxWidth: .infinity) }
                else if books!.isEmpty { Text("No audiobooks found.").foregroundStyle(.secondary) }
                ForEach(books ?? []) { b in
                    NavigationLink { AudiobookView(item: b) } label: {
                        HStack(spacing: 12) {
                            RemoteArtView(url: b.art, name: b.title, size: 60, corner: 6)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.title).lineLimit(2)
                                Text([b.author, b.total].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden).listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .task(id: "\(lang)|\(searched)|\(offline.enabled)") {
            guard !offline.enabled else { books = []; return }
            books = nil
            books = await Audiobooks.browse(lang, searched)
        }
    }
}

struct AudiobookView: View {
    let item: AudiobookItem?
    var resumeTitle: String? = nil
    @EnvironmentObject var player: Player
    @ObservedObject private var downloads = FreeDownloads.shared
    @State private var tracks: [Track]?
    @State private var resolved: AudiobookItem?

    private var book: AudiobookItem? { item ?? resolved }
    private var title: String { book?.title ?? resumeTitle ?? "" }

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Spacer(); RemoteArtView(url: book?.art ?? AudiobookResume.spot(title)?.art, name: title, size: 200, corner: 12); Spacer() }
                Text(title).font(.title2.bold()).lineLimit(3)
                if let a = book?.author, !a.isEmpty { Text(a).font(.subheadline.weight(.semibold)) }
                if let b = book { Text([b.total, b.license].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                if let about = book?.about, !about.isEmpty { Text(about).font(.footnote).foregroundStyle(.secondary).lineLimit(8) }
                let spot = AudiobookResume.spot(title)
                HStack(spacing: 12) {
                    Button { play(spot) } label: {
                        Label(spot != nil ? "Resume ch. \((spot?.index ?? 0) + 1)" : "Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    if let t = tracks, let f = t.first, FreeDownloads.canSave(f) {
                        Button { t.forEach { downloads.save($0) } } label: { Label("Download Book", systemImage: "arrow.down.circle").frame(maxWidth: .infinity) }
                            .buttonStyle(.bordered).tint(.white)
                    }
                }
                .disabled((tracks ?? []).isEmpty)
                Text("Speed (0.5×–2×) and the sleep timer are in Now Playing › •••.").font(.caption2).foregroundStyle(.secondary)
            }
            .listRowSeparator(.hidden)
            if tracks == nil { ProgressView().frame(maxWidth: .infinity) }
            else if tracks!.isEmpty { Text("No playable chapters.").foregroundStyle(.secondary) }
            ForEach(Array((tracks ?? []).enumerated()), id: \.element.id) { i, t in
                StreamRow(track: t) { player.playStream(tracks ?? [], startAt: i) }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle("Audiobook")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard tracks == nil else { return }
            var b = item
            if b == nil, let id = AudiobookResume.spot(title)?.id, !id.isEmpty {
                // Re-open a book from "Continue listening": look it up again by its id.
                if id.hasPrefix("ia:") {
                    let ia = String(id.dropFirst(3))
                    b = AudiobookItem(id: id, title: title, author: "", art: "https://archive.org/services/img/\(ia)", about: "", page: nil, total: "",
                                      license: "Public Domain / Creative Commons", licenseURL: "https://librivox.org/pages/public-domain/", book: nil,
                                      archive: FreeMusic.ArchiveItem(id: ia, title: title, creator: "", licenseURL: "https://librivox.org/pages/public-domain/"))
                } else { b = await Audiobooks.librivox(title).first { $0.id == id } }
                resolved = b
            }
            if let b { tracks = await Audiobooks.chapters(b) } else { tracks = [] }
        }
    }

    func play(_ spot: AudiobookResume.Spot?) {
        guard let t = tracks, !t.isEmpty else { return }
        let i = min(spot?.index ?? 0, t.count - 1)
        player.playStream(t, startAt: i)
        if let s = spot?.time, s > 5 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { player.seek(s) } }
    }
}
