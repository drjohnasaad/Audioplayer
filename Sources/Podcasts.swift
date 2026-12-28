import SwiftUI
import NaturalLanguage

// MARK: - Podcasts (3.0.6): gallery, show page, Follow, Favorites, Bookmarks, Continue listening,
// full episode lists (Newest ↔ Oldest, Play from first episode), similar shows, and episode transcripts as lyrics.

// MARK: Feed loading

enum PodcastFeed {
    struct Result { var episodes: [Episode]; var description: String; var complete: Bool }
    @MainActor private static var cache: [String: Result] = [:]

    /// Loads a show's feed. `all` follows paged feeds (atom:link rel="next") so the whole back catalogue is there.
    @MainActor static func load(_ show: PodcastShow, all: Bool, force: Bool = false) async -> Result? {
        guard let f = show.feedUrl, var url = URL(string: f) else { return nil }
        if !force, let c = cache[f], c.complete || !all { return c }
        var eps: [Episode] = []
        var desc = ""
        var seen = Set<String>()
        var pages = 0
        var complete = true
        while true {
            pages += 1
            var req = URLRequest(url: url); req.timeoutInterval = 30
            guard let (d, _) = try? await URLSession.shared.data(for: req) else { if pages == 1 { return cache[f] }; break }
            let parsed: (eps: [Episode], desc: String, next: URL?) = await Task.detached(priority: .userInitiated) { () -> (eps: [Episode], desc: String, next: URL?) in
                let p = RSSParser()
                let x = XMLParser(data: d)
                x.delegate = p
                x.parse()
                return (p.episodes, p.channelDescription, p.nextPage)
            }.value
            if desc.isEmpty { desc = parsed.desc }
            for e in parsed.eps where seen.insert(e.id).inserted { eps.append(e) }
            guard let n = parsed.next, n != url else { break }
            if !all { complete = false; break }
            if pages >= 60 { break }
            url = n
        }
        // newest first (feeds normally are; some are not)
        if eps.contains(where: { $0.pubDate != nil }) {
            eps = eps.enumerated().sorted { a, b in
                let da = a.element.pubDate ?? .distantPast, db = b.element.pubDate ?? .distantPast
                return da == db ? a.offset < b.offset : da > db
            }.map(\.element)
        }
        let r = Result(episodes: eps, description: desc, complete: complete)
        cache[f] = r
        return r
    }

    @MainActor static func cachedDescription(_ show: PodcastShow) -> String { show.feedUrl.flatMap { cache[$0]?.description } ?? "" }
}

// MARK: Saved state (follows, favorites, bookmarks, progress) — all local

struct SavedEpisode: Codable, Identifiable, Hashable {
    var ep: Episode
    var show: PodcastShow
    var id: String { ep.id }
}

struct EpisodeProgress: Codable {
    var pos: Double
    var dur: Double
    var at: Date
    var played: Bool
    var item: SavedEpisode?
}

struct FollowedShow: Codable, Identifiable {
    var show: PodcastShow
    var since: Date
    /// Episode ids that existed when the show was followed (or were marked seen): not "new".
    var known: [String]
    var id: Int { show.id }
}

@MainActor
final class PodcastStore: ObservableObject {
    static let shared = PodcastStore()

    private struct Saved: Codable {
        var follows: [FollowedShow] = []
        var favorites: [PodcastShow] = []
        var bookmarks: [SavedEpisode] = []
        var progress: [String: EpisodeProgress] = [:]
        var downloads: [String: SavedEpisode] = [:]     // downloaded file name -> episode
        var newEpisodes: [SavedEpisode] = []
    }

    @Published private(set) var follows: [FollowedShow] = []
    @Published private(set) var favorites: [PodcastShow] = []
    @Published private(set) var bookmarks: [SavedEpisode] = []
    @Published private(set) var progress: [String: EpisodeProgress] = [:]
    @Published private(set) var newEpisodes: [SavedEpisode] = []
    @Published private(set) var refreshing = false
    private var downloads: [String: SavedEpisode] = [:]
    /// Streamed episodes started in this session: stream track id -> episode + show.
    private(set) var streamInfo: [String: SavedEpisode] = [:]
    private var lastRefresh = Date.distantPast
    private var lastWrite = Date.distantPast

