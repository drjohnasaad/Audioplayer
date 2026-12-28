import SwiftUI

/// D. Curated radio: "Egypt (Arabic)" and "USA" from the Radio Browser directory (no key), a pinned "Featured Egypt"
/// list resolved by name at runtime (only stations the API returns with a working URL; no hard-coded streams),
/// genre chips, search, favorites and station logos. Plays through Player.playStream like other radio
/// (background audio, Lock Screen and car controls).
extension FreeMusic {
    static let radioHosts = ["https://de1.api.radio-browser.info", "https://de2.api.radio-browser.info", "https://fi1.api.radio-browser.info"]

    /// Raw Radio Browser query against the first host that answers.
    static func radioQuery(_ path: String, _ items: [URLQueryItem]) async -> [[String: Any]] {
        for h in radioHosts {
            guard var c = URLComponents(string: h + path) else { continue }
            c.queryItems = items
            if let u = c.url, let d = await get(u), let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] { return arr }
        }
        return []
    }

    /// Only what AVPlayer streams reliably: MP3, AAC / AAC+, or HLS.
    static func playable(_ s: [String: Any]) -> Bool {
        let codec = (s["codec"] as? String ?? "").uppercased()
        let hls = (s["hls"] as? Int ?? 0) == 1
        let ok = (s["lastcheckok"] as? Int ?? 1) == 1
        return ok && (hls || codec == "MP3" || codec == "AAC" || codec == "AAC+" || codec == "HE-AAC")
    }

    /// The stream URL to give AVPlayer. Some resolved URLs carry short-lived tokens (zeno.fm `zt=`); use the
    /// station's own URL then, which redirects to a fresh one.
    static func streamURL(_ s: [String: Any]) -> String? {
        let resolved = s["url_resolved"] as? String ?? "", raw = s["url"] as? String ?? ""
        if !resolved.isEmpty, !resolved.contains("zt=") { return resolved }
        return raw.isEmpty ? (resolved.isEmpty ? nil : resolved) : raw
    }

    static func stationTrack(_ s: [String: Any]) -> Track? {
        guard playable(s), let url = streamURL(s), let uuid = s["stationuuid"] as? String else { return nil }
        if ContentFilter.hides(s["name"] as? String, s["tags"] as? String) { return nil }
        let name = (s["name"] as? String ?? "Radio").trimmingCharacters(in: .whitespacesAndNewlines)
        let codec = (s["codec"] as? String ?? "").uppercased()
        let tags = (s["tags"] as? String ?? "").split(separator: ",").prefix(2).joined(separator: ", ")
        let place = [s["state"] as? String, s["country"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.prefix(1)
        let sub = (Array(place) + (tags.isEmpty ? [] : [tags])).joined(separator: " · ")
        var t = track(id: uuid, title: name, artist: sub.isEmpty ? "Internet radio" : sub, album: "Radio", url: url, live: true,
                      license: "Free-to-listen broadcast (rights stay with the station)", licenseURL: nil,
                      attribution: name, source: .radio, page: (s["homepage"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                      art: (s["favicon"] as? String).flatMap { $0.hasPrefix("http") ? $0 : nil })
        t.info?.format = (s["hls"] as? Int ?? 0) == 1 ? "HLS" : (codec.isEmpty ? nil : codec)
        if let br = s["bitrate"] as? Int, br > 0 { t.info?.bitrate = br * 1000 }
        return t
    }

    /// Popularity order: clicks, then votes.
    static func rank(_ arr: [[String: Any]]) -> [[String: Any]] {
        var seen = Set<String>()
        return arr.filter { seen.insert(($0["stationuuid"] as? String) ?? UUID().uuidString).inserted }
            .sorted { (($0["clickcount"] as? Int) ?? 0, ($0["votes"] as? Int) ?? 0) > (($1["clickcount"] as? Int) ?? 0, ($1["votes"] as? Int) ?? 0) }
    }

    static func country(_ cc: String, tags: [String] = [], names: [String] = [], search: String = "") async -> [Track] {
        let base = [URLQueryItem(name: "hidebroken", value: "true"), URLQueryItem(name: "order", value: "clickcount"),
                    URLQueryItem(name: "reverse", value: "true"), URLQueryItem(name: "limit", value: "80")]
        var all: [[String: Any]] = []
        if !search.isEmpty {
            all = await radioQuery("/json/stations/search", base + [URLQueryItem(name: "countrycode", value: cc), URLQueryItem(name: "name", value: search)])
        } else if tags.isEmpty && names.isEmpty {
            all = await radioQuery("/json/stations/bycountrycodeexact/\(cc)", base)
        } else {
            await withTaskGroup(of: [[String: Any]].self) { g in
                for tag in tags { g.addTask { await radioQuery("/json/stations/search", base + [URLQueryItem(name: "countrycode", value: cc), URLQueryItem(name: "tag", value: tag)]) } }
                for n in names { g.addTask { await radioQuery("/json/stations/search", base + [URLQueryItem(name: "countrycode", value: cc), URLQueryItem(name: "name", value: n)]) } }
                for await r in g { all += r }
            }
        }
        return rank(all).compactMap(stationTrack)
    }

    /// Featured Egypt: each name is looked up; the most-played station whose name really matches is kept, if any.
    static let featuredEgyptNames: [(query: String, match: [String])] = [
        ("Nogoum FM", ["nogoum fm"]), ("Nile FM", ["nile fm"]), ("Radio Masr", ["radio masr", "راديو مصر"]),
        ("Mega FM", ["mega fm"]), ("القرآن الكريم من القاهرة", ["القرآن الكريم من القاهرة", "egyptian quran"]),
        ("Radio Hits 88.2", ["radio hits 88.2", "hits 88.2"]), ("Nagham FM", ["nagham fm"]), ("9090", ["9090"])
    ]

    static func featuredEgypt() async -> [Track] {
        @Sendable func matches(_ name: String, _ keys: [String]) -> Bool {
            let n = name.lowercased()
            return keys.contains { k in
                guard let r = n.range(of: k.lowercased()) else { return false }
                // whole-word match so "Radio Masr" doesn't pick "Radio Masrawy"
                let after = r.upperBound < n.endIndex ? n[r.upperBound] : " "
                return !after.isLetter && !after.isNumber
            }
        }
        var out: [Int: Track] = [:]
        await withTaskGroup(of: (Int, Track?).self) { g in
            for (i, f) in featuredEgyptNames.enumerated() {
                g.addTask {
                    let arr = await radioQuery("/json/stations/search", [URLQueryItem(name: "name", value: f.query), URLQueryItem(name: "countrycode", value: "EG"),
                                                                        URLQueryItem(name: "hidebroken", value: "true"), URLQueryItem(name: "order", value: "clickcount"),
                                                                        URLQueryItem(name: "reverse", value: "true"), URLQueryItem(name: "limit", value: "10")])
                    let hit = rank(arr).first { matches(($0["name"] as? String) ?? "", f.match) && playable($0) }
                    return (i, hit.flatMap(stationTrack))
                }
            }
            for await (i, t) in g { if let t { out[i] = t } }
        }
        var seen = Set<String>()
        return out.keys.sorted().compactMap { out[$0] }.filter { seen.insert($0.id).inserted }
    }
}

/// Favorite stations, kept as Tracks in UserDefaults (shared with Auto-play in the Car).
@MainActor
final class RadioFavorites: ObservableObject {
    static let shared = RadioFavorites()
    @Published private(set) var stations: [Track] = []
    init() {
        if let d = UserDefaults.standard.data(forKey: "radioFavorites"), let s = try? JSONDecoder().decode([Track].self, from: d) { stations = s }
    }
    func contains(_ t: Track) -> Bool { stations.contains { $0.id == t.id } }
    func toggle(_ t: Track) {
        if contains(t) { stations.removeAll { $0.id == t.id } } else { stations.append(t) }
        if let d = try? JSONEncoder().encode(stations) { UserDefaults.standard.set(d, forKey: "radioFavorites") }
    }
}

struct RadioSectionsView: View {
    enum Region: String, CaseIterable, Identifiable { case egypt = "Egypt (Arabic)", usa = "USA", favorites = "Favorites", world = "World"; var id: String { rawValue } }
    struct Chip: Hashable { let label: String; let tags: [String]; let names: [String] }

    @State private var region: Region = .egypt
    @State private var chip: Chip?
    @State private var query = ""
    @State private var loading = false
    @State private var stations: [Track] = []
    @State private var featured: [Track] = []
    @State private var featuredLoaded = false
    @ObservedObject private var favs = RadioFavorites.shared

    var chips: [Chip] {
        switch region {
        case .egypt: return (ContentFilter.showIslamic ? [Chip(label: "Quran", tags: ["quran"], names: ["قرآن", "القرآن"])] : []) + [Chip(label: "News", tags: ["news"], names: []),
                             Chip(label: "Music", tags: ["music", "pop", "arabic music"], names: []), Chip(label: "Talk", tags: ["talk"], names: []),
                             Chip(label: "Christian/Coptic", tags: ["coptic", "christian"], names: ["coptic"])]
        case .usa: return [Chip(label: "Pop", tags: ["pop"], names: []), Chip(label: "Country", tags: ["country"], names: []),
                           Chip(label: "Jazz", tags: ["jazz"], names: []), Chip(label: "News", tags: ["news"], names: []),
                           Chip(label: "Christian", tags: ["christian"], names: [])]
        default: return []
        }
    }

    var body: some View {
        Group {
            Section {
                Picker("Region", selection: $region) { ForEach(Region.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                if region != .favorites {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(region == .world ? "Search stations worldwide" : "Search \(region.rawValue) stations", text: $query)
                            .onSubmit { load() }.submitLabel(.search).textInputAutocapitalization(.never)
                        if loading { ProgressView() }
                    }
                }
                if !chips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chipButton("All", selected: chip == nil) { chip = nil; query = ""; load() }
                            ForEach(chips, id: \.self) { c in chipButton(c.label, selected: chip == c) { chip = c; query = ""; load() } }
                        }
                    }
                }
            } footer: { Text("Free internet radio from the community Radio Browser directory (most played first). Only MP3, AAC and HLS streams are listed. Radio plays live and can't be saved.") }

            if region == .egypt && chip == nil && query.isEmpty && !featured.isEmpty {
                Section { rows(featured) } header: { Text("Featured Egypt") }
            }
            Section {
                let list = region == .favorites ? favs.stations : stations
                if list.isEmpty && !loading {
                    Text(region == .favorites ? "Tap the star on a station to keep it here." : "No stations found.").foregroundStyle(.secondary)
                }
                rows(list)
            } header: { Text(region == .favorites ? "Favorite stations" : (chip?.label ?? (query.isEmpty ? "Most played" : "Results"))) }
        }
        .onChange(of: region) { _ in chip = nil; query = ""; load() }
        .task { if stations.isEmpty { load() } }
    }

    @ViewBuilder func rows(_ list: [Track]) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.id) { i, t in
            HStack {
                StreamRow(track: t) { Player.shared.playStream(list, startAt: i); FreeMusic.countClick(t) }
                Button { favs.toggle(t) } label: { Image(systemName: favs.contains(t) ? "star.fill" : "star").foregroundStyle(.yellow) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(favs.contains(t) ? "Remove \(t.title) from favorites" : "Add \(t.title) to favorites")
            }
            .swipeActions { Button { favs.toggle(t) } label: { Label(favs.contains(t) ? "Unfavorite" : "Favorite", systemImage: "star") }.tint(.yellow) }
        }
    }

    func chipButton(_ label: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(selected ? Color.white : Theme.card)).foregroundStyle(selected ? Color.black : Color.white)
        }
        .buttonStyle(.plain)
    }

    func load() {
        let q = query.trimmingCharacters(in: .whitespaces)
        let r = region, c = chip
        guard r != .favorites else { return }
        loading = true
        Task {
            defer { loading = false }
            switch r {
            case .egypt, .usa:
                let cc = r == .egypt ? "EG" : "US"
                let res = await FreeMusic.country(cc, tags: c?.tags ?? [], names: c?.names ?? [], search: q)
                if region == r && chip == c { stations = res }
                if r == .egypt && !featuredLoaded { featuredLoaded = true; featured = await FreeMusic.featuredEgypt() }
            case .world:
                let res = await FreeMusic.radio(q.isEmpty ? .tag("arabic") : .name(q))
                if region == r { stations = res }
            case .favorites: break
            }
        }
    }
}
