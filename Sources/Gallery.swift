import SwiftUI
import UIKit

// MARK: - Remote cover images (catalog covers, station logos): memory + disk cache

/// Loads cover images from the catalogs' own URLs. Kept in memory (NSCache) and on disk (Caches/remote-art),
/// so shelves, Now Playing, the mini player and the Lock Screen share one copy and work offline once seen.
final class RemoteArt {
    static let shared = RemoteArt()
    private let memory = NSCache<NSString, UIImage>()
    private var failed = Set<String>()
    private let lock = NSLock()

    private var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("remote-art")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private func file(_ url: String) -> URL {
        var h: UInt64 = 1469598103934665603
        for b in url.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return dir.appendingPathComponent(String(h, radix: 36) + ".img")
    }

    func cached(_ url: String?) -> UIImage? {
        guard let url, !url.isEmpty else { return nil }
        if let m = memory.object(forKey: url as NSString) { return m }
        if let d = try? Data(contentsOf: file(url)), let img = UIImage(data: d) { memory.setObject(img, forKey: url as NSString); return img }
        return nil
    }

    func hasFailed(_ url: String) -> Bool { lock.lock(); defer { lock.unlock() }; return failed.contains(url) }

    /// The image, from cache or the network; nil when there is none or it can't be drawn (e.g. SVG favicons).
    func load(_ url: String?) async -> UIImage? {
        guard let url, !url.isEmpty else { return nil }
        if let c = cached(url) { return c }
        if hasFailed(url) || OfflineMode.isOn { return nil }   // offline: cached covers only, nothing marked as failed
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u); req.timeoutInterval = 15
        req.setValue(FreeMusic.ua, forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req), ((r as? HTTPURLResponse)?.statusCode ?? 200) < 400,
              let img = UIImage(data: d), img.size.width >= 16 else {
            lock.lock(); failed.insert(url); lock.unlock(); return nil
        }
        try? d.write(to: file(url))
        memory.setObject(img, forKey: url as NSString)
        return img
    }

    /// Raw bytes for saving a cover with a download.
    func data(_ url: String?) async -> Data? {
        guard let img = await load(url) else { return nil }
        return img.jpegData(compressionQuality: 0.9)
    }
}

/// Two-letter initials of a name (any script).
func melodiaInitials(_ name: String) -> String {
    let words = name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    if words.isEmpty { return "♪" }
    if words.count == 1 { return String(words[0].prefix(2)).uppercased() }
    return (String(words[0].prefix(1)) + String(words[1].prefix(1))).uppercased()
}

/// Stable dark gradient per name, skipping greens (the app has no green).
func melodiaTileColors(_ name: String) -> [Color] {
    var h: UInt64 = 1469598103934665603
    for b in name.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    var hue = Double(h % 360)
    if hue >= 80 && hue <= 170 { hue += 120 }
    hue = hue.truncatingRemainder(dividingBy: 360) / 360
    return [Color(hue: hue, saturation: 0.45, brightness: 0.45), Color(hue: (hue + 0.1).truncatingRemainder(dividingBy: 1), saturation: 0.35, brightness: 0.14)]
}

/// Cover from a URL with a generated tile until it loads or when it truly has none.
/// `logo`: station logo, drawn whole and centered on a dark tile; the fallback shows the station's initials.
struct RemoteArtView: View {
    let url: String?
    let name: String
    var size: CGFloat
    var corner: CGFloat = 8
    var logo = false
    /// Cover art whose fallback tile shows the name's initials (podcasts) instead of a note.
    var initials = false
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                if logo {
                    Theme.card
                    Image(uiImage: image).resizable().scaledToFit().padding(size * 0.12)
                } else {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            } else {
                LinearGradient(colors: melodiaTileColors(name), startPoint: .topLeading, endPoint: .bottomTrailing)
                if logo || initials {
                    Text(melodiaInitials(name)).font(.system(size: size * 0.3, weight: .bold)).foregroundStyle(.white.opacity(0.92))
                } else {
                    Image(systemName: "music.note").font(.system(size: size * 0.32, weight: .medium)).foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .task(id: url) { image = RemoteArt.shared.cached(url); if image == nil { image = await RemoteArt.shared.load(url) } }
    }
}

// MARK: - Shelves

struct GalleryShelf<Item: Identifiable, Tile: View>: View {
    let title: String
    let items: [Item]?          // nil = loading
    var seeAll: (() -> AnyView)? = nil
    @ViewBuilder let tile: (Item) -> Tile