    private static var file: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("podcasts.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            follows = s.follows; favorites = s.favorites; bookmarks = s.bookmarks; progress = s.progress
            downloads = s.downloads; newEpisodes = s.newEpisodes
        }
    }

    private func save(force: Bool = true) {
        guard force || Date().timeIntervalSince(lastWrite) > 4 else { return }
        lastWrite = Date()
        let s = Saved(follows: follows, favorites: favorites, bookmarks: bookmarks, progress: progress, downloads: downloads, newEpisodes: newEpisodes)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.file, options: .atomic) }
    }

    // Follow
    func isFollowing(_ s: PodcastShow) -> Bool { follows.contains { $0.show.id == s.id } }
    func toggleFollow(_ s: PodcastShow, episodes: [Episode]) {
        if let i = follows.firstIndex(where: { $0.show.id == s.id }) {
            follows.remove(at: i)
            newEpisodes.removeAll { $0.show.id == s.id }
        } else {
            follows.insert(FollowedShow(show: s, since: Date(), known: episodes.map(\.id)), at: 0)
            // the latest episodes show in "New episodes" (without the dot, they were already out)
            let recent = episodes.prefix(3).map { SavedEpisode(ep: $0.slim, show: s) }
            newEpisodes = Array((newEpisodes.filter { $0.show.id != s.id } + recent).sorted(by: Self.newer).prefix(80))
        }
        save()
    }
    private static func newer(_ a: SavedEpisode, _ b: SavedEpisode) -> Bool { (a.ep.pubDate ?? .distantPast) > (b.ep.pubDate ?? .distantPast) }

    /// New since following and not played yet (shown with a dot).
    func isNew(_ e: SavedEpisode) -> Bool {
        guard let f = follows.first(where: { $0.show.id == e.show.id }) else { return false }
        return !f.known.contains(e.ep.id) && !isPlayed(e.ep.id)
    }
    var newCount: Int { newEpisodes.filter { isNew($0) }.count }
    func markAllSeen() {
        for i in follows.indices {
            let ids = newEpisodes.filter { $0.show.id == follows[i].show.id }.map(\.ep.id)
            follows[i].known = Array(Set(follows[i].known + ids))
        }
        objectWillChange.send(); save()
    }

    /// Re-reads every followed show's feed (on opening Podcasts and on pull to refresh, at most every 15 min unless forced).
    func refresh(force: Bool = false) async {
        guard !follows.isEmpty, !refreshing, !OfflineMode.isOn, force || Date().timeIntervalSince(lastRefresh) > 900 else { return }
        refreshing = true
        defer { refreshing = false }
        lastRefresh = Date()
        var out: [SavedEpisode] = []
        let monthAgo = Date().addingTimeInterval(-30 * 86400)
        for f in follows {
            guard let r = await PodcastFeed.load(f.show, all: false, force: true) else {
                out += newEpisodes.filter { $0.show.id == f.show.id }; continue
            }
            let recent = r.episodes.enumerated().filter { i, e in i < 3 || (e.pubDate ?? .distantPast) > monthAgo }.prefix(12).map(\.element)
            out += recent.map { SavedEpisode(ep: $0.slim, show: f.show) }
        }
        newEpisodes = Array(out.sorted(by: Self.newer).prefix(80))
        save()
    }

    // Favorite shows (star)
    func isFavorite(_ s: PodcastShow) -> Bool { favorites.contains { $0.id == s.id } }
    func toggleFavorite(_ s: PodcastShow) {
        if let i = favorites.firstIndex(where: { $0.id == s.id }) { favorites.remove(at: i) } else { favorites.insert(s, at: 0) }
        save()
    }

    // Bookmarked episodes (star)
    func isBookmarked(_ id: String) -> Bool { bookmarks.contains { $0.ep.id == id } }
    func toggleBookmark(_ e: SavedEpisode) {
        if let i = bookmarks.firstIndex(where: { $0.ep.id == e.ep.id }) { bookmarks.remove(at: i) }
        else { bookmarks.insert(SavedEpisode(ep: e.ep.slim, show: e.show), at: 0) }
        save()
    }
    func removeBookmark(_ id: String) { bookmarks.removeAll { $0.ep.id == id }; save() }

    // Progress / Continue listening
    func register(streamID: String, _ e: SavedEpisode) { streamInfo[streamID] = e }
    func registerDownload(fileName: String, episode: Episode, show: PodcastShow) {
        downloads[fileName] = SavedEpisode(ep: episode.slim, show: show); save()
    }

    /// The episode + show behind a playing track (streamed or downloaded), if it is a podcast episode.
    func context(for t: Track) -> SavedEpisode? {
        if t.id.hasPrefix("stream-podcast-") { return streamInfo[t.id] }
        if t.id.contains("/Podcasts/") || t.location.contains("/Podcasts/") { return downloads[(t.location as NSString).lastPathComponent] }
        return nil
    }
    private func episodeID(for t: Track) -> String? {
        if t.id.hasPrefix("stream-podcast-") { return String(t.id.dropFirst("stream-podcast-".count)) }
        return context(for: t)?.ep.id
    }

    /// Saves where an episode is (every few seconds while playing and on pause / stop / switch). Near the end it counts as played.
    func note(_ t: Track?, time: Double, duration: Double, force: Bool = false) {
        guard let t, t.rootKey != "stream-live", let id = episodeID(for: t), time.isFinite else { return }
        let dur = duration > 0 ? duration : (progress[id]?.dur ?? 0)
        var p = progress[id] ?? EpisodeProgress(pos: 0, dur: dur, at: Date(), played: false, item: context(for: t))
        if p.item == nil { p.item = context(for: t) }
        p.dur = dur
        p.at = Date()
        if dur > 60 && (time >= dur - 30 || time / dur > 0.97) {
            p.played = true; p.pos = 0
        } else if time > 10 {
            p.pos = time; p.played = false
        } else if !force { return }
        progress[id] = p
        if progress.count > 800 {   // keep the newest
            progress = Dictionary(uniqueKeysWithValues: progress.sorted { $0.value.at > $1.value.at }.prefix(600).map { ($0.key, $0.value) })
        }
        save(force: force)
    }
    func finished(_ t: Track?) {
        guard let t, let id = episodeID(for: t) else { return }
        var p = progress[id] ?? EpisodeProgress(pos: 0, dur: 0, at: Date(), played: true, item: context(for: t))
        p.played = true; p.pos = 0; p.at = Date()
        progress[id] = p
        save()
    }

    func isPlayed(_ id: String) -> Bool { progress[id]?.played == true }
    func togglePlayed(_ e: SavedEpisode) {
        var p = progress[e.ep.id] ?? EpisodeProgress(pos: 0, dur: e.ep.duration, at: Date(), played: false, item: e)
        p.played.toggle(); p.pos = 0; p.at = Date()
        progress[e.ep.id] = p
        save()
    }
    /// Where to continue from (nil = from the start).
    func resume(_ id: String) -> Double? {
        guard let p = progress[id], !p.played, p.pos > 10, p.dur <= 0 || p.pos < p.dur - 15 else { return nil }
        return p.pos
    }
    func resume(for t: Track) -> Double? { episodeID(for: t).flatMap { resume($0) } }
    func fraction(_ id: String) -> Double? {
        guard let p = progress[id], !p.played, p.pos > 10, p.dur > 0 else { return nil }
        return min(1, p.pos / p.dur)
    }
    func leftText(_ id: String) -> String? {
        guard let p = progress[id], !p.played, p.pos > 10, p.dur > 0 else { return nil }
        let m = max(1, Int((p.dur - p.pos) / 60))
        return m >= 60 ? "\(m / 60) h \(m % 60) min left" : "\(m) min left"
    }
    var continueListening: [SavedEpisode] {
        progress.values.filter { !$0.played && $0.pos > 10 && $0.item != nil }.sorted { $0.at > $1.at }.prefix(15).compactMap(\.item)
    }
    /// Shows the user follows, starred or listened to (seeds for "For you").
    var listenedShows: [PodcastShow] {
        var seen = Set<Int>(), out: [PodcastShow] = []
        for p in progress.values.sorted(by: { $0.at > $1.at }) { if let s = p.item?.show, seen.insert(s.id).inserted { out.append(s) } }
        return out
    }

    // Sort per show (remembered)
    static func oldestFirst(_ s: PodcastShow) -> Bool { UserDefaults.standard.bool(forKey: "podSortOldest-\(s.id)") }
    static func setOldestFirst(_ s: PodcastShow, _ v: Bool) { UserDefaults.standard.set(v, forKey: "podSortOldest-\(s.id)") }
}

