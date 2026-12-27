import SwiftUI
import AVFoundation
import MediaPlayer

/// Song Info: embedded tags (common + ID3 + iTunes atoms), the Music library's own fields, file format
/// details, then free online gap-filling from the iTunes Search API and MusicBrainz (composer / lyricist
/// through work relations). Results are cached in `Track.info`.
@MainActor
final class SongInfoService: ObservableObject {
    static let shared = SongInfoService()
    @Published private(set) var working = Set<String>()

    static var onlineLookup: Bool { UserDefaults.standard.object(forKey: "creditsOnline") as? Bool ?? true }
    static let userAgent = "Melodia/3.0 ( https://github.com/drjohnasaad/Melodia )"

    func load(_ id: String, force: Bool = false, online: Bool = true) {
        guard !working.contains(id), let t = Library.shared.track(id) else { return }
        if !force, let i = t.info, i.format != nil, (i.onlineChecked == true || !Self.onlineLookup || !online) { return }
        working.insert(id)
        Task {
            defer { working.remove(id) }
            var info = force ? SongInfo() : (t.info ?? SongInfo())
            var sources = Set(info.sources ?? [])
            var fixes: (album: String?, genre: String?) = (nil, nil)
            if let resolved = Library.shared.resolveURL(for: t) {
                let local = await Self.readLocal(resolved.0, track: t)
                resolved.1()
                info.merge(local.0)
                if !local.1.isEmpty { sources.insert(local.1) }
            }
            if t.source == .musicLibrary, let pid = t.persistentID, let m = Self.mediaItem(pid) {
                info.composer = info.composer ?? m.composer.nonEmpty
                info.albumArtist = info.albumArtist ?? m.albumArtist.nonEmpty
                info.genre = info.genre ?? m.genre.nonEmpty
                if info.year == nil, let y = m.value(forProperty: "year") as? Int, y > 0 { info.year = String(y) }
                if info.year == nil, let d = m.releaseDate { info.year = String(Calendar.current.component(.year, from: d)) }
                if info.trackNumber == nil, m.albumTrackNumber > 0 { info.trackNumber = String(m.albumTrackNumber) }
                sources.insert("Music library")
            }
            if online && Self.onlineLookup && info.onlineChecked != true {
                let title = Artwork.clean(t.title), artist = Artwork.mainArtist(t)
                if let it = await Self.itunes(title: title, artist: artist) {
                    sources.insert("iTunes")
                    if info.year == nil { info.year = it.year }
                    if info.genre == nil { info.genre = it.genre }
                    if info.trackNumber == nil { info.trackNumber = it.trackNumber }
                    info.iTunesAlbum = it.album; info.iTunesArtist = it.artist
                    if t.album.isEmpty || t.album == "Documents" || t.album == "Downloads" { fixes.album = it.album }
                    if t.genre.isEmpty { fixes.genre = it.genre }
                }
                if info.composer == nil || info.lyricist == nil, !title.isEmpty {
                    let mb = await MusicBrainz.shared.credits(title: title, artist: artist, duration: t.duration)
                    if mb.composer != nil || mb.lyricist != nil { sources.insert("MusicBrainz") }
                    info.composer = info.composer ?? mb.composer
                    info.lyricist = info.lyricist ?? mb.lyricist
                    if info.year == nil { info.year = mb.year }
                }
                info.onlineChecked = true
            }
            info.sources = Array(sources).sorted()
            let done = info
            Library.shared.update(id) { tr in
                tr.info = done
                if let a = fixes.album, !a.isEmpty { tr.album = a }
                if let g = fixes.genre, !g.isEmpty { tr.genre = g }
            }
            Library.shared.save()
        }
    }