    var body: some View {
        if let items, items.isEmpty { EmptyView() } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title).font(.title3.bold()).lineLimit(1)
                    Spacer()
                    if let seeAll, let items, !items.isEmpty {
                        NavigationLink { seeAll() } label: { Text("See all").font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        if let items { ForEach(items) { tile($0) } }
                        else { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 8).fill(Theme.card).frame(width: 150, height: 150) } }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.top, 10)
        }
    }
}

struct CoverTile: View {
    let art: String?
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RemoteArtView(url: art, name: title, size: 150, corner: 10)
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).frame(width: 150, alignment: .leading)
            if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 150, alignment: .leading) }
        }
        .frame(width: 150)
    }
}

// MARK: - Free Music gallery

/// An album / book / playlist screen's source.
struct FmCollection: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let art: String?
    let about: String
    let page: String?
    enum Kind: Hashable { case archive(FreeMusic.ArchiveItem), book(FreeMusic.Book), tracks([String]) }
    let kind: Kind
    var preset: [Track] = []
    static func == (a: FmCollection, b: FmCollection) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    static func archive(_ a: FreeMusic.ArchiveItem) -> FmCollection {
        FmCollection(id: "ia:" + a.id, title: a.title, subtitle: a.creator, art: "https://archive.org/services/img/\(a.id)",
                     about: "Internet Archive · " + (FreeMusic.licenseName(a.licenseURL) ?? "licence on item page"),
                     page: "https://archive.org/details/\(a.id)", kind: .archive(a))
    }
    static func book(_ b: FreeMusic.Book) -> FmCollection {
        FmCollection(id: "lv:" + b.id, title: b.title, subtitle: b.author, art: b.art,
                     about: ["LibriVox", b.total, "Public Domain"].filter { !$0.isEmpty }.joined(separator: " · "), page: b.page, kind: .book(b))
    }
    static func mix(_ title: String, _ tracks: [Track]) -> FmCollection {
        FmCollection(id: "cc:" + title, title: title, subtitle: "ccMixter", art: tracks.first?.info?.artworkURL,
                     about: "Creative Commons music from ccMixter. Credit the artist when you reuse it.", page: "https://ccmixter.org",
                     kind: .tracks(tracks.map(\.id)), preset: tracks)
    }
}

@MainActor
final class FreeMusicShelves: ObservableObject {
    static let shared = FreeMusicShelves()
    static let archiveShelves = [("Popular on the Archive", "music"), ("Jazz 78s", "jazz"), ("Hymns & Worship", "hymn"),
                                 ("Classical", "classical"), ("Arabic", "arabic"), ("Live Concerts", "grateful dead")]
    static let mixShelves = [("Chill", "chill"), ("Worship", "worship"), ("Instrumental", "instrumental"), ("Piano", "piano"), ("Ambient", "ambient"), ("Hip hop", "hip_hop")]
    /// Christian shelves: full Internet Archive queries (most downloaded first).
    static let christianShelves: [(String, String)] = [
        ("Coptic Hymns", "(subject:(coptic) OR title:(coptic) OR subject:(tasbeha) OR title:(tasbeha) OR title:(\"coptic hymns\") OR title:(\"coptic orthodox\") OR title:(\"الألحان القبطية\") OR title:(تسبحة) OR subject:(تسبحة) OR title:(ألحان) OR subject:(\"coptic orthodox\")) AND mediatype:audio"),
        ("Arabic Christian Praise · ترانيم", "(title:(ترانيم) OR subject:(ترانيم) OR title:(ترنيمة) OR title:(taraneem) OR subject:(taraneem) OR subject:(\"arabic christian\") OR title:(\"arabic christian\") OR title:(\"arabic worship\")) AND mediatype:audio"),
        ("Christian & Gospel", "(subject:(gospel) OR subject:(hymns) OR subject:(\"christian music\") OR subject:(worship)) AND mediatype:audio AND (licenseurl:*creativecommons* OR licenseurl:*publicdomain* OR collection:78rpm OR collection:georgeblood)"),
    ]
    @Published var christian: [String: [FreeMusic.ArchiveItem]] = [:]
    @Published var arabicBooks: [AudiobookItem]?
    @Published var archive: [String: [FreeMusic.ArchiveItem]] = [:]
    @Published var mixes: [String: [Track]] = [:]
    @Published var books: [FreeMusic.Book]?
    private var started = false