// MARK: Playing

enum PodcastPlay {
    static func streamID(_ ep: Episode) -> String { "stream-podcast-" + ep.id }

    static func track(_ e: Episode, show: PodcastShow) -> Track {
        var t = Track(id: streamID(e), source: .files, title: e.title, artist: show.artistName ?? show.collectionName,
                      album: show.collectionName, genre: "Podcast", duration: e.duration, location: e.audioURL.absoluteString,
                      rootKey: "stream", persistentID: nil, addedAt: Date())
        t.theme = "Talks & Podcasts"
        var i = SongInfo(); i.artworkURL = show.artworkUrl600; i.sourceName = show.collectionName; i.onlineChecked = true
        t.info = i
        t.transcriptState = .done
        return t
    }

    /// Streams `episodes[startAt]`; the rest of the list follows in order. Resumes where it was left.
    @MainActor static func play(_ episodes: [Episode], show: PodcastShow, startAt i: Int) {
        guard episodes.indices.contains(i) else { return }
        let store = PodcastStore.shared
        let tracks = episodes.map { e -> Track in
            store.register(streamID: streamID(e), SavedEpisode(ep: e.slim, show: show))
            return track(e, show: show)
        }
        Player.shared.playStream(tracks, startAt: i)
    }

    @MainActor static func play(_ e: SavedEpisode) { play([e.ep], show: e.show, startAt: 0) }
}

// MARK: Catalog (free iTunes Search + top charts, no keys)

enum PodcastCatalog {
    enum Source { case chart(String, Int?), search(String, String), mixed([Source]) }
    static let shelves: [(String, Source)] = [
        ("Top podcasts", .chart("us", nil)),
        ("Top in Egypt", .chart("eg", nil)),
        ("Arabic · بودكاست عربي", .mixed([.search("بودكاست", "eg"), .search("بودكاست عربي", "sa")])),
        ("Christian & Coptic", .mixed([.search("coptic orthodox", "us"), .search("عظات قبطية", "eg"), .chart("us", 1439)])),
        ("News", .chart("us", 1489)),
        ("Health", .chart("us", 1512)),
        ("Kids & Family", .chart("us", 1305)),
        ("Education", .chart("us", 1304)),
    ]

    private static func allowed(_ s: PodcastShow) -> Bool {
        s.feedUrl != nil && !ContentFilter.hides(s.collectionName, s.artistName, s.genreText)
    }