    static func mediaItem(_ pid: UInt64) -> MPMediaItem? {
        let q = MPMediaQuery.songs()
        q.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: pid), forProperty: MPMediaItemPropertyPersistentID))
        return q.items?.first
    }

    /// Tags + format. Returns the info and the source label.
    nonisolated static func readLocal(_ url: URL, track: Track) async -> (SongInfo, String) {
        var i = SongInfo()
        let asset = AVURLAsset(url: url)
        var any = false
        let items = (try? await asset.load(.metadata)) ?? []
        for item in items {
            let key = item.identifier?.rawValue ?? ""
            var v = (try? await item.load(.stringValue))?.trimmingCharacters(in: .whitespacesAndNewlines)
            if v == nil, key.hasSuffix("trkn") || key.hasSuffix("TRCK"), let d = try? await item.load(.dataValue), d.count >= 4 {
                v = String(Int(d[2]) << 8 | Int(d[3]))
            }
            guard let val = v, !val.isEmpty else { continue }
            switch key {
            case "id3/TCOM", "itsk/%A9wrt", "itsk/©wrt":
                i.composer = i.composer ?? val; any = true
            case "id3/TEXT":
                i.lyricist = i.lyricist ?? val; any = true
            case "id3/TPE2", "itsk/aART":
                i.albumArtist = i.albumArtist ?? val; any = true
            case "id3/TYER", "id3/TDRC", "id3/TDOR", "itsk/%A9day", "itsk/©day", "common/creationDate":
                if i.year == nil, let y = val.range(of: #"\d{4}"#, options: .regularExpression) { i.year = String(val[y]); any = true }
            case "id3/TRCK", "itsk/trkn":
                i.trackNumber = i.trackNumber ?? val.components(separatedBy: "/").first; any = true
            case "id3/TCON", "itsk/%A9gen", "itsk/©gen", "common/type":
                i.genre = i.genre ?? val; any = true
            default:
                if key.hasSuffix("wrt") { i.composer = i.composer ?? val; any = true }
                if key.hasSuffix("day") && i.year == nil, let y = val.range(of: #"\d{4}"#, options: .regularExpression) { i.year = String(val[y]) }
            }
        }
        if let tr = try? await asset.loadTracks(withMediaType: .audio).first {
            if let rate = try? await tr.load(.estimatedDataRate), rate > 0 { i.bitrate = Int(rate) }
            if let descs = try? await tr.load(.formatDescriptions), let f = descs.first,
               let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                i.sampleRate = asbd.mSampleRate
                i.channels = Int(asbd.mChannelsPerFrame)
                i.format = formatName(asbd.mFormatID, ext: url.pathExtension)
            }
        }
        if i.format == nil { i.format = url.pathExtension.isEmpty ? nil : url.pathExtension.uppercased() }
        if url.isFileURL, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { i.fileSize = Int64(size) }
        return (i, any ? "file tags" : "")
    }

    nonisolated static func formatName(_ id: AudioFormatID, ext: String) -> String {
        switch id {
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: return "AAC (\(ext.uppercased()))"
        case kAudioFormatAppleLossless: return "Apple Lossless (ALAC)"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatLinearPCM: return "PCM (\(ext.uppercased()))"
        case kAudioFormatOpus: return "Opus"
        case kAudioFormatAC3: return "AC-3"
        default: return ext.isEmpty ? "Audio" : ext.uppercased()
        }
    }

    struct ITunesHit { let album: String?; let artist: String?; let year: String?; let genre: String?; let trackNumber: String? }

    nonisolated static func itunes(title: String, artist: String) async -> ITunesHit? {
        struct R: Decodable { struct I: Decodable { let trackName: String?; let artistName: String?; let collectionName: String?
            let releaseDate: String?; let primaryGenreName: String?; let trackNumber: Int? }; let results: [I]? }
        guard !title.isEmpty, var c = URLComponents(string: "https://itunes.apple.com/search") else { return nil }
        c.queryItems = [URLQueryItem(name: "term", value: "\(artist) \(title)".trimmingCharacters(in: .whitespaces)),
                        URLQueryItem(name: "entity", value: "song"), URLQueryItem(name: "limit", value: "8")]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(R.self, from: data) else { return nil }
        let best = (r.results ?? []).map { item -> (R.I, Double) in
            let ts = Artwork.similarity(title, item.trackName ?? "")
            let asim = artist.isEmpty ? 0.5 : Artwork.similarity(artist, item.artistName ?? "")
            return (item, ts * 0.65 + asim * 0.35)
        }.max { $0.1 < $1.1 }
        guard let (b, score) = best, score >= 0.6 else { return nil }
        return ITunesHit(album: b.collectionName, artist: b.artistName, year: b.releaseDate.map { String($0.prefix(4)) },
                         genre: b.primaryGenreName, trackNumber: b.trackNumber.map(String.init))
    }
}