    func load() {
        guard !started else { return }
        started = true
        for (t, q) in Self.archiveShelves { Task { archive[t] = await FreeMusic.archiveSearch(q, popular: true) } }
        for (t, q) in Self.christianShelves { Task { christian[t] = await FreeMusic.archiveQuery(q, popular: true) } }
        Task { arabicBooks = await Audiobooks.archive("ar", "") }
        for (t, tag) in Self.mixShelves { Task { mixes[t] = await FreeMusic.ccmixter(search: "", tags: tag) } }
        Task {
            var all: [FreeMusic.Book] = []
            for q in ["bible", "alice", "sherlock", "pilgrim"] { all += await FreeMusic.librivox(q).prefix(6) }
            var seen = Set<String>(); books = all.filter { seen.insert($0.id).inserted }
        }
    }
}

struct IdentifiedTrack: Identifiable { let t: Track; var id: String { t.id } }

struct FreeMusicGalleryView: View {
    @StateObject private var shelves = FreeMusicShelves.shared
    @EnvironmentObject var player: Player
    @State private var query = ""
    @State private var searched = ""
    @State private var sArchive: [FreeMusic.ArchiveItem]?
    @State private var sMix: [Track]?
    @State private var sBooks: [FreeMusic.Book]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free and legal: Internet Archive, ccMixter and LibriVox. Stream it, or save it to your library.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search free music and audiobooks", text: $query).submitLabel(.search)
                        .textInputAutocapitalization(.never).onSubmit { searched = query.trimmingCharacters(in: .whitespaces) }
                    if !query.isEmpty { Button { query = ""; searched = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) } }
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Theme.card)).padding(.horizontal).padding(.vertical, 6)

                if !searched.isEmpty {
                    GalleryShelf(title: "Albums", items: sArchive) { a in tile(.archive(a)) }
                    GalleryShelf(title: "Creative Commons tracks", items: sMix?.map { IdentifiedTrack(t: $0) }) { it in mixTile(it.t, in: sMix ?? [], name: "“\(searched)” on ccMixter") }
                    GalleryShelf(title: "Audiobooks", items: sBooks) { b in tile(.book(b)) }
                    if sArchive?.isEmpty == true && sMix?.isEmpty == true && sBooks?.isEmpty == true {
                        Text("Nothing found for “\(searched)”.").foregroundStyle(.secondary).padding()
                    }
                } else {
                    let a0 = FreeMusicShelves.archiveShelves[0].0, m0 = FreeMusicShelves.mixShelves[0].0
                    GalleryShelf(title: a0, items: shelves.archive[a0]) { a in tile(.archive(a)) }
                    ForEach(FreeMusicShelves.christianShelves, id: \.0) { s in
                        GalleryShelf(title: s.0, items: shelves.christian[s.0]) { a in tile(.archive(a)) }
                    }
                    mixShelf(m0)
                    GalleryShelf(title: "Audiobooks", items: shelves.books) { b in tile(.book(b)) }
                    GalleryShelf(title: "Arabic Audiobooks · كتب صوتية", items: shelves.arabicBooks) { b in
                        NavigationLink { AudiobookView(item: b) } label: { CoverTile(art: b.art, title: b.title, subtitle: b.author) }.buttonStyle(.plain)
                    }
                    ForEach(Array(FreeMusicShelves.archiveShelves.dropFirst().enumerated()), id: \.offset) { i, s in
                        GalleryShelf(title: s.0, items: shelves.archive[s.0]) { a in tile(.archive(a)) }
                        if i + 1 < FreeMusicShelves.mixShelves.count { mixShelf(FreeMusicShelves.mixShelves[i + 1].0) }
                    }
                }
                Color.clear.frame(height: 90)
            }
        }
        .onAppear { shelves.load() }
        .task(id: searched) {
            guard !searched.isEmpty else { return }
            sArchive = nil; sMix = nil; sBooks = nil
            let q = searched
            async let a = FreeMusic.archiveSearch(q)
            async let m = FreeMusic.ccmixter(search: q, tags: "")
            async let b = FreeMusic.librivox(q)
            sArchive = await a; sMix = await m; sBooks = await b
        }
    }

    func tile(_ c: FmCollection) -> some View {
        NavigationLink { FmCollectionView(collection: c) } label: { CoverTile(art: c.art, title: c.title, subtitle: c.subtitle) }.buttonStyle(.plain)
    }

    func mixShelf(_ title: String) -> some View {
        let name = "\(title) · Creative Commons"
        let list = shelves.mixes[title]
        return GalleryShelf(title: name, items: list?.map { IdentifiedTrack(t: $0) },
                            seeAll: { AnyView(FmCollectionView(collection: .mix(name, list ?? []))) }) { it in mixTile(it.t, in: list ?? [], name: name) }
    }

    func mixTile(_ t: Track, in list: [Track], name: String) -> some View {
        NavigationLink { FmCollectionView(collection: .mix(name, list), autoplay: list.firstIndex(where: { $0.id == t.id })) } label: {
            CoverTile(art: t.info?.artworkURL, title: t.title, subtitle: t.artist)
        }.buttonStyle(.plain)
    }
}