    static func search(_ term: String, country: String = "us", limit: Int = 30) async -> [PodcastShow] {
        guard var c = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        c.queryItems = [.init(name: "term", value: term), .init(name: "media", value: "podcast"), .init(name: "limit", value: String(limit)),
                        .init(name: "country", value: country)]
        struct R: Decodable { let results: [PodcastShow] }
        guard let url = c.url, let (d, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(R.self, from: d) else { return [] }
        return r.results.filter(allowed)
    }

    static func lookup(_ ids: [String], country: String) async -> [PodcastShow] {
        guard !ids.isEmpty, let url = URL(string: "https://itunes.apple.com/lookup?id=\(ids.joined(separator: ","))&country=\(country)&entity=podcast") else { return [] }
        struct R: Decodable { let results: [PodcastShow] }
        guard let (d, _) = try? await URLSession.shared.data(from: url), let r = try? JSONDecoder().decode(R.self, from: d) else { return [] }
        let byID = Dictionary(r.results.map { (String($0.collectionId), $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }.filter(allowed)
    }

    /// Apple's top podcast chart for a country (optionally one genre), as shows with feeds.
    static func chart(_ country: String, genre: Int?, limit: Int = 40) async -> [PodcastShow] {
        let g = genre.map { "/genre=\($0)" } ?? ""
        guard let url = URL(string: "https://itunes.apple.com/\(country)/rss/toppodcasts/limit=\(limit)\(g)/json"),
              let (d, _) = try? await URLSession.shared.data(from: url),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let feed = j["feed"] as? [String: Any] else { return [] }
        var entries: [[String: Any]] = []
        if let a = feed["entry"] as? [[String: Any]] { entries = a } else if let o = feed["entry"] as? [String: Any] { entries = [o] }
        let ids = entries.compactMap { (($0["id"] as? [String: Any])?["attributes"] as? [String: Any])?["im:id"] as? String }
        return await lookup(ids, country: country)
    }

    static func load(_ src: Source) async -> [PodcastShow] {
        switch src {
        case .chart(let c, let g): return await chart(c, genre: g)
        case .search(let t, let c): return await search(t, country: c)
        case .mixed(let list):
            var out: [PodcastShow] = [], seen = Set<Int>()
            for s in list { for x in await load(s) where seen.insert(x.id).inserted { out.append(x) } }
            return out
        }
    }
}

@MainActor
final class PodcastShelves: ObservableObject {
    static let shared = PodcastShelves()
    @Published var shelves: [String: [PodcastShow]] = [:]
    @Published var forYou: [PodcastRecommender.Group] = []
    private var started = false
    private var forYouKey = ""

    func load() {
        guard !started, !OfflineMode.isOn else { return }
        started = true
        for (title, src) in PodcastCatalog.shelves { Task { shelves[title] = await PodcastCatalog.load(src) } }
    }

    /// "Because you follow X" shelves from followed, starred and listened shows.
    func loadForYou() {
        let store = PodcastStore.shared
        var seeds: [PodcastShow] = [], seen = Set<Int>()
        for s in store.follows.map(\.show) + store.favorites + store.listenedShows where seen.insert(s.id).inserted { seeds.append(s) }
        seeds = Array(seeds.prefix(4))
        let key = seeds.map { String($0.id) }.joined(separator: ",")
        guard key != forYouKey, !OfflineMode.isOn else { return }
        forYouKey = key
        if seeds.isEmpty { forYou = []; return }
        Task {
            var groups: [PodcastRecommender.Group] = []
            let mine = Set(store.follows.map(\.show.id))
            for s in seeds {
                if let g = await PodcastRecommender.group(for: s, excluding: mine), !g.shows.isEmpty { groups.append(g); forYou = groups }
            }
        }
    }
}

// MARK: Similar shows: candidates from iTunes Search, ranked on the phone

enum PodcastRecommender {
    struct Group: Identifiable { let seed: PodcastShow; let label: String; let shows: [PodcastShow]; var id: Int { seed.id } }
    @MainActor private static var cache: [Int: Group] = [:]

    static func tokens(_ s: String) -> [String] {
        let stop: Set<String> = ["the", "and", "with", "for", "you", "your", "podcast", "podcasts", "show", "from", "this", "that", "are", "our",
                                 "في", "من", "على", "مع", "عن", "إلى", "الى", "بودكاست"]
        return s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 && !stop.contains($0) }
    }
    private static func text(_ s: PodcastShow, extra: String = "") -> String { [s.collectionName, s.author, s.genreText, extra].joined(separator: " ") }

    /// Cosine of term-frequency vectors (works for Arabic and English).
    static func tokenCosine(_ a: [String], _ b: [String]) -> Double {
        var va: [String: Double] = [:], vb: [String: Double] = [:]
        for t in a { va[t, default: 0] += 1 }
        for t in b { vb[t, default: 0] += 1 }
        let dot = va.reduce(0.0) { $0 + $1.value * (vb[$1.key] ?? 0) }
        let na = sqrt(va.values.reduce(0) { $0 + $1 * $1 }), nb = sqrt(vb.values.reduce(0) { $0 + $1 * $1 })
        return na > 0 && nb > 0 ? dot / (na * nb) : 0
    }

    /// On-device sentence embedding similarity (NaturalLanguage), 0...1; nil when the language has no model.
    static func embeddingSimilarity(_ a: String, _ b: String) -> Double? {
        let lang: NLLanguage = Transcriber.looksArabic(a) ? .arabic : .english
        guard let e = NLEmbedding.sentenceEmbedding(for: lang) else { return nil }
        let d = e.distance(between: a, and: b, distanceType: .cosine)
        guard d.isFinite else { return nil }
        return max(0, 1 - d / 2)
    }

    @MainActor static func similar(to seed: PodcastShow, excluding: Set<Int> = [], limit: Int = 15) async -> [PodcastShow] {
        let arabic = Transcriber.looksArabic(seed.collectionName + " " + seed.author)
        let country = arabic ? "eg" : "us"
        let desc = PodcastFeed.cachedDescription(seed)
        let keyTerms = tokens(seed.collectionName + " " + String(desc.prefix(300)))
        var freq: [String: Int] = [:]
        for t in keyTerms { freq[t, default: 0] += 1 }
        let keywords = freq.sorted { $0.value > $1.value }.prefix(3).map(\.key).joined(separator: " ")
        var cands: [PodcastShow] = [], seen = Set<Int>([seed.id])
        func add(_ xs: [PodcastShow]) { for x in xs where seen.insert(x.id).inserted && !excluding.contains(x.id) { cands.append(x) } }
        if let g = seed.primaryGenreName, !g.isEmpty { add(await PodcastCatalog.search(g + (arabic ? " عربي" : ""), country: country, limit: 40)) }
        if !keywords.isEmpty { add(await PodcastCatalog.search(keywords, country: country, limit: 30)) }
        if let gid = seed.genreIds?.first(where: { $0 != "26" }), let n = Int(gid) { add(await PodcastCatalog.chart(country, genre: n, limit: 30)) }
        if cands.isEmpty { add(await PodcastCatalog.search(seed.author, country: country, limit: 20)) }
        let seedText = text(seed, extra: String(desc.prefix(400)))
        let seedTokens = tokens(seedText)
        let scored: [(PodcastShow, Double)] = cands.map { c in
            let ct = text(c)
            var s = 0.5 * tokenCosine(seedTokens, tokens(ct))
            if let e = embeddingSimilarity(seedText, ct) { s += 0.4 * e }
            if let g = seed.primaryGenreName, g == c.primaryGenreName { s += 0.25 }
            if Transcriber.looksArabic(c.collectionName) == arabic { s += 0.1 }
            return (c, s)
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// A few words naming the group: Apple's on-device model when available, otherwise the genre name.
    @MainActor static func label(seed: PodcastShow, shows: [PodcastShow]) async -> String {
        let fallback = seed.primaryGenreName ?? "Similar shows"
        guard AskLLM.status.available else { return fallback }
        let list = ([seed] + shows.prefix(6)).map { "- \($0.collectionName) (\($0.primaryGenreName ?? ""))" }.joined(separator: "\n")
        let out = try? await AskLLM.generate(instructions: "You name groups of podcasts. Reply with 2 to 4 words only, no quotes, no punctuation at the end.",
                                             prompt: "Name what these podcasts have in common, in 2-4 words (for example: Coptic sermons, Arabic health talk):\n\(list)",
                                             onText: { _ in })
        let line = (out ?? "").components(separatedBy: .newlines).first?.trimmingCharacters(in: CharacterSet(charactersIn: " \"'.*-")) ?? ""
        return line.isEmpty || line.count > 40 ? fallback : line
    }

    @MainActor static func group(for seed: PodcastShow, excluding: Set<Int>) async -> Group? {
        if let g = cache[seed.id] { return g }
        let shows = await similar(to: seed, excluding: excluding, limit: 12)
        guard !shows.isEmpty else { return nil }
        let g = Group(seed: seed, label: await label(seed: seed, shows: shows), shows: shows)
        cache[seed.id] = g
        return g
    }
}

// MARK: Episode transcript as rolling lyrics

@MainActor
final class EpisodeLyrics: ObservableObject {
    static let shared = EpisodeLyrics()
    enum Status: Equatable { case idle, loading, missing, downloading(Double), transcribing, failed(String) }

    @Published private(set) var status: [String: Status] = [:]
    @Published private(set) var timed: [String: [TranscriptSegment]] = [:]
    @Published private(set) var untimed: [String: [String]] = [:]
    private var arabic: [String: Bool] = [:]
    private var libLink: [String: String] = [:]

    private static func segments(_ lines: [AskLine]) -> [TranscriptSegment] {
        let ls = lines.filter { $0.start >= 0 }.sorted { $0.start < $1.start }
        return ls.enumerated().map { i, l in
            let next = i + 1 < ls.count ? ls[i + 1].start : l.start + 6
            return TranscriptSegment(start: l.start, duration: max(0.8, min(next - l.start, 20)), text: l.text)
        }
    }

    /// Called when an episode starts (streamed) or a downloaded episode plays / finishes downloading.
    func attach(_ t: Track) {
        if t.id.hasPrefix("stream-podcast-") {
            guard timed[t.id] == nil, untimed[t.id] == nil, status[t.id] != .loading else { return }
            let item = PodcastStore.shared.context(for: t)
            let meta = EpisodeMeta.lookup(location: t.location)
            guard let url = item?.ep.transcriptURL ?? meta?.transcriptURL else { status[t.id] = .missing; return }
            let type = item?.ep.transcriptType ?? meta?.transcriptType ?? ""
            let key = "lyr-" + t.id
            status[t.id] = .loading
            Task {
                var tr = AskTranscripts.cached(key)
                if tr == nil, !OfflineMode.isOn { tr = await AskTranscripts.fetchPublished(url, type: type); if let tr { AskTranscripts.store(tr, key: key) } }
                guard let tr else { status[t.id] = .missing; return }
                arabic[t.id] = tr.language == "ar"
                if tr.timed { timed[t.id] = Self.segments(tr.lines) } else { untimed[t.id] = tr.lines.map(\.text) }
                status[t.id] = .idle
                Player.shared.lyricsChanged()
            }
        } else if t.id.contains("/Podcasts/") || t.location.contains("/Podcasts/") {
            // downloaded episode: a timed published transcript replaces speech transcription
            guard t.captionSource != "published", status[t.id] != .loading, !OfflineMode.isOn,
                  let meta = EpisodeMeta.lookup(location: t.location), let url = meta.transcriptURL else { return }
            let type = meta.transcriptType
            if !(type.contains("vtt") || type.contains("srt") || type.contains("subrip") || type.contains("json") || url.pathExtension.lowercased() == "vtt" || url.pathExtension.lowercased() == "srt") { return }
            status[t.id] = .loading
            let id = t.id
            Task {
                defer { status[id] = .idle }
                guard let tr = await AskTranscripts.fetchPublished(url, type: type), tr.timed else { return }
                Transcriber.shared.adoptPublished(id, lines: Self.segments(tr.lines), arabic: tr.language == "ar")
                Player.shared.refreshCurrent()
            }
        }
    }

    /// The downloaded copy of a streamed episode, if any.
    func libraryCopy(_ t: Track) -> Track? {
        if let id = libLink[t.id], let l = Library.shared.track(id) { return l }
        guard let item = PodcastStore.shared.context(for: t) else { return nil }
        let file = Downloads.safe(item.ep.title)
        guard let l = Library.shared.tracks.first(where: { $0.id.contains("/Podcasts/") && $0.location.contains(file) }) else { return nil }
        libLink[t.id] = l.id
        return l
    }

    /// The track as Now Playing, the mini player and the Live Activity should show it: a streamed episode gets its
    /// published transcript (or its downloaded copy's transcription) as lyrics.
    func display(_ t: Track) -> Track {
        guard t.id.hasPrefix("stream-podcast-") else { return t }
        var x = t
        if let segs = timed[t.id], !segs.isEmpty {
            x.transcript = segs
            x.transcriptLanguage = arabic[t.id] == true ? Transcriber.arabicLocale : "en-US"
            x.captionSource = "published"
            return x
        }
        if let lines = untimed[t.id], !lines.isEmpty {
            // untimed text: spread over the episode by length (approximate)
            let dur = max(Player.shared.current?.id == t.id ? Player.shared.duration : 0, t.duration)
            if dur > 0 {
                let total = Double(max(lines.reduce(0) { $0 + $1.count }, 1))
                var at = 0.0
                x.transcript = lines.map { l in
                    let d = dur * Double(max(l.count, 1)) / total
                    defer { at += d }
                    return TranscriptSegment(start: at, duration: d, text: l)
                }
                x.transcriptLanguage = arabic[t.id] == true ? Transcriber.arabicLocale : "en-US"
                x.captionSource = "published-untimed"
            }
            return x
        }
        if let lib = libraryCopy(t), !lib.transcript.isEmpty {
            x.transcript = lib.transcript; x.words = lib.words; x.transcriptLanguage = lib.transcriptLanguage
            x.captionSource = lib.captionSource
            x.transcriptState = lib.transcriptState == .done ? .done : .running
        }
        return x
    }

    func state(_ t: Track) -> Status {
        if let lib = libraryCopy(t), lib.transcriptState == .running || lib.transcriptState == .queued { return .transcribing }
        return status[t.id] ?? .idle
    }

    /// "Transcribe": downloads the episode (the normal download), then Melodia's own transcriber writes the lyrics.
    func transcribe(_ t: Track) {
        if let lib = libraryCopy(t) {
            if lib.transcriptState != .done { Transcriber.shared.prioritize(lib.id) }
            status[t.id] = .transcribing
            return
        }
        guard let item = PodcastStore.shared.context(for: t) else {
            status[t.id] = .failed("Open this episode from its show page to transcribe it."); return
        }
        status[t.id] = .downloading(0)
        Downloads.shared.download(item.ep, show: item.show)
        let id = t.id
        Task {
            for _ in 0..<7200 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if let lib = libraryCopy(t) {
                    Transcriber.shared.prioritize(lib.id)
                    status[id] = .transcribing
                    return
                }
                if let p = Downloads.shared.progress[item.ep.id] { status[id] = .downloading(p) }
                else if !Downloads.shared.done.contains(item.ep.id) { status[id] = .failed("The download didn't finish. Check the connection and try again."); return }
            }
        }
    }
}

/// What the lyrics area shows for a streamed episode that has no words yet.
struct EpisodeLyricsPlaceholder: View {
    let track: Track
    @ObservedObject private var lyr = EpisodeLyrics.shared
    @ObservedObject private var transcriber = Transcriber.shared

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.quote").font(.largeTitle).opacity(0.6)
            switch lyr.state(track) {
            case .loading:
                ProgressView().tint(.white)
                Text("Loading the episode's transcript…").opacity(0.8)
            case .downloading(let p):
                ProgressView(value: p).frame(width: 200).tint(.white)
                Text("Downloading the episode to transcribe it…\nجاري تنزيل الحلقة لتفريغها").multilineTextAlignment(.center).opacity(0.8)
            case .transcribing:
                ProgressView(value: transcriber.progress).frame(width: 200).tint(.white)
                Text("Transcribing on your iPhone… words appear as they're ready.\nجاري التفريغ على الآيفون").multilineTextAlignment(.center).opacity(0.8)
            case .failed(let m):
                Text("Couldn't transcribe").font(.headline)
                Text(m).font(.subheadline).opacity(0.7).multilineTextAlignment(.center)
                Button("Try Again") { lyr.transcribe(track) }.buttonStyle(.bordered)
            case .idle, .missing:
                Text("No published transcript").font(.headline)
                Text("Melodia can download this episode and write its words here as it plays (English or Arabic).\nتقدر تنزّل الحلقة ويتكتب كلامها هنا وهي شغالة.")
                    .font(.subheadline).opacity(0.7).multilineTextAlignment(.center)
                Button { lyr.transcribe(track) } label: { Label("Transcribe · تفريغ", systemImage: "waveform.badge.mic") }.buttonStyle(.bordered)
            }
        }
        .padding(.horizontal)
        .frame(maxHeight: .infinity)
    }
}

// MARK: Tiles and rows

struct PodcastTile: View {
    let show: PodcastShow
    var size: CGFloat = 150
    @ObservedObject private var store = PodcastStore.shared
    var body: some View {
        NavigationLink { PodcastShowView(show: show) } label: {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    RemoteArtView(url: show.art, name: show.collectionName, size: size, corner: 10, initials: true)
                    if store.isFavorite(show) {
                        Image(systemName: "star.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                            .padding(6).background(Circle().fill(.black.opacity(0.55))).padding(6)
                    }
                }
                Text(show.collectionName).font(.subheadline.weight(.semibold)).lineLimit(2).frame(width: size, alignment: .leading)
                Text(show.author).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: size, alignment: .leading)
            }
            .frame(width: size)
        }
        .buttonStyle(.plain)
    }
}

