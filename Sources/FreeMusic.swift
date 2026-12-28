import SwiftUI

/// V. Free Music: only free and legal catalogs, no API keys.
/// Internet Archive (public-domain / Creative Commons audio collections), ccMixter (Creative Commons),
/// Radio Browser (free internet radio directory) and LibriVox (public-domain audiobooks).
/// Items stream through `Player.playStream` (AVPlayer); Archive / ccMixter / LibriVox items can be saved offline.
enum FreeMusic {
    enum Source: String, CaseIterable, Identifiable {
        case archive = "Archive", ccmixter = "ccMixter", radio = "Radio", librivox = "LibriVox"
        var id: String { rawValue }
        var full: String {
            switch self { case .archive: return "Internet Archive"; case .ccmixter: return "ccMixter"; case .radio: return "Radio Browser"; case .librivox: return "LibriVox" }
        }
    }

    static let ua = SongInfoService.userAgent

    static func get(_ url: URL) async -> Data? {
        var req = URLRequest(url: url)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    /// A stream as a Track the player understands (location = remote URL, rootKey marks it as a stream).
    static func track(id: String, title: String, artist: String, album: String, url: String, duration: Double = 0, live: Bool = false,
                      license: String?, licenseURL: String?, attribution: String?, source: Source, page: String?, art: String?) -> Track {
        var t = Track(id: "stream-\(source.rawValue)-\(id)", source: .files, title: title, artist: artist, album: album, genre: "",
                      duration: duration, location: url, rootKey: live ? "stream-live" : "stream", persistentID: nil, addedAt: Date())
        t.theme = live ? "Talks & Podcasts" : "Unsorted"
        var i = SongInfo()
        i.license = license; i.licenseURL = licenseURL; i.attribution = attribution
        i.sourceName = source.full; i.sourcePage = page; i.artworkURL = art; i.onlineChecked = true
        i.format = url.lowercased().hasSuffix(".ogg") ? "Ogg" : nil
        t.info = i
        t.transcriptState = .done   // streams are not transcribed (no local file)
        return t
    }

    static func isFreeLicence(_ name: String?, _ url: String?) -> Bool {
        let u = (url ?? "").lowercased(), n = (name ?? "").lowercased()
        return u.contains("creativecommons.org") || n.contains("public domain") || n.hasPrefix("cc ") || n.hasPrefix("cc0")
            || n.contains("creative commons") || n.contains("attribution")
    }

    static func licenseName(_ url: String?) -> String? {
        guard let u = url?.lowercased(), !u.isEmpty else { return nil }
        if u.contains("publicdomain/zero") { return "CC0 (public domain dedication)" }
        if u.contains("publicdomain") { return "Public Domain" }
        for (k, v) in [("by-nc-nd", "CC BY-NC-ND"), ("by-nc-sa", "CC BY-NC-SA"), ("by-nc", "CC BY-NC"), ("by-nd", "CC BY-ND"), ("by-sa", "CC BY-SA"), ("/by/", "CC BY")]
            where u.contains(k) { return v + " (Creative Commons)" }
        return "See licence link"
    }

    // MARK: Internet Archive
    struct ArchiveItem: Identifiable, Hashable { let id: String; let title: String; let creator: String; let licenseURL: String? }

    static func archiveSearch(_ q: String, popular: Bool = false) async -> [ArchiveItem] {
        await archiveQuery("(\(q)) AND mediatype:audio AND (collection:opensource_audio OR collection:netlabels OR collection:78rpm OR collection:etree OR collection:audio_music)", popular: popular)
    }

    /// A full advancedsearch query (any collection), most downloaded first when `popular`; junk and hidden content dropped.
    static func archiveQuery(_ query: String, popular: Bool = true) async -> [ArchiveItem] {
        var c = URLComponents(string: "https://archive.org/advancedsearch.php")!
        c.queryItems = [URLQueryItem(name: "q", value: query)] + ["identifier", "title", "creator", "licenseurl", "subject"].map { URLQueryItem(name: "fl[]", value: $0) }
            + [URLQueryItem(name: "rows", value: "40"), URLQueryItem(name: "output", value: "json")]
            + (popular ? [URLQueryItem(name: "sort[]", value: "downloads desc")] : [])
        guard let u = c.url, let d = await get(u), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let docs = (obj["response"] as? [String: Any])?["docs"] as? [[String: Any]] else { return [] }
        func str(_ v: Any?) -> String { (v as? String) ?? ((v as? [String])?.joined(separator: ", ")) ?? "" }
        return docs.compactMap { doc in
            guard let id = doc["identifier"] as? String else { return nil }
            let title = str(doc["title"]).isEmpty ? id : str(doc["title"])
            if ContentFilter.hides(title, str(doc["creator"]), str(doc["subject"])) { return nil }
            let low = title.lowercased()
            if title.count < 3 || ["test", "untitled", "new recording", "asdf"].contains(where: { low == $0 || low.hasPrefix($0 + " ") }) { return nil }
            return ArchiveItem(id: id, title: title, creator: str(doc["creator"]), licenseURL: doc["licenseurl"] as? String)
        }
    }

    /// Playable files of an item (MP3 preferred; Ogg only listed when there is no MP3 — iOS can't play Ogg Vorbis).
    static func archiveFiles(_ item: ArchiveItem) async -> [Track] {
        guard let u = URL(string: "https://archive.org/metadata/\(item.id)"), let d = await get(u),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let files = obj["files"] as? [[String: Any]] else { return [] }
        let meta = obj["metadata"] as? [String: Any]
        let lic = (meta?["licenseurl"] as? String) ?? item.licenseURL
        func dur(_ v: Any?) -> Double {
            let s = (v as? String) ?? "\(v ?? "")"
            if s.contains(":") { return s.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } }
            return Double(s) ?? 0
        }
        let mp3 = files.filter { ($0["format"] as? String ?? "").contains("MP3") && !($0["name"] as? String ?? "").contains("_64kb") }
        let chosen = !mp3.isEmpty ? mp3 : files.filter { ($0["format"] as? String ?? "").contains("MP3") }
        return chosen.compactMap { f in
            guard let name = f["name"] as? String, let enc = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
            let title = (f["title"] as? String) ?? (name as NSString).deletingPathExtension
            return track(id: item.id + "/" + name, title: title, artist: (f["creator"] as? String) ?? (f["artist"] as? String) ?? item.creator,
                         album: item.title, url: "https://archive.org/download/\(item.id)/\(enc)", duration: dur(f["length"]),
                         license: licenseName(lic) ?? "No licence listed — see the item page", licenseURL: lic,
                         attribution: item.creator.isEmpty ? nil : item.creator, source: .archive,
                         page: "https://archive.org/details/\(item.id)", art: "https://archive.org/services/img/\(item.id)")
        }
    }

