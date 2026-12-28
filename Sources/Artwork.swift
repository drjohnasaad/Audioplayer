import Foundation
import UIKit
import AVFoundation
import MediaPlayer
import SwiftUI
import CoreImage

/// Album art v2. Every track ends up with a cover:
/// 1. Art embedded in the file / Music library.
/// 2. iTunes catalog and Deezer catalog, trying several cleaned-up guesses at artist and title,
///    and only accepting a result whose title AND artist really match (no random covers).
/// 3. If nothing matches, a cover is drawn on the phone from the track's theme, title and artist.
///    Drawn covers are looked up online again later.
@MainActor
final class Artwork: ObservableObject {
    static let shared = Artwork()
    @Published var version = 0

    private var memory = NSCache<NSString, UIImage>()
    private var inFlight = Set<String>()
    private var waiting: [(String, Bool)] = []
    private var active = 0
    private let maxActive = 4

    static var autoDownload: Bool {
        get { UserDefaults.standard.object(forKey: "autoArtwork") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "autoArtwork") }
    }

    private var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("artwork")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private var oldDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("artwork")
    }

    private var colorCache: [String: UIColor] = [:]
    /// Average colour of the cover, for Spotify-style gradients.
    func color(for track: Track) -> UIColor {
        guard let name = track.artworkFile else { return UIColor(white: 0.18, alpha: 1) }
        if let c = colorCache[name] { return c }
        var result = UIColor(white: 0.18, alpha: 1)
        if let img = image(for: track), let ci = CIImage(image: img),
           let f = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)]),
           let out = f.outputImage {
            var px = [UInt8](repeating: 0, count: 4)
            CIContext(options: [.workingColorSpace: NSNull()]).render(out, toBitmap: &px, rowBytes: 4,
                bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(red: CGFloat(px[0]) / 255, green: CGFloat(px[1]) / 255, blue: CGFloat(px[2]) / 255, alpha: 1)
                .getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
            result = UIColor(hue: h, saturation: min(sat * 1.3, 0.85), brightness: min(max(b, 0.35), 0.6), alpha: 1)
        }
        colorCache[name] = result
        return result
    }

    // MARK: Singer photos (Deezer artist images), used faintly behind the lyrics

    private var artistTried = Set<String>()
    private func artistFile(_ name: String) -> URL {
        let key = name.lowercased().unicodeScalars.map { String($0.value, radix: 36) }.joined().prefix(60)
        return dir.appendingPathComponent("artist-\(key).jpg")
    }

    /// The singer's photo if we have it; starts a lookup the first time.
    func artistImage(for track: Track) -> UIImage? {
        let name = Self.mainArtist(track)
        guard !name.isEmpty else { return nil }
        let f = artistFile(name)
        if let img = memory.object(forKey: f.path as NSString) { return img }
        if let img = UIImage(contentsOfFile: f.path) { memory.setObject(img, forKey: f.path as NSString); return img }
        if !artistTried.contains(name) {
            artistTried.insert(name)
            Task {
                guard let d = await Self.deezerArtistPhoto(name), UIImage(data: d) != nil else { return }
                try? d.write(to: f)
                version += 1
            }
        }
        return nil
    }

    nonisolated static func mainArtist(_ t: Track) -> String {
        var a = clean(t.artist)
        if a.isEmpty, let g = guesses(for: t).first(where: { !$0.artist.isEmpty && $0.kind == "song" }) { a = g.artist }
        return a.components(separatedBy: CharacterSet(charactersIn: ",&/")).first?.trimmingCharacters(in: .whitespaces) ?? a
    }

    nonisolated static func deezerArtistPhoto(_ name: String) async -> Data? {
        guard var c = URLComponents(string: "https://api.deezer.com/search/artist") else { return nil }
        c.queryItems = [URLQueryItem(name: "q", value: name), URLQueryItem(name: "limit", value: "5")]
        struct R: Decodable { struct A: Decodable { let name: String?; let picture_xl: String? }; let data: [A]? }
        guard let url = c.url, let (d, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(R.self, from: d) else { return nil }
        guard let hit = (r.data ?? []).first(where: { similarity(name, $0.name ?? "") >= 0.75 && similarity($0.name ?? "", name) >= 0.75 }),
              let p = hit.picture_xl, !p.contains("/artist//"), let u = URL(string: p),
              let (img, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return img
    }

    func image(for track: Track) -> UIImage? {
        guard let name = track.artworkFile else { return nil }
        if let img = memory.object(forKey: name as NSString) { return img }
        let img = UIImage(contentsOfFile: dir.appendingPathComponent(name).path)
            ?? UIImage(contentsOfFile: oldDir.appendingPathComponent(name).path)
        guard let img else { return nil }
        memory.setObject(img, forKey: name as NSString)
        return img
    }

    /// Looks up everything without a trusted cover: no art, v1 art (could be unrelated), or a drawn cover.
    func fillMissing() {
        for t in Library.shared.tracks {
            let trusted = ["embedded", "itunes", "deezer", "catalog"].contains(t.artworkSource ?? "")
            if trusted && image(for: t) != nil { continue }
            if t.artworkSource == "related" { continue }
            if t.artworkSource == "generated" && (t.artworkTries ?? 0) >= 4 && image(for: t) != nil { continue }
            schedule(t.id, useKeywords: false)
        }
    }

    func refreshIfGeneric(_ id: String) {
        guard let t = Library.shared.track(id), t.artworkSource == "generated" || t.artworkFile == nil else { return }
        schedule(id, useKeywords: true)
    }

    func retry(_ id: String) {
        Library.shared.update(id) { $0.artworkTries = 0 }
        schedule(id, useKeywords: true, force: true)
    }

    private func schedule(_ id: String, useKeywords: Bool, force: Bool = false) {
        guard !OfflineMode.isOn else { return }   // nothing is looked up (or marked "not found") while offline
        guard !inFlight.contains(id) else { return }
        inFlight.insert(id)
        waiting.append((id, force))
        pump()
    }

    private func pump() {
        while active < maxActive, !waiting.isEmpty {
            let (id, force) = waiting.removeFirst()
            active += 1
            Task {
                await fetch(id, force: force)
                active -= 1
                inFlight.remove(id)
                pump()
            }
        }
    }

    /// Cover that came inside a shared .melodia package.
    func setImported(_ data: Data, id: String) { _ = store(data, id: id, source: "embedded") }
    /// Cover from a Free Music catalog, saved with a download (kept; never replaced by a name search).
    @discardableResult func setCatalog(_ data: Data, id: String) -> Bool { store(data, id: id, source: "catalog") }

    private func store(_ data: Data, id: String, source: String) -> Bool {
        guard let img = UIImage(data: data), img.size.width >= 60,
              let jpg = img.jpegData(compressionQuality: 0.88) else { return false }
        let name = UUID().uuidString + ".jpg"
        guard (try? jpg.write(to: dir.appendingPathComponent(name))) != nil else { return false }
        if let old = Library.shared.track(id)?.artworkFile { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old)) }
        Library.shared.update(id) {
            $0.artworkFile = name; $0.artworkSource = source; $0.artworkLookupDone = true
        }
        version += 1
        if Player.shared.current?.id == id { Player.shared.refreshCurrent() }
        return true
    }

    private func fetch(_ id: String, force: Bool) async {
        guard let track = Library.shared.track(id) else { return }
        if track.artworkSource == "catalog" && !force && image(for: track) != nil { return }

        if let d = await embeddedArt(track), store(d, id: id, source: "embedded") { return }

        if Self.autoDownload {
            for guess in Self.guesses(for: track) {
                if let (d, src) = await Self.lookup(guess), store(d, id: id, source: src) { return }
            }
        }

        // No real cover: a photo related to the song's name (free Wikimedia Commons images), made into a cover.
        if Self.autoDownload, let t = Library.shared.track(id), t.artworkSource == nil || t.artworkSource == "generated" || force,
           let photo = await Self.relatedPhoto(for: t), let d = Self.coverFromPhoto(photo, t).jpegData(compressionQuality: 0.88),
           store(d, id: id, source: "related") { return }

        // Nothing trustworthy online: draw one, unless a drawn one is already there.
        Library.shared.update(id) { $0.artworkTries = ($0.artworkTries ?? 0) + 1 }
        if let t = Library.shared.track(id), t.artworkSource != "generated" || image(for: t) == nil || force {
            let img = Self.drawCover(t)
            if let d = img.jpegData(compressionQuality: 0.9) { _ = store(d, id: id, source: "generated") }
        }
    }

    private func embeddedArt(_ track: Track) async -> Data? {
        if track.source == .musicLibrary, let pid = track.persistentID {
            let q = MPMediaQuery.songs()
            q.addFilterPredicate(MPMediaPropertyPredicate(value: NSNumber(value: pid), forProperty: MPMediaItemPropertyPersistentID))
            if let art = q.items?.first?.artwork, let img = art.image(at: CGSize(width: 600, height: 600)) {
                return img.jpegData(compressionQuality: 0.9)
            }
        }
        guard let resolved = Library.shared.resolveURL(for: track) else { return nil }
        defer { resolved.1() }
        let asset = AVURLAsset(url: resolved.0)
        let common = (try? await asset.load(.commonMetadata)) ?? []
        for item in common where item.commonKey == .commonKeyArtwork {
            if let d = try? await item.load(.dataValue) { return d }
        }
        // A cover image saved beside the file (cover.jpg / folder.jpg), e.g. downloaded podcasts
        if resolved.0.isFileURL {
            let folder = resolved.0.deletingLastPathComponent()
            for n in ["cover.jpg", "cover.png", "folder.jpg", "Folder.jpg", "artwork.jpg", "front.jpg"] {
                if let d = try? Data(contentsOf: folder.appendingPathComponent(n)) { return d }
            }
        }
        // Some MP3s keep the picture only in ID3 "APIC"
        let all = (try? await asset.load(.metadata)) ?? []
        for item in all {
            let key = (item.key as? String) ?? ""
            if key == "APIC" || key == "covr" || item.identifier == .id3MetadataAttachedPicture || item.identifier == .iTunesMetadataCoverArt {
                if let d = try? await item.load(.dataValue) { return d }
            }
        }
        return nil
    }

    // MARK: Guessing artist and title

    struct Guess { let artist: String; let title: String; let kind: String } // kind: song / album / podcast

    nonisolated static func clean(_ s: String) -> String {
        var x = s
        let junk = [#"\(.*?\)"#, #"\[.*?\]"#, #"\{.*?\}"#,
                    #"(?i)\b(official|music|lyric|lyrics|video|audio|clip|hd|hq|4k|full|version|remaster(ed)?|explicit|visualizer|live|cover|mp3|m4a|kbps|320|128)\b"#,
                    #"(?i)\b(ft|feat|featuring)\.?\s.*$"#,
                    #"^\s*\d{1,3}\s*[-._)]\s*"#,              // leading track number
                    #"[_|•~]+"#, #"\s[a-zA-Z0-9_-]{11}$"#,    // youtube id at end
                    "اغنية", "أغنية", "كليب", "فيديو", "كاملة", "حصريا", "حصرياً", "بالكلمات", "مع الكلمات", "كلمات", "جديد", "النسخة الاصلية", "نسخة"]
        for j in junk { x = x.replacingOccurrences(of: j, with: " ", options: .regularExpression) }
        x = x.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return x.trimmingCharacters(in: CharacterSet(charactersIn: " -–—.:"))
    }

    nonisolated static func guesses(for t: Track) -> [Guess] {
        var out: [Guess] = []
        let title = clean(t.title)
        let artist = clean(t.artist)
        if !artist.isEmpty, !title.isEmpty { out.append(Guess(artist: artist, title: title, kind: "song")) }
        // "Artist - Title" or "Title - Artist" inside the title / file name
        let fileName = (t.location as NSString).lastPathComponent
        let fileBase = (fileName as NSString).deletingPathExtension
        for raw in [t.title, fileBase] {
            let parts = raw.components(separatedBy: CharacterSet(charactersIn: "-–—")).map { clean($0) }.filter { !$0.isEmpty }
            if parts.count >= 2 {
                out.append(Guess(artist: parts[0], title: parts[1], kind: "song"))
                out.append(Guess(artist: parts[1], title: parts[0], kind: "song"))
            }
        }
        if !artist.isEmpty, !t.album.isEmpty, t.album != "Documents" {
            out.append(Guess(artist: artist, title: clean(t.album), kind: "album"))
        }
        if artist.isEmpty, title.count > 2 { out.append(Guess(artist: "", title: title, kind: "song")) }
        if t.theme == "Talks & Podcasts" || t.genre.lowercased().contains("podcast") {
            let show = artist.isEmpty ? clean(t.album) : artist
            if show.count > 2 { out.append(Guess(artist: "", title: show, kind: "podcast")) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert("\($0.kind)|\($0.artist.lowercased())|\($0.title.lowercased())").inserted }
    }

    // MARK: Matching

    nonisolated static func tokens(_ s: String) -> Set<String> {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "أ", with: "ا").replacingOccurrences(of: "إ", with: "ا")
            .replacingOccurrences(of: "آ", with: "ا").replacingOccurrences(of: "ة", with: "ه").replacingOccurrences(of: "ى", with: "ي")
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }
        let stop: Set<String> = ["the", "a", "an", "of", "and", "feat", "ft", "remix", "edit", "mix", "version", "ال"]
        return Set(words.map { $0.hasPrefix("ال") && $0.count > 3 ? String($0.dropFirst(2)) : $0 }).subtracting(stop)
    }

    /// 0...1, how much of `wanted` is found in `got`.
    nonisolated static func similarity(_ wanted: String, _ got: String) -> Double {
        let a = tokens(wanted), b = tokens(got)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let hit = a.filter { w in b.contains { $0 == w || ($0.count > 3 && w.count > 3 && ($0.hasPrefix(w) || w.hasPrefix($0))) } }
        return Double(hit.count) / Double(a.count)
    }

    struct Candidate { let title: String; let artist: String; let art: String; let source: String }

    nonisolated static func accept(_ c: Candidate, _ g: Guess) -> Double {
        let ts = similarity(g.title, c.title)
        if g.artist.isEmpty { return ts >= 0.75 ? ts : 0 }
        let as_ = max(similarity(g.artist, c.artist), similarity(c.artist, g.artist))
        guard ts >= 0.6, as_ >= 0.5 else { return 0 }
        return ts + as_
    }

    nonisolated static func lookup(_ g: Guess) async -> (Data, String)? {
        let arabic = Transcriber.looksArabic(g.artist + g.title)
        var candidates: [Candidate] = []
        async let it = itunes(g, country: arabic ? "eg" : "us")
        async let dz = deezer(g)
        candidates = await it + dz
        if arabic, candidates.isEmpty { candidates = await itunes(g, country: "sa") }
        let best = candidates.map { ($0, accept($0, g)) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }
        guard let best, let url = URL(string: best.0.art),
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (data, best.0.source)
    }

    private struct ITunesResponse: Decodable {
        struct Item: Decodable {
            let trackName: String?; let collectionName: String?; let artistName: String?
            let artworkUrl100: String?; let artworkUrl600: String?
        }
        let results: [Item]
    }

    nonisolated static func itunes(_ g: Guess, country: String) async -> [Candidate] {
        guard var c = URLComponents(string: "https://itunes.apple.com/search") else { return [] }
        let entity = g.kind == "album" ? "album" : (g.kind == "podcast" ? "podcast" : "song")
        c.queryItems = [URLQueryItem(name: "term", value: "\(g.artist) \(g.title)".trimmingCharacters(in: .whitespaces)),
                        URLQueryItem(name: "entity", value: entity),
                        URLQueryItem(name: "country", value: country),
                        URLQueryItem(name: "limit", value: "15")]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(ITunesResponse.self, from: data) else { return [] }
        return r.results.compactMap { i in
            guard let a = i.artworkUrl600 ?? i.artworkUrl100 else { return nil }
            let big = a.replacingOccurrences(of: #"\d+x\d+bb"#, with: "1000x1000bb", options: .regularExpression)
            let title = (g.kind == "song" ? i.trackName : i.collectionName) ?? ""
            return Candidate(title: title, artist: i.artistName ?? "", art: big, source: "itunes")
        }
    }

    private struct DeezerResponse: Decodable {
        struct Item: Decodable {
            struct Artist: Decodable { let name: String? }
            struct Album: Decodable { let title: String?; let cover_xl: String?; let cover_big: String? }
            let title: String?; let artist: Artist?; let album: Album?
        }
        let data: [Item]?
    }

    nonisolated static func deezer(_ g: Guess) async -> [Candidate] {
        guard g.kind != "podcast", var c = URLComponents(string: "https://api.deezer.com/search" + (g.kind == "album" ? "/album" : "")) else { return [] }
        let q = g.artist.isEmpty ? g.title : (g.kind == "album" ? "artist:\"\(g.artist)\" album:\"\(g.title)\"" : "artist:\"\(g.artist)\" track:\"\(g.title)\"")
        c.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "limit", value: "15")]
        guard let url = c.url, let (data, _) = try? await URLSession.shared.data(from: url) else { return [] }
        if g.kind == "album" {
            struct AlbumResp: Decodable {
                struct Item: Decodable { struct Artist: Decodable { let name: String? }; let title: String?; let cover_xl: String?; let artist: Artist? }
                let data: [Item]?
            }
            guard let r = try? JSONDecoder().decode(AlbumResp.self, from: data) else { return [] }
            return (r.data ?? []).compactMap { i in
                guard let a = i.cover_xl else { return nil }
                return Candidate(title: i.title ?? "", artist: i.artist?.name ?? "", art: a, source: "deezer")
            }
        }
        guard let r = try? JSONDecoder().decode(DeezerResponse.self, from: data) else { return [] }
        return (r.data ?? []).compactMap { i in
            guard let a = i.album?.cover_xl ?? i.album?.cover_big else { return nil }
            return Candidate(title: i.title ?? "", artist: i.artist?.name ?? "", art: a, source: "deezer")
        }
    }

    // MARK: Drawn cover

    /// Words from the song's name worth searching pictures for ("Golden Sunset Drive" -> "golden sunset drive").
    nonisolated static func pictureWords(_ t: Track) -> String {
        let stop: Set<String> = ["the","a","an","of","and","in","on","to","my","your","you","me","i","it","is","for","with","feat","ft",
                                 "remix","live","version","edit","official","audio","video","lyrics","lyric","mix","original","radio",
                                 "من","في","على","يا","و","ال","انا","انت"]
        let title = clean(t.title)
        let words = title.lowercased().components(separatedBy: CharacterSet.alphanumerics.union(.letters).inverted)
            .filter { $0.count > 2 && !stop.contains($0) && Int($0) == nil }
        return words.prefix(3).joined(separator: " ")
    }

    nonisolated static func relatedPhoto(for t: Track) async -> UIImage? {
        let q = pictureWords(t)
        guard !q.isEmpty, var c = URLComponents(string: "https://commons.wikimedia.org/w/api.php") else { return nil }
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "generator", value: "search"),
                        .init(name: "gsrsearch", value: q + " filetype:bitmap"), .init(name: "gsrnamespace", value: "6"),
                        .init(name: "gsrlimit", value: "8"), .init(name: "prop", value: "imageinfo"),
                        .init(name: "iiprop", value: "url|mime|size"), .init(name: "iiurlwidth", value: "800"), .init(name: "format", value: "json")]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Melodia/3.0 (https://github.com/drjohnasaad/Melodia)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 12
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = (obj["query"] as? [String: Any])?["pages"] as? [String: Any] else { return nil }
        let sorted = pages.values.compactMap { $0 as? [String: Any] }.sorted { ($0["index"] as? Int ?? 99) < ($1["index"] as? Int ?? 99) }
        for p in sorted {
            guard let info = (p["imageinfo"] as? [[String: Any]])?.first,
                  let mime = info["mime"] as? String, mime == "image/jpeg" || mime == "image/png",
                  let w = info["width"] as? Int, let h = info["height"] as? Int, w >= 400, h >= 300,
                  Double(max(w, h)) / Double(min(w, h)) < 2.2,
                  let thumb = info["thumburl"] as? String, let u = URL(string: thumb) else { continue }
            var r = URLRequest(url: u); r.setValue("Melodia/3.0", forHTTPHeaderField: "User-Agent"); r.timeoutInterval = 15
            if let (img, _) = try? await URLSession.shared.data(for: r), let ui = UIImage(data: img) { return ui }
        }
        return nil
    }

    /// Square-crops the photo and adds the title along the bottom, so it reads as a cover.
    static func coverFromPhoto(_ photo: UIImage, _ t: Track) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let s = max(size.width / photo.size.width, size.height / photo.size.height)
            let w = photo.size.width * s, h = photo.size.height * s
            photo.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
            let cs = CGColorSpaceCreateDeviceRGB()
            if let g = CGGradient(colorsSpace: cs, colors: [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.75).cgColor] as CFArray, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height * 0.5), end: CGPoint(x: 0, y: size.height), options: [])
            }
            let para = NSMutableParagraphStyle(); para.alignment = .left; para.lineBreakMode = .byTruncatingTail
            let title = NSAttributedString(string: clean(t.title), attributes: [.font: UIFont.systemFont(ofSize: 44, weight: .heavy),
                                                                                 .foregroundColor: UIColor.white, .paragraphStyle: para])
            title.draw(with: CGRect(x: 32, y: size.height - 150, width: size.width - 64, height: 110),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            if !t.displayArtist.isEmpty && t.displayArtist != "Unknown Artist" {
                NSAttributedString(string: t.displayArtist, attributes: [.font: UIFont.systemFont(ofSize: 24, weight: .semibold),
                                                                        .foregroundColor: UIColor.white.withAlphaComponent(0.75)])
                    .draw(at: CGPoint(x: 32, y: size.height - 52))
            }
        }
    }

    static func drawCover(_ t: Track) -> UIImage {
        let size = CGSize(width: 800, height: 800)
        let colors = ThemeStyle.uiColors(t.theme, seed: t.title + t.artist)
        let r = UIGraphicsImageRenderer(size: size)
        return r.image { ctx in
            let cg = ctx.cgContext
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                  colors: [colors.0.cgColor, colors.1.cgColor] as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            // soft circles for depth
            for i in 0..<3 {
                let d = CGFloat(260 + i * 140)
                let h = abs((t.title + "\(i)").hashValue)
                let x = CGFloat(h % 600) - 100, y = CGFloat((h / 600) % 600) - 100
                UIColor.white.withAlphaComponent(0.07).setFill()
                UIBezierPath(ovalIn: CGRect(x: x, y: y, width: d, height: d)).fill()
            }
            let cfg = UIImage.SymbolConfiguration(pointSize: 230, weight: .semibold)
            if let sym = UIImage(systemName: ThemeStyle.icon(t.theme), withConfiguration: cfg)?
                .withTintColor(.white.withAlphaComponent(0.9), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: 150, width: s.width, height: s.height))
            }
            let rtl = Transcriber.looksArabic(t.title)
            let para = NSMutableParagraphStyle()
            para.alignment = .center
            para.lineBreakMode = .byTruncatingTail
            para.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
            let titleAttr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 58, weight: .heavy),
                                                            .foregroundColor: UIColor.white, .paragraphStyle: para]
            let artistAttr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 40, weight: .semibold),
                                                             .foregroundColor: UIColor.white.withAlphaComponent(0.8), .paragraphStyle: para]
            (t.title as NSString).draw(with: CGRect(x: 50, y: 500, width: 700, height: 150),
                                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: titleAttr, context: nil)
            (t.displayArtist as NSString).draw(with: CGRect(x: 50, y: 665, width: 700, height: 60),
                                               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: artistAttr, context: nil)
        }
    }
}