/// An episode tile (Continue listening / New episodes): tap plays (and resumes).
struct EpisodeTile: View {
    let item: SavedEpisode
    @ObservedObject private var store = PodcastStore.shared
    var body: some View {
        Button { PodcastPlay.play(item) } label: {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .bottomLeading) {
                    RemoteArtView(url: item.show.art, name: item.show.collectionName, size: 150, corner: 10, initials: true)
                    if let f = store.fraction(item.ep.id) {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.3))
                                Capsule().fill(.white).frame(width: g.size.width * f)
                            }
                        }
                        .frame(height: 4).padding(8)
                    }
                    if store.isNew(item) { Circle().fill(.white).frame(width: 10, height: 10).padding(8).frame(maxHeight: .infinity, alignment: .top) }
                }
                .frame(width: 150, height: 150)
                Text(item.ep.title).font(.subheadline.weight(.semibold)).lineLimit(2).frame(width: 150, alignment: .leading)
                Text(store.leftText(item.ep.id) ?? item.show.collectionName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    .frame(width: 150, alignment: .leading)
            }
            .frame(width: 150)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { store.toggleBookmark(item) } label: { Label(store.isBookmarked(item.ep.id) ? "Remove Bookmark" : "Bookmark Episode", systemImage: "star") }
            Button { store.togglePlayed(item) } label: { Label(store.isPlayed(item.ep.id) ? "Mark as Unplayed" : "Mark as Played", systemImage: "checkmark.circle") }
        }
    }
}