    // MARK: ccMixter
    static func ccmixter(search: String, tags: String) async -> [Track] {
        var c = URLComponents(string: "https://ccmixter.org/api/query")!
        var q = [URLQueryItem(name: "f", value: "json"), URLQueryItem(name: "limit", value: "40")]
        if !tags.isEmpty { q.append(URLQueryItem(name: "tags", value: tags)) }
        if !search.isEmpty { q.append(URLQueryItem(name: "search", value: search)) }
        if tags.isEmpty && search.isEmpty { q.append(URLQueryItem(name: "sort", value: "rank")) }
        c.queryItems = q
        guard let u = c.url, let d = await get(u), let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        return arr.compactMap { up in
            let files = up["files"] as? [[String: Any]] ?? []
            let f = files.first { (($0["file_format_info"] as? [String: Any])?["default-ext"] as? String) == "mp3" } ?? files.first
            guard let url = f?["download_url"] as? String, url.lowercased().hasSuffix(".mp3") || url.lowercased().contains(".mp3") else { return nil }
            let artist = (up["user_real_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (up["user_name"] as? String ?? "")
            if ContentFilter.hides(up["upload_name"] as? String, artist, up["upload_tags"] as? String) { return nil }
            return track(id: "\(up["upload_id"] ?? url)", title: up["upload_name"] as? String ?? "Untitled", artist: artist, album: "ccMixter",
                         url: url, license: up["license_name"] as? String, licenseURL: up["license_url"] as? String,
                         attribution: "\(up["upload_name"] as? String ?? "") by \(artist) (ccMixter)", source: .ccmixter,
                         page: up["file_page_url"] as? String, art: nil)
        }
    }

    // MARK: Radio Browser
    enum RadioFilter { case name(String), tag(String), language(String), country(String) }

    static func radio(_ f: RadioFilter) async -> [Track] {
        var c = URLComponents(string: "https://de1.api.radio-browser.info/json/stations/search")!
        var q = [URLQueryItem(name: "limit", value: "40"), URLQueryItem(name: "hidebroken", value: "true"),
                 URLQueryItem(name: "order", value: "votes"), URLQueryItem(name: "reverse", value: "true")]
        switch f {
        case .name(let s): q.append(URLQueryItem(name: "name", value: s))
        case .tag(let s): q.append(URLQueryItem(name: "tag", value: s))
        case .language(let s): q.append(URLQueryItem(name: "language", value: s))
        case .country(let s): q.append(URLQueryItem(name: "countrycode", value: s))
        }
        c.queryItems = q
        guard let u = c.url, let d = await get(u), let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        return rank(arr).compactMap(stationTrack)
    }

    /// Radio Browser asks apps to report a play so popular stations rank well.
    static func countClick(_ t: Track) {
        guard t.rootKey == "stream-live", let uuid = t.id.components(separatedBy: "stream-Radio-").last,
              let u = URL(string: "https://de1.api.radio-browser.info/json/url/\(uuid)") else { return }
        Task.detached { _ = await get(u) }
    }

    // MARK: LibriVox
    struct Book: Identifiable, Hashable { let id: String; let title: String; let author: String; let rss: String; let page: String?; let total: String; let art: String? }

    static func librivox(_ title: String) async -> [Book] {
        var c = URLComponents(string: "https://librivox.org/api/feed/audiobooks")!
        c.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "limit", value: "30"),
                        URLQueryItem(name: "title", value: "^" + title)]
        guard let u = c.url, let d = await get(u), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let books = obj["books"] as? [[String: Any]] else { return [] }
        return books.compactMap { b in
            guard let id = b["id"] as? String ?? (b["id"] as? Int).map(String.init), let rss = b["url_rss"] as? String else { return nil }
            if ContentFilter.hides(b["title"] as? String) { return nil }
            let authors = (b["authors"] as? [[String: Any]] ?? []).map { "\($0["first_name"] as? String ?? "") \($0["last_name"] as? String ?? "")".trimmingCharacters(in: .whitespaces) }
            var art: String?
            if let z = b["url_zip_file"] as? String, let r = z.range(of: "archive.org/compress/") {
                let rest = z[r.upperBound...]; if let idPart = rest.split(separator: "/").first { art = "https://archive.org/services/img/\(idPart)" }
            }
            return Book(id: id, title: b["title"] as? String ?? "Untitled", author: authors.joined(separator: ", "), rss: rss,
                        page: b["url_librivox"] as? String, total: b["totaltime"] as? String ?? "", art: art)
        }
    }