/// Album / book / playlist: big header art, Play / Shuffle, track list with download progress.
struct FmCollectionView: View {
    let collection: FmCollection
    var autoplay: Int? = nil
    @EnvironmentObject var player: Player
    @ObservedObject private var downloads = FreeDownloads.shared
    @State private var tracks: [Track]?

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Spacer(); RemoteArtView(url: collection.art ?? tracks?.first?.info?.artworkURL, name: collection.title, size: 230, corner: 12); Spacer() }
                    .shadow(radius: 12)
                Text(collection.title).font(.title2.bold()).lineLimit(3)
                if !collection.subtitle.isEmpty { Text(collection.subtitle).font(.subheadline.weight(.semibold)) }
                Text(collection.about).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { if let t = tracks, !t.isEmpty { player.playStream(t, startAt: 0) } } label: { Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button { if let t = tracks?.shuffled(), !t.isEmpty { player.playStream(t, startAt: 0) } } label: { Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black).disabled((tracks ?? []).isEmpty)
                if let p = collection.page, let u = URL(string: p) { Link("Open source page", destination: u).font(.caption) }
            }
            .listRowBackground(LinearGradient(colors: [melodiaTileColors(collection.title)[0].opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
            .listRowSeparator(.hidden)

            if tracks == nil { ProgressView().frame(maxWidth: .infinity) }
            else if tracks!.isEmpty { Text("No playable MP3 files here.").foregroundStyle(.secondary) }
            ForEach(Array((tracks ?? []).enumerated()), id: \.element.id) { i, t in
                StreamRow(track: t) { player.playStream(tracks ?? [], startAt: i) }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle(collection.subtitle == "ccMixter" ? "ccMixter" : "Free Music")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard tracks == nil else { return }
            switch collection.kind {
            case .archive(let a): tracks = await FreeMusic.archiveFiles(a)
            case .book(let b): tracks = await FreeMusic.chapters(b)
            case .tracks: tracks = collection.preset
            }
            if let i = autoplay, let t = tracks, t.indices.contains(i), player.current?.id != t[i].id { player.playStream(t, startAt: i) }
        }
        .alert(downloads.message ?? "", isPresented: Binding(get: { downloads.message != nil }, set: { if !$0 { downloads.message = nil } })) { Button("OK", role: .cancel) {} }
    }
}

// MARK: - Radio gallery

@MainActor
final class RadioShelves: ObservableObject {
    static let shared = RadioShelves()
    @Published var shelves: [String: [Track]] = [:]
    static var order: [String] { ["Featured Egypt", "Coptic & Christian Radio", "Egypt (Arabic)", "USA"] + (ContentFilter.showIslamic ? ["Quran"] : []) + ["News"] }
    private var started = false

    static func load(_ title: String) async -> [Track] {
        switch title {
        case "Featured Egypt": return await FreeMusic.featuredEgypt()
        case "Egypt (Arabic)": return await FreeMusic.country("EG")
        case "USA": return await FreeMusic.country("US")
        case "Quran": return await FreeMusic.country("EG", tags: ["quran"], names: ["قرآن", "القرآن"])
        case "News":
            async let eg = FreeMusic.country("EG", tags: ["news"])
            async let us = FreeMusic.country("US", tags: ["news"])
            return Array(await eg.prefix(25)) + Array(await us.prefix(25))
        case "Coptic & Christian Radio":
            // Egypt first, then the USA, then anywhere; one copy of each station.
            async let eg = FreeMusic.country("EG", tags: ["coptic", "christian", "gospel", "worship"], names: ["coptic", "قبطي", "ترانيم"])
            async let us = FreeMusic.country("US", tags: ["coptic", "christian", "gospel", "worship"], names: ["coptic"])
            async let world = FreeMusic.radio(.tag("coptic"))
            var seen = Set<String>()
            return (Array(await eg.prefix(30)) + Array(await world.prefix(15)) + Array(await us.prefix(30))).filter { seen.insert($0.id).inserted }
        default: return []
        }
    }

    func load() {
        guard !started else { return }
        started = true
        for t in Self.order { Task { shelves[t] = await Self.load(t) } }
    }
}

struct StationTile: View {
    let track: Track
    let list: [Track]
    @EnvironmentObject var player: Player
    @ObservedObject private var favs = RadioFavorites.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topTrailing) {
                RemoteArtView(url: track.info?.artworkURL, name: track.title, size: 140, corner: 10, logo: true)
                Button { favs.toggle(track) } label: {
                    Image(systemName: favs.contains(track) ? "heart.fill" : "heart").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white).frame(width: 30, height: 30).background(Circle().fill(.black.opacity(0.55)))
                }
                .buttonStyle(.plain).padding(6)
                .accessibilityLabel(favs.contains(track) ? "Remove \(track.title) from favorites" : "Add \(track.title) to favorites")
            }
            Text(track.title).font(.subheadline.weight(player.current?.id == track.id ? .bold : .semibold)).lineLimit(1).frame(width: 140, alignment: .leading)
            Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 140, alignment: .leading)
        }
        .frame(width: 140)
        .contentShape(Rectangle())
        .onTapGesture { if let i = list.firstIndex(where: { $0.id == track.id }) { player.playStream(list, startAt: i); FreeMusic.countClick(track) } }
        .onLongPressGesture { favs.toggle(track); UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    }
}