/// One episode in a list: play, progress, new dot, bookmark star, Ask, download.
struct EpisodeRow: View {
    let ep: Episode
    let show: PodcastShow
    let onPlay: () -> Void
    var onAsk: (() -> Void)? = nil
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var dl = Downloads.shared
    @ObservedObject private var player = Player.shared

    var body: some View {
        let item = SavedEpisode(ep: ep, show: show)
        HStack(spacing: 10) {
            Button(action: onPlay) {
                HStack(spacing: 10) {
                    ZStack(alignment: .topLeading) {
                        Image(systemName: player.current?.id == PodcastPlay.streamID(ep) && player.isPlaying ? "speaker.wave.2.fill" : "play.circle.fill")
                            .font(.title2).foregroundStyle(.white)
                        if store.isNew(item) { Circle().fill(.white).frame(width: 8, height: 8).offset(x: -4, y: -2) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(ep.title).lineLimit(2).opacity(store.isPlayed(ep.id) ? 0.55 : 1)
                        HStack(spacing: 6) {
                            Text(ep.date).font(.caption).foregroundStyle(.secondary)
                            if store.isPlayed(ep.id) { Label("Played", systemImage: "checkmark").font(.caption).foregroundStyle(.secondary) }
                            else if let left = store.leftText(ep.id) { Text(left).font(.caption.weight(.semibold)) }
                            else if ep.duration > 0 { Text("\(max(1, Int(ep.duration / 60))) min").font(.caption).foregroundStyle(.secondary) }
                        }
                        if let f = store.fraction(ep.id) { ProgressView(value: f).tint(.white).frame(maxWidth: 160) }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(ep.title)")
            Button { store.toggleBookmark(item) } label: { Image(systemName: store.isBookmarked(ep.id) ? "star.fill" : "star").font(.title3) }
                .buttonStyle(.borderless).accessibilityLabel(store.isBookmarked(ep.id) ? "Remove bookmark" : "Bookmark episode")
            if let onAsk {
                Button(action: onAsk) { Image(systemName: "bubble.left.and.text.bubble.right").font(.title3) }
                    .buttonStyle(.borderless).accessibilityLabel("Ask this episode")
            }
            if dl.done.contains(ep.id) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
            } else if let p = dl.progress[ep.id] {
                ProgressView(value: p).frame(width: 44)
            } else {
                Button { dl.download(ep, show: show) } label: { Image(systemName: "arrow.down.circle").font(.title2) }
                    .buttonStyle(.borderless).accessibilityLabel("Download")
            }
        }
        .contextMenu {
            Button { store.togglePlayed(item) } label: { Label(store.isPlayed(ep.id) ? "Mark as Unplayed" : "Mark as Played", systemImage: "checkmark.circle") }
        }
    }
}

// MARK: Show page

struct PodcastShowView: View {
    let show: PodcastShow
    @ObservedObject private var store = PodcastStore.shared
    @State private var episodes: [Episode] = []
    @State private var loading = true
    @State private var oldestFirst = false
    @State private var shown = 100
    @State private var asking: Episode?
    @State private var similar: [PodcastShow]?
    @State private var similarLabel = ""

    var sorted: [Episode] { oldestFirst ? episodes.reversed() : episodes }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 12) {
                    RemoteArtView(url: show.art, name: show.collectionName, size: 220, corner: 14, initials: true)
                        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
                    Text(show.collectionName).font(.title2.bold()).multilineTextAlignment(.center)
                    Text([show.author, show.primaryGenreName ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button { store.toggleFollow(show, episodes: episodes) } label: {
                            Text(store.isFollowing(show) ? "Following" : "Follow").font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18).padding(.vertical, 8)
                                .background(Capsule().fill(store.isFollowing(show) ? Color.white : Color.clear))
                                .overlay(Capsule().stroke(Color.white.opacity(0.6)))
                                .foregroundStyle(store.isFollowing(show) ? Color.black : Color.white)
                        }
                        .buttonStyle(.plain)
                        Button { store.toggleFavorite(show) } label: {
                            Image(systemName: store.isFavorite(show) ? "star.fill" : "star").font(.title2).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(store.isFavorite(show) ? "Remove from favorite podcasts" : "Add to favorite podcasts")
                    }
                    HStack(spacing: 10) {
                        Button {
                            oldestFirst.toggle(); PodcastStore.setOldestFirst(show, oldestFirst); shown = 100
                        } label: {
                            Label(oldestFirst ? "Oldest first" : "Newest first", systemImage: "arrow.up.arrow.down").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        Button { PodcastPlay.play(Array(episodes.reversed()), show: show, startAt: 0) } label: {
                            Label("Play from first episode", systemImage: "play.fill").font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                        .disabled(episodes.isEmpty)
                    }
                    if !episodes.isEmpty {
                        Text("\(episodes.count) episodes").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                if let similar, !similar.isEmpty {
                    GalleryShelf(title: "Similar podcasts", items: similar) { s in PodcastTile(show: s, size: 120) }
                    if !similarLabel.isEmpty { Text(similarLabel).font(.caption).foregroundStyle(.secondary).padding(.horizontal) }
                }
                if loading { HStack { ProgressView(); Text(" Loading all episodes…").foregroundStyle(.secondary) }.padding() }
                let list = sorted
                ForEach(Array(list.prefix(shown).enumerated()), id: \.element.id) { i, ep in
                    EpisodeRow(ep: ep, show: show, onPlay: { PodcastPlay.play(list, show: show, startAt: i) }, onAsk: { asking = ep })
                        .padding(.horizontal).padding(.vertical, 10)
                    Divider().padding(.leading)
                }
                if list.count > shown {
                    Button("Show more (\(list.count - shown) more)") { shown += 100 }.frame(maxWidth: .infinity).padding()
                }
                Color.clear.frame(height: 90)
            }
        }
        .navigationTitle(show.collectionName)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $asking) { ep in AskEpisodeSheet(target: AskTarget.online(ep, show: show), onlineURL: ep.audioURL.absoluteString) }
        .refreshable { if let r = await PodcastFeed.load(show, all: true, force: true) { episodes = r.episodes } }
        .task {
            oldestFirst = PodcastStore.oldestFirst(show)
            defer { loading = false }
            if let r = await PodcastFeed.load(show, all: true) { episodes = r.episodes }
            if similar == nil, !OfflineMode.isOn {
                let excl = Set(store.follows.map(\.show.id))
                if let g = await PodcastRecommender.group(for: show, excluding: excl) {
                    similar = g.shows
                    similarLabel = g.label == (show.primaryGenreName ?? "") ? "" : g.label
                } else { similar = [] }
            }
        }
    }
}

// MARK: Gallery (Online › Podcasts)

struct PodcastGalleryView: View {
    @StateObject private var shelves = PodcastShelves.shared
    @ObservedObject private var store = PodcastStore.shared
    @State private var query = ""
    @State private var results: [PodcastShow]?
    @State private var searching = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search podcasts (English or عربي)", text: $query).submitLabel(.search)
                        .onSubmit { Task { await search() } }
                    if searching { ProgressView() }
                    if results != nil { Button { results = nil; query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) } }
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Theme.card)).padding(.horizontal).padding(.vertical, 6)
                if let results {
                    if results.isEmpty { Text("No podcasts found.").foregroundStyle(.secondary).padding() }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 16) {
                        ForEach(results) { PodcastTile(show: $0) }
                    }
                    .padding(.horizontal)
                }
                GalleryShelf(title: "Continue listening", items: store.continueListening) { EpisodeTile(item: $0) }
                if !store.newEpisodes.isEmpty {
                    GalleryShelf(title: store.newCount > 0 ? "New episodes · \(store.newCount)" : "New episodes", items: store.newEpisodes,
                                 seeAll: { AnyView(NewEpisodesList()) }) { EpisodeTile(item: $0) }
                }
                GalleryShelf(title: "Following", items: store.follows.map(\.show)) { PodcastTile(show: $0) }
                GalleryShelf(title: "Favorites", items: store.favorites) { PodcastTile(show: $0) }
                ForEach(shelves.forYou) { g in
                    VStack(alignment: .leading, spacing: 0) {
                        GalleryShelf(title: "Because you follow \(g.seed.collectionName)", items: g.shows) { PodcastTile(show: $0) }
                        Text("For you · \(g.label)").font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.top, 2)
                    }
                }
                ForEach(PodcastCatalog.shelves, id: \.0) { shelf in
                    GalleryShelf(title: shelf.0, items: shelves.shelves[shelf.0]) { PodcastTile(show: $0) }
                }
                Text("Downloaded episodes play offline and get live captions. Charts and search: Apple Podcasts directory.")
                    .font(.footnote).foregroundStyle(.secondary).padding()
                Color.clear.frame(height: 90)
            }
        }
        .refreshable { await store.refresh(force: true); shelves.loadForYou() }
        .onAppear { shelves.load(); shelves.loadForYou() }
        .task { await store.refresh() }
    }

    func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = nil; return }
        searching = true; defer { searching = false }
        results = await PodcastCatalog.search(q, country: Transcriber.looksArabic(q) ? "eg" : "us", limit: 30)
    }
}