    static func chapters(_ b: Book) async -> [Track] {
        guard let u = URL(string: b.rss), let d = await get(u) else { return [] }
        let p = RSSParser()
        let xml = XMLParser(data: d)
        xml.delegate = p
        xml.parse()
        return p.episodes.enumerated().map { i, e in
            track(id: b.id + "-\(i)", title: e.title, artist: b.author, album: b.title, url: e.audioURL.absoluteString,
                  license: "Public Domain (LibriVox recording)", licenseURL: "https://librivox.org/pages/public-domain/",
                  attribution: "Read by LibriVox volunteers", source: .librivox, page: b.page, art: b.art)
        }
    }
}

// MARK: - Save offline

@MainActor
final class FreeDownloads: ObservableObject {
    static let shared = FreeDownloads()
    /// Per track: progress 0...1 (or -1 when the server sends no size), bytes so far, done / error.
    struct Job { var progress: Double = -1; var bytes: Int64 = 0; var done = false; var error: String? }
    @Published private(set) var jobs: [String: Job] = [:]
    @Published var message: String?
    private var tasks: [String: Task<Void, Never>] = [:]

    /// Saving offline is offered only for public-domain and Creative Commons items; anything else streams only.
    static func canSave(_ t: Track) -> Bool { t.rootKey == "stream" && FreeMusic.isFreeLicence(t.info?.license, t.info?.licenseURL) }
    var working: Set<String> { Set(jobs.filter { !$0.value.done && $0.value.error == nil }.keys) }
    func isActive(_ id: String) -> Bool { if let j = jobs[id] { return !j.done && j.error == nil } else { return false } }