struct RadioGalleryView: View {
    @StateObject private var shelves = RadioShelves.shared
    @ObservedObject private var favs = RadioFavorites.shared
    @State private var query = ""
    @State private var region = "Egypt (Arabic)"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free live radio from the Radio Browser directory, most played first. Tap to play; hold or tap the heart to keep a station.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search \(region) stations", text: $query).submitLabel(.search).textInputAutocapitalization(.never)
                }
                .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Theme.card)).padding(.horizontal).padding(.vertical, 6)
                Picker("Region", selection: $region) { ForEach(["Egypt (Arabic)", "USA", "World"], id: \.self) { Text($0).tag($0) } }
                    .pickerStyle(.segmented).padding(.horizontal)
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    NavigationLink { StationListView(title: "“\(query)” in \(region)", region: region, query: query) } label: {
                        Label("Search “\(query)”", systemImage: "magnifyingglass").padding(.horizontal).padding(.top, 8)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(chips, id: \.0) { c in
                            NavigationLink { StationListView(title: "\(c.0) · \(region)", region: region, tags: c.1, names: c.2) } label: {
                                Text(c.0).font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Capsule().stroke(Color.white.opacity(0.35))).foregroundStyle(.white)
                            }
                        }
                    }
                    .padding(.horizontal).padding(.vertical, 6)
                }
                if !favs.stations.isEmpty {
                    GalleryShelf(title: "Favorites", items: favs.stations.map { IdentifiedTrack(t: $0) },
                                 seeAll: { AnyView(StationListView(title: "Favorites", region: "Favorites")) }) { it in StationTile(track: it.t, list: favs.stations) }
                }
                ForEach(RadioShelves.order, id: \.self) { title in
                    let list = shelves.shelves[title]
                    GalleryShelf(title: title, items: list?.map { IdentifiedTrack(t: $0) },
                                 seeAll: { AnyView(StationListView(title: title, preset: list ?? [])) }) { it in StationTile(track: it.t, list: list ?? []) }
                }
                Color.clear.frame(height: 90)
            }
        }
        .onAppear { shelves.load() }
    }

    var chips: [(String, [String], [String])] {
        switch region {
        case "Egypt (Arabic)": return (ContentFilter.showIslamic ? [("Quran", ["quran"], ["قرآن", "القرآن"])] : []) + [("News", ["news"], []), ("Music", ["music", "pop", "arabic music"], []),
                                       ("Talk", ["talk"], []), ("Coptic/Christian", ["coptic", "christian"], ["coptic"])]
        case "USA": return [("Pop", ["pop"], []), ("Country", ["country"], []), ("Jazz", ["jazz"], []), ("News", ["news"], []), ("Christian", ["christian"], [])]
        default: return []
        }
    }
}