struct NewEpisodesList: View {
    @ObservedObject private var store = PodcastStore.shared
    var body: some View {
        List {
            ForEach(store.newEpisodes) { e in
                HStack(spacing: 10) {
                    RemoteArtView(url: e.show.art, name: e.show.collectionName, size: 48, corner: 6, initials: true)
                    EpisodeRow(ep: e.ep, show: e.show, onPlay: { PodcastPlay.play(e) })
                }
            }
            Color.clear.frame(height: 60).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle("New episodes")
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Mark all seen") { store.markAllSeen() } } }
        .refreshable { await store.refresh(force: true) }
    }
}

// MARK: Library › Podcasts

struct LibraryPodcastsView: View {
    @ObservedObject private var store = PodcastStore.shared

    var body: some View {
        NavigationStackIfNeeded {
            List {
                if !store.continueListening.isEmpty {
                    Section {
                        GalleryShelf(title: "Continue listening", items: store.continueListening) { EpisodeTile(item: $0) }
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                if !store.favorites.isEmpty {
                    Section("Favorite shows") {
                        ForEach(store.favorites) { s in showLink(s) }
                            .onDelete { idx in idx.map { store.favorites[$0] }.forEach { store.toggleFavorite($0) } }
                    }
                }
                if !store.follows.isEmpty {
                    Section("Following") {
                        ForEach(store.follows.map(\.show)) { s in showLink(s) }
                    }
                }
                Section("Bookmarked episodes") {
                    if store.bookmarks.isEmpty {
                        Text("Tap the ☆ on an episode or in Now Playing to keep it here.").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(store.bookmarks) { e in
                        Button { PodcastPlay.play(e) } label: {
                            HStack(spacing: 12) {
                                RemoteArtView(url: e.show.art, name: e.show.collectionName, size: 48, corner: 6, initials: true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.ep.title).lineLimit(2)
                                    Text(store.leftText(e.ep.id) ?? e.show.collectionName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    if let f = store.fraction(e.ep.id) { ProgressView(value: f).tint(.white).frame(maxWidth: 160) }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "play.circle.fill").font(.title2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { store.removeBookmark(e.ep.id) } label: { Label("Remove", systemImage: "star.slash") }
                        }
                    }
                }
                if store.favorites.isEmpty && store.follows.isEmpty && store.bookmarks.isEmpty && store.continueListening.isEmpty {
                    Text("Star a show or follow it in Online › Podcasts and it appears here.").font(.footnote).foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 80).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            .listStyle(.insetGrouped)
        }
    }

    func showLink(_ s: PodcastShow) -> some View {
        NavigationLink { PodcastShowView(show: s) } label: {
            HStack(spacing: 12) {
                RemoteArtView(url: s.art, name: s.collectionName, size: 52, corner: 8, initials: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.collectionName).lineLimit(2)
                    Text(s.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

/// Library already sits in a NavigationStack; this just passes the content through.
struct NavigationStackIfNeeded<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// Now Playing › All episodes: the show's full list in a sheet.
struct AllEpisodesSheet: View {
    let show: PodcastShow
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            PodcastShowView(show: show)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