    /// Tap again while downloading = cancel.
    func cancel(_ id: String) { tasks[id]?.cancel(); tasks[id] = nil; jobs[id] = nil }

    func save(_ t: Track) {
        guard Self.canSave(t), !isActive(t.id), let url = URL(string: t.location) else { return }
        jobs[t.id] = Job()
        tasks[t.id] = Task { [weak self] in await self?.run(t, url) }
    }

    private func run(_ t: Track, _ url: URL) async {
        let src = t.info?.sourceName ?? "Free Music"
        let dir = Library.documentsURL.appendingPathComponent("Free Music").appendingPathComponent(src.replacingOccurrences(of: "/", with: "-"))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let safe = "\(t.artist.isEmpty ? "" : t.artist + " - ")\(t.title)".replacingOccurrences(of: "[/\\\\:?*\"<>|]", with: "-", options: .regularExpression).prefix(120)
        let dest = dir.appendingPathComponent(String(safe) + "." + ext)
        let part = dest.appendingPathExtension("part")
        do {
            var req = URLRequest(url: url); req.setValue(FreeMusic.ua, forHTTPHeaderField: "User-Agent")
            let (bytes, resp) = try await URLSession.shared.bytes(for: req)
            if let code = (resp as? HTTPURLResponse)?.statusCode, code >= 400 { throw NSError(domain: "Melodia", code: code, userInfo: [NSLocalizedDescriptionKey: "The server answered \(code)."]) }
            let total = resp.expectedContentLength   // -1 when there is no Content-Length
            FileManager.default.createFile(atPath: part.path, contents: nil)
            let fh = try FileHandle(forWritingTo: part)
            defer { try? fh.close() }
            var buf = Data(); buf.reserveCapacity(256 * 1024)
            var got: Int64 = 0, lastUI: Int64 = 0
            for try await b in bytes {
                buf.append(b)
                if buf.count >= 256 * 1024 {
                    try Task.checkCancellation()
                    fh.write(buf); got += Int64(buf.count); buf.removeAll(keepingCapacity: true)
                    if got - lastUI > 200_000 { lastUI = got; jobs[t.id] = Job(progress: total > 0 ? Double(got) / Double(total) : -1, bytes: got) }
                }
            }
            try Task.checkCancellation()
            fh.write(buf); got += Int64(buf.count)
            try? fh.close()
            guard got > 1024 else { throw NSError(domain: "Melodia", code: 1, userInfo: [NSLocalizedDescriptionKey: "The file was empty."]) }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: part, to: dest)
        } catch is CancellationError {
            try? FileManager.default.removeItem(at: part); jobs[t.id] = nil; return
        } catch {
            try? FileManager.default.removeItem(at: part)
            if Task.isCancelled { jobs[t.id] = nil; return }
            jobs[t.id] = Job(error: (error as NSError).localizedDescription); return
        }
        // the catalog cover becomes the saved song's artwork
        let cover = await RemoteArt.shared.data(t.info?.artworkURL)
        await Library.shared.scan()
        if let saved = Library.shared.tracks.first(where: { $0.source == .files && $0.rootKey == nil && $0.location.hasSuffix("/" + dest.lastPathComponent) }) {
            var info = saved.info ?? SongInfo()
            info.license = t.info?.license; info.licenseURL = t.info?.licenseURL; info.attribution = t.info?.attribution
            info.sourceName = t.info?.sourceName; info.sourcePage = t.info?.sourcePage; info.artworkURL = t.info?.artworkURL
            let fixed = info
            Library.shared.update(saved.id) { x in
                x.info = fixed
                if x.artist.isEmpty { x.artist = t.artist }
                if t.info?.sourceName == "LibriVox" { x.theme = "Learning"; x.album = t.album }
            }
            if let cover { Artwork.shared.setCatalog(cover, id: saved.id) }
            Library.shared.save()
        }
        jobs[t.id] = Job(progress: 1, done: true)
        tasks[t.id] = nil
    }
}