/// Full station list behind a shelf, chip or search; swipe right to favorite (left removes in Favorites).
struct StationListView: View {
    let title: String
    var region: String = ""
    var tags: [String] = []
    var names: [String] = []
    var query: String = ""
    var preset: [Track] = []
    @EnvironmentObject var player: Player
    @ObservedObject private var favs = RadioFavorites.shared
    @State private var list: [Track]?

    var shown: [Track]? { region == "Favorites" ? favs.stations : list }

    var body: some View {
        List {
            if shown == nil { ProgressView().frame(maxWidth: .infinity) }
            else if shown!.isEmpty { Text("No stations found.").foregroundStyle(.secondary) }
            ForEach(Array((shown ?? []).enumerated()), id: \.element.id) { i, t in
                HStack(spacing: 12) {
                    RemoteArtView(url: t.info?.artworkURL, name: t.title, size: 52, corner: 6, logo: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).fontWeight(player.current?.id == t.id ? .bold : .regular).lineLimit(1)
                        Text(t.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Button { favs.toggle(t) } label: { Image(systemName: favs.contains(t) ? "heart.fill" : "heart").foregroundStyle(.white) }.buttonStyle(.borderless)
                }
                .contentShape(Rectangle())
                .onTapGesture { player.playStream(shown ?? [], startAt: i); FreeMusic.countClick(t) }
                .onLongPressGesture { favs.toggle(t) }
                .swipeActions(edge: .leading) {
                    Button { favs.toggle(t) } label: { Label(favs.contains(t) ? "Unfavorite" : "Favorite", systemImage: favs.contains(t) ? "heart.slash" : "heart") }.tint(.white.opacity(0.35))
                }
                .swipeActions(edge: .trailing) {
                    if region == "Favorites" {
                        Button(role: .destructive) { favs.toggle(t) } label: { Label("Remove", systemImage: "heart.slash") }
                    }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard list == nil, region != "Favorites" else { return }
            if !preset.isEmpty { list = preset; return }
            let q = query.trimmingCharacters(in: .whitespaces)
            switch region {
            case "World": list = await FreeMusic.radio(q.isEmpty ? .tag("arabic") : .name(q))
            case "USA": list = await FreeMusic.country("US", tags: tags, names: names, search: q)
            default: list = await FreeMusic.country("EG", tags: tags, names: names, search: q)
            }
        }
    }
}