/// MusicBrainz web service, at most one request per second, with the required User-Agent.
actor MusicBrainz {
    static let shared = MusicBrainz()
    private var last = Date.distantPast

    private func get(_ path: String, _ query: [URLQueryItem]) async -> [String: Any]? {
        let wait = 1.1 - Date().timeIntervalSince(last)
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        last = Date()
        guard var c = URLComponents(string: "https://musicbrainz.org/ws/2/" + path) else { return nil }
        c.queryItems = query + [URLQueryItem(name: "fmt", value: "json")]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue(SongInfoService.userAgent, forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    struct Credits { var composer: String?; var lyricist: String?; var year: String? }

    func credits(title: String, artist: String, duration: Double) async -> Credits {
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "\"", with: "") }
        var q = "recording:\"\(esc(title))\""
        if !artist.isEmpty { q += " AND artist:\"\(esc(artist))\"" }
        guard let r = await get("recording", [URLQueryItem(name: "query", value: q), URLQueryItem(name: "limit", value: "5")]),
              let recs = r["recordings"] as? [[String: Any]] else { return Credits() }
        let pick = recs.first { rec in
            let score = rec["score"] as? Int ?? Int("\(rec["score"] ?? 0)") ?? 0
            let len = (rec["length"] as? Double).map { $0 / 1000 }
            let durOK = len == nil || duration <= 0 || abs(len! - duration) < 15
            return score >= 85 && durOK
        }
        guard let rec = pick, let rid = rec["id"] as? String else { return Credits() }
        var out = Credits()
        if let d = rec["first-release-date"] as? String, d.count >= 4 { out.year = String(d.prefix(4)) }
        guard let full = await get("recording/\(rid)", [URLQueryItem(name: "inc", value: "work-rels")]),
              let rels = full["relations"] as? [[String: Any]] else { return out }
        let works = rels.compactMap { rel -> String? in
            guard (rel["type"] as? String) == "performance", let w = rel["work"] as? [String: Any] else { return nil }
            return w["id"] as? String
        }
        guard let wid = works.first, let work = await get("work/\(wid)", [URLQueryItem(name: "inc", value: "artist-rels")]),
              let wrels = work["relations"] as? [[String: Any]] else { return out }
        var composers: [String] = [], lyricists: [String] = []
        for rel in wrels {
            guard let name = (rel["artist"] as? [String: Any])?["name"] as? String else { continue }
            switch rel["type"] as? String {
            case "composer": composers.append(name)
            case "lyricist": lyricists.append(name)
            case "writer": composers.append(name); lyricists.append(name)
            default: break
            }
        }
        if !composers.isEmpty { out.composer = Array(NSOrderedSet(array: composers)).compactMap { $0 as? String }.joined(separator: ", ") }
        if !lyricists.isEmpty { out.lyricist = Array(NSOrderedSet(array: lyricists)).compactMap { $0 as? String }.joined(separator: ", ") }
        return out
    }
}

extension SongInfo {
    mutating func merge(_ o: SongInfo) {
        albumArtist = albumArtist ?? o.albumArtist; composer = composer ?? o.composer; lyricist = lyricist ?? o.lyricist
        year = year ?? o.year; genre = genre ?? o.genre; trackNumber = trackNumber ?? o.trackNumber
        format = o.format ?? format; bitrate = o.bitrate ?? bitrate; sampleRate = o.sampleRate ?? sampleRate
        channels = o.channels ?? channels; fileSize = o.fileSize ?? fileSize
    }
}

extension Optional where Wrapped == String {
    var nonEmpty: String? { guard let s = self?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }; return s }
}