/// Square artwork view with a themed gradient placeholder.
struct ArtworkView: View {
    let track: Track?
    var size: CGFloat
    var corner: CGFloat = 8
    @ObservedObject private var art = Artwork.shared

    var body: some View {
        Group {
            if let track, let img = art.image(for: track) {
                Image(uiImage: img).resizable().scaledToFill()
            } else if let track, track.rootKey?.hasPrefix("stream") == true {
                // Free Music / radio: the catalog's own cover or station logo (cached), initials tile when there is none
                RemoteArtView(url: track.info?.artworkURL, name: track.title, size: size, corner: corner, logo: track.rootKey == "stream-live")
            } else {
                ZStack {
                    LinearGradient(colors: ThemeStyle.colors(track?.theme ?? ""), startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: ThemeStyle.icon(track?.theme ?? ""))
                        .font(.system(size: size * 0.35, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .id(art.version)
    }
}

enum ThemeStyle {
    /// Two colours for a drawn cover; varied a little per track so covers in one theme don't look identical.
    static func uiColors(_ theme: String, seed: String) -> (UIColor, UIColor) {
        let c = colors(theme).map { UIColor($0) }
        var h: UInt64 = 1469598103934665603
        for b in seed.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let shift = CGFloat(h % 100) / 100.0 * 0.12 - 0.06
        func tweak(_ col: UIColor) -> UIColor {
            var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, a: CGFloat = 0
            col.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &a)
            var nh = hue + shift; if nh < 0 { nh += 1 }; if nh > 1 { nh -= 1 }
            return UIColor(hue: nh, saturation: sat, brightness: bri, alpha: 1)
        }
        return (tweak(c[0]), tweak(c[c.count - 1]))
    }
    static func icon(_ theme: String) -> String {
        switch theme {
        case "Faith & Worship": return "cross.fill"
        case "Health & Medicine": return "cross.case.fill"
        case "Learning": return "graduationcap.fill"
        case "Tech & Career": return "laptopcomputer"
        case "Kids & Family": return "figure.2.and.child.holdinghands"
        case "Talks & Podcasts": return "mic.fill"
        case "News & Money": return "newspaper.fill"
        case "Sports": return "sportscourt.fill"
        case "Arabic Music": return "music.quarternote.3"
        case "Rock & Alternative": return "guitars.fill"
        case "Hip-Hop & R&B": return "headphones"
        case "Chill & Instrumental": return "pianokeys"
        case "Voice Notes": return "waveform"
        default: return "music.note"
        }
    }
    static func colors(_ theme: String) -> [Color] {
        switch theme {
        case "Faith & Worship": return [Color(red: 0.55, green: 0.35, blue: 0.1), Color(red: 0.95, green: 0.75, blue: 0.3)]
        case "Health & Medicine": return [.teal, .mint]
        case "Learning": return [.indigo, .blue]
        case "Tech & Career": return [Color(white: 0.2), .cyan]
        case "Kids & Family": return [.pink, .orange]
        case "Talks & Podcasts": return [.purple, .pink]
        case "News & Money": return [.green, Color(red: 0.1, green: 0.35, blue: 0.2)]
        case "Sports": return [.orange, .red]
        case "Arabic Music": return [Color(red: 0.6, green: 0.1, blue: 0.2), .orange]
        case "Chill & Instrumental": return [.blue, .teal]
        case "Voice Notes": return [.gray, Color(white: 0.35)]
        default: return [Color(red: 0.98, green: 0.24, blue: 0.33), Color(red: 0.6, green: 0.1, blue: 0.4)]
        }
    }
}