/// Download control for a stream row: arrow, then a ring filling with "42%" (tap to cancel), a checkmark when saved,
/// or Retry on failure. Without a size it spins and shows MB so far. Lives in FreeDownloads, so it survives leaving the screen.
struct DownloadButton: View {
    let track: Track
    @ObservedObject private var downloads = FreeDownloads.shared
    var body: some View {
        let j = downloads.jobs[track.id]
        Group {
            if let j, j.done {
                Image(systemName: "checkmark.circle.fill").font(.title3).accessibilityLabel("Saved to library")
            } else if let j, let e = j.error {
                Button { downloads.save(track) } label: { Label("Retry", systemImage: "exclamationmark.arrow.circlepath").font(.caption.weight(.semibold)) }
                    .buttonStyle(.borderless).accessibilityHint(e)
            } else if let j {
                Button { downloads.cancel(track.id) } label: {
                    ZStack {
                        Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
                        if j.progress >= 0 {
                            Circle().trim(from: 0, to: j.progress).stroke(Color.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
                            Text("\(Int(j.progress * 100))%").font(.system(size: 9, weight: .semibold)).monospacedDigit()
                        } else {
                            ProgressView().scaleEffect(0.7)
                            Text(String(format: "%.1f MB", Double(j.bytes) / 1_048_576)).font(.system(size: 7)).offset(y: 13)
                        }
                    }
                    .frame(width: 34, height: 34)
                }
                .buttonStyle(.borderless).accessibilityLabel("Downloading, tap to cancel")
            } else {
                Button { downloads.save(track) } label: { Image(systemName: "arrow.down.circle").font(.title3) }.buttonStyle(.borderless)
                    .accessibilityLabel("Save to library")
            }
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Views

struct FreeMusicView: View {
    @State private var source: FreeMusic.Source = .radio
    @State private var query = ""
    @State private var loading = false
    @State private var tracks: [Track] = []
    @State private var archive: [FreeMusic.ArchiveItem] = []
    @State private var books: [FreeMusic.Book] = []
    @ObservedObject private var downloads = FreeDownloads.shared

    var body: some View {
        List {
            Section {
                Picker("Catalog", selection: $source) { ForEach(FreeMusic.Source.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                if source != .radio {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(placeholder, text: $query).onSubmit { run() }.submitLabel(.search)
                        .textInputAutocapitalization(.never)
                    if loading { ProgressView() }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chips, id: \.0) { c in
                            Button { query = c.0; run(chip: c.1) } label: {
                                Text(c.0).font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Capsule().fill(Theme.card)).foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                }
            } footer: { if source != .radio { Text(footer) } }

            switch source {
            case .archive:
                ForEach(archive) { item in
                    NavigationLink { ArchiveItemView(item: item) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).lineLimit(2)
                            Text([item.creator, FreeMusic.licenseName(item.licenseURL) ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            case .librivox:
                ForEach(books) { b in
                    NavigationLink { LibriVoxBookView(book: b) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.title).lineLimit(2)
                            Text("\(b.author) · \(b.total) · Public Domain").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            case .radio:
                RadioSectionsView()
            case .ccmixter:
                ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                    StreamRow(track: t) { Player.shared.playStream(tracks, startAt: i); FreeMusic.countClick(t) }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.insetGrouped)
        .onChange(of: source) { _ in query = ""; tracks = []; archive = []; books = []; if source != .radio { run(chip: defaultChip) } }
        .task { if tracks.isEmpty && source != .radio { run(chip: defaultChip) } }
        .alert(downloads.message ?? "", isPresented: Binding(get: { downloads.message != nil }, set: { if !$0 { downloads.message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    var placeholder: String {
        switch source {
        case .archive: return "Search public-domain & CC audio"
        case .ccmixter: return "Search Creative Commons music"
        case .radio: return "Search stations by name"
        case .librivox: return "Search audiobook titles"
        }
    }
    var footer: String {
        switch source {
        case .archive: return "Internet Archive collections of public-domain and Creative Commons audio (78 rpm records, netlabels, live concerts, open-source audio). Each item shows its licence."
        case .ccmixter: return "Music shared under Creative Commons licences on ccMixter. Credit the artist when you reuse it; the licence is shown on each track."
        case .radio: return "Free internet radio from the community Radio Browser directory. Radio plays live and can't be saved."
        case .librivox: return "Public-domain books read by LibriVox volunteers. Chapters can be saved offline."
        }
    }
    /// (label, tag) quick picks
    var chips: [(String, String)] {
        switch source {
        case .radio: return [("Arabic", "lang:arabic"), ("Christian", "tag:christian"), ("Coptic", "name:coptic"), ("Worship", "tag:worship"),
                             ("Egypt", "cc:EG")] + (ContentFilter.showIslamic ? [("Quran", "tag:quran")] : []) + [("Jazz", "tag:jazz"), ("Classical", "tag:classical"), ("News", "tag:news")]
        case .ccmixter: return [("Chill", "tags:chill"), ("Instrumental", "tags:instrumental"), ("Piano", "tags:piano"), ("Ambient", "tags:ambient"), ("Hip hop", "tags:hip_hop")]
        case .archive: return [("Jazz 78s", "jazz"), ("Hymns", "hymn"), ("Classical", "classical"), ("Grateful Dead", "grateful dead"), ("Arabic", "arabic")]
        case .librivox: return [("Bible", "bible"), ("Alice", "alice"), ("Sherlock", "sherlock"), ("Pilgrim", "pilgrim")]
        }
    }
    var defaultChip: String { chips.first?.1 ?? "" }

    func run(chip: String? = nil) {
        let q = query.trimmingCharacters(in: .whitespaces)
        let c = chip ?? ""
        loading = true
        Task {
            defer { loading = false }
            switch source {
            case .radio:
                let f: FreeMusic.RadioFilter
                if c.hasPrefix("lang:") { f = .language(String(c.dropFirst(5))) }
                else if c.hasPrefix("tag:") { f = .tag(String(c.dropFirst(4))) }
                else if c.hasPrefix("cc:") { f = .country(String(c.dropFirst(3))) }
                else if c.hasPrefix("name:") { f = .name(String(c.dropFirst(5))) }
                else { f = .name(q) }
                tracks = await FreeMusic.radio(f)
            case .ccmixter:
                tracks = c.hasPrefix("tags:") ? await FreeMusic.ccmixter(search: "", tags: String(c.dropFirst(5))) : await FreeMusic.ccmixter(search: q, tags: "")
            case .archive:
                archive = await FreeMusic.archiveSearch(c.isEmpty ? (q.isEmpty ? "music" : q) : c)
            case .librivox:
                books = await FreeMusic.librivox(c.isEmpty ? q : c)
            }
        }
    }
}

struct StreamRow: View {
    let track: Track
    let play: () -> Void
    @EnvironmentObject var player: Player
    @ObservedObject private var downloads = FreeDownloads.shared
    var body: some View {
        HStack(spacing: 12) {
            StreamArt(url: track.info?.artworkURL, live: track.rootKey == "stream-live", name: track.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).lineLimit(2).fontWeight(player.current?.id == track.id ? .bold : .regular)
                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let l = track.info?.license {
                    Label(l, systemImage: "c.circle").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if track.duration > 0 { Text(fmtTime(track.duration)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            if FreeDownloads.canSave(track) { DownloadButton(track: track) }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: play)
        .contextMenu {
            Button(action: play) { Label("Play", systemImage: "play.fill") }
            if FreeDownloads.canSave(track) { Button { downloads.save(track) } label: { Label("Save Offline", systemImage: "arrow.down.circle") } }
            if let p = track.info?.sourcePage, let u = URL(string: p) { Link(destination: u) { Label("Open Source Page", systemImage: "safari") } }
            if let l = track.info?.licenseURL, let u = URL(string: l) { Link(destination: u) { Label("View Licence", systemImage: "c.circle") } }
        }
    }
}

struct StreamArt: View {
    let url: String?
    var live = false
    var name = ""
    var body: some View {
        RemoteArtView(url: url, name: name, size: 48, corner: 6, logo: live)
    }
}

struct ArchiveItemView: View {
    let item: FreeMusic.ArchiveItem
    @State private var files: [Track] = []
    @State private var loading = true
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    StreamArt(url: "https://archive.org/services/img/\(item.id)").scaleEffect(1.6).frame(width: 80, height: 80)
                    Text(item.title).font(.headline)
                    if !item.creator.isEmpty { Text(item.creator).foregroundStyle(.secondary) }
                    Text("Licence: " + (files.first?.info?.license ?? FreeMusic.licenseName(item.licenseURL) ?? "—")).font(.caption)
                    if let l = files.first?.info?.licenseURL ?? item.licenseURL, let u = URL(string: l) { Link("View licence", destination: u).font(.caption) }
                    Link("Item page on archive.org", destination: URL(string: "https://archive.org/details/\(item.id)")!).font(.caption)
                }
            }
            Section {
                if loading { ProgressView() }
                else if files.isEmpty { Text("No MP3 files in this item (iOS can't play Ogg Vorbis).").foregroundStyle(.secondary) }
                ForEach(Array(files.enumerated()), id: \.element.id) { i, t in
                    StreamRow(track: t) { Player.shared.playStream(files, startAt: i) }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .navigationTitle("Internet Archive")
        .navigationBarTitleDisplayMode(.inline)
        .task { files = await FreeMusic.archiveFiles(item); loading = false }
    }
}

struct LibriVoxBookView: View {
    let book: FreeMusic.Book
    @State private var chapters: [Track] = []
    @State private var loading = true
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(book.title).font(.headline)
                    Text(book.author).foregroundStyle(.secondary)
                    Text("\(book.total) · Public Domain (LibriVox)").font(.caption)
                    if let p = book.page, let u = URL(string: p) { Link("Book page on librivox.org", destination: u).font(.caption) }
                }
            }
            Section("Chapters") {
                if loading { ProgressView() }
                ForEach(Array(chapters.enumerated()), id: \.element.id) { i, t in
                    StreamRow(track: t) { Player.shared.playStream(chapters, startAt: i) }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .navigationTitle("LibriVox")
        .navigationBarTitleDisplayMode(.inline)
        .task { chapters = await FreeMusic.chapters(book); loading = false }
    }
}