func fmtBytes(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

// MARK: - Song Info sheet

struct SongInfoSheet: View {
    let trackID: String
    @EnvironmentObject var library: Library
    @ObservedObject private var service = SongInfoService.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let t = library.track(trackID) ?? (Player.shared.current?.id == trackID ? Player.shared.current : nil) {
                let i = t.info ?? SongInfo()
                let isStream = t.rootKey?.hasPrefix("stream") == true
                List {
                    Section {
                        HStack(spacing: 14) {
                            ArtworkView(track: t, size: 84, corner: 8)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.title).font(.headline).lineLimit(3)
                                Text(t.displayArtist).foregroundStyle(.secondary)
                                if !t.album.isEmpty { Text(t.album).font(.subheadline).foregroundStyle(.secondary) }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    Section("Song") {
                        Group {
                        row("Title", t.title)
                        row("Singer / Artist", t.displayArtist)
                        row("Album", t.album.isEmpty ? i.iTunesAlbum : t.album)
                        row("Album Artist", i.albumArtist ?? i.iTunesArtist)
                        row("Composer", i.composer)
                        row("Lyricist", i.lyricist)
                        row("Year", i.year)
                        row("Genre", t.genre.isEmpty ? i.genre : t.genre)
                        row("Track Number", i.trackNumber)
                        }
                        row("Duration", fmtTime(t.duration))
                        if let m = t.mood { row("Mood", m) }
                        row("Theme", t.theme)
                        if let p = t.playCount, p > 0 { row("Plays", "\(p)") }
                    }
                    if i.license != nil || i.sourceName != nil {
                        Section("Licence & Attribution") {
                            row("Licence", i.license)
                            row("Attribution", i.attribution)
                            row("Catalog", i.sourceName)
                            if let l = i.licenseURL, let u = URL(string: l) { Link("View licence", destination: u) }
                            if let p = i.sourcePage, let u = URL(string: p) { Link("Open source page", destination: u) }
                        }
                    }
                    Section("File") {
                        Group {
                        row("Format", i.format)
                        row("Bitrate", i.bitrate.map { "\($0 / 1000) kbps" })
                        row("Sample Rate", i.sampleRate.map { String(format: "%.1f kHz", $0 / 1000) })
                        row("Channels", i.channels.map { $0 == 1 ? "Mono" : ($0 == 2 ? "Stereo" : "\($0)") })
                        row("File Size", i.fileSize.map(fmtBytes))
                        }
                        row("Source", isStream ? (t.rootKey == "stream-live" ? "Live internet radio (streaming)" : "Streaming") : (t.source == .musicLibrary ? "Music library" : (t.rootKey == nil ? "Melodia folder" : "Folder from Files")))
                        if t.source == .files { row(isStream ? "Stream URL" : "Location", t.location) }
                        row("Lyrics", t.captionSource == "lyrics" ? "Synced lyrics (LRCLIB)" : (t.transcript.isEmpty ? nil : "Speech transcription"))
                    }
                    if !isStream { Section {
                        if service.working.contains(t.id) {
                            HStack { ProgressView(); Text("Looking up details…").foregroundStyle(.secondary) }
                        } else {
                            Button { service.load(t.id, force: true) } label: { Label("Look Up Again", systemImage: "arrow.clockwise") }
                        }
                    } footer: {
                        Text("Details come from \((i.sources ?? []).isEmpty ? "the file" : (i.sources ?? []).joined(separator: ", ")). Gaps are filled from the free iTunes Search API and MusicBrainz when online lookup is on (Settings › Song Info). Fields left blank weren't found.")
                    } }
                }
                .navigationTitle("Song Info")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .task { if !isStream { service.load(t.id) } }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder func row(_ label: String, _ value: String?) -> some View {
        if let v = value, !v.isEmpty {
            LabeledContent(label) { Text(v).multilineTextAlignment(.trailing).textSelection(.enabled) }
        } else {
            LabeledContent(label) { Text("—").foregroundStyle(.tertiary) }
        }
    }
}

/// Header on an album screen: cover, artist, year, genre, song count, total time.
struct AlbumHeader: View {
    let album: Library.Album
    var body: some View {
        let ts = album.tracks
        let years = ts.compactMap { $0.info?.year }
        let genre = ts.map { $0.genre.isEmpty ? ($0.info?.genre ?? "") : $0.genre }.filter { !$0.isEmpty }
        let total = ts.reduce(0) { $0 + $1.duration }
        let parts = [years.min(), mostCommon(genre)].compactMap { $0 } + ["\(ts.count) song\(ts.count == 1 ? "" : "s")", fmtLong(total)]
        VStack(spacing: 10) {
            ArtworkView(track: ts.first(where: { $0.artworkFile != nil }) ?? ts.first, size: 200, corner: 8)
                .shadow(color: .black.opacity(0.5), radius: 16, y: 8)
            Text(album.name).font(.title2.bold()).multilineTextAlignment(.center)
            Text(ts.first?.info?.albumArtist ?? album.artist).font(.headline).foregroundStyle(.secondary)
            Text(parts.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            if let c = Set(ts.compactMap { $0.info?.composer }).first { Text("Composer: \(c)").font(.caption).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .task { for t in ts.prefix(30) where t.info == nil { SongInfoService.shared.load(t.id) } }
    }
    func mostCommon(_ a: [String]) -> String? { Dictionary(grouping: a, by: { $0 }).max { $0.value.count < $1.value.count }?.key }
}

func fmtLong(_ s: Double) -> String {
    let m = Int(s / 60)
    return m >= 60 ? "\(m / 60) hr \(m % 60) min" : "\(m) min"
}
