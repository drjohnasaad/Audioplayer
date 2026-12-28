import SwiftUI
import WebKit
import AuthenticationServices
import CryptoKit

// MARK: - Online tab: YouTube, Spotify, Podcasts

struct OnlineView: View {
    enum Service: String, CaseIterable { case free = "Free Music", radio = "Radio", podcasts = "Podcasts", youtube = "YouTube", spotify = "Spotify" }
    @State private var service: Service = .free
    @ObservedObject private var offline = OfflineMode.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Service", selection: $service) {
                    ForEach(Service.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.vertical, 8)
                if offline.enabled { OfflineBanner() } else {
                switch service {
                case .free: FreeMusicGalleryView()
                case .radio: RadioGalleryView()
                case .podcasts: PodcastSearchView()
                case .youtube: YouTubeView()
                case .spotify: SpotifyView()
                }
                }
            }
            .navigationTitle(service.rawValue)
            .navigationBarTitleDisplayMode(.inline)
        }
        .onReceive(SheetRouter.shared.$freeMusicRequested) { n in if n > 0 { service = .free } }
    }
}

// MARK: - YouTube (official mobile site in an embedded browser; your sign-in is kept)

final class YouTubeWebStore: ObservableObject {
    static let shared = YouTubeWebStore()
    let webView: WKWebView
    init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()          // keeps your YouTube sign-in between launches
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsPictureInPictureMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: .zero, configuration: cfg)
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: URL(string: "https://m.youtube.com")!))
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct YouTubeView: View {
    @ObservedObject private var store = YouTubeWebStore.shared
    var body: some View {
        VStack(spacing: 0) {
            WebViewHost(webView: store.webView)
            HStack(spacing: 28) {
                Button { store.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                Button { store.webView.goForward() } label: { Image(systemName: "chevron.forward") }
                Button { store.webView.load(URLRequest(url: URL(string: "https://m.youtube.com")!)) } label: { Image(systemName: "house") }
                Button { store.webView.load(URLRequest(url: URL(string: "https://m.youtube.com/feed/library")!)) } label: { Image(systemName: "music.note.list") }
                Button { store.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
            }
            .font(.title3)
            .padding(.vertical, 10)
            .padding(.bottom, 64)
        }
    }
}

// MARK: - Spotify (your playlists; songs play in the Spotify app)

@MainActor
final class SpotifyClient: NSObject, ObservableObject {
    static let shared = SpotifyClient()
    static let redirect = "melodia://spotify-callback"

    @Published var playlists: [Playlist] = []
    @Published var error: String?
    @Published var signedIn = UserDefaults.standard.string(forKey: "spotifyRefresh") != nil

    struct Playlist: Identifiable, Decodable { let id: String; let name: String; let images: [Img]?; let uri: String?
        struct Img: Decodable { let url: String } }
    struct Item: Identifiable { let id: String; let name: String; let artist: String; let image: String?; let uri: String }

    var clientID: String {
        get { UserDefaults.standard.string(forKey: "spotifyClientID") ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "spotifyClientID"); objectWillChange.send() }
    }
    private var token: String?
    private var tokenExpiry = Date.distantPast
    private var session: ASWebAuthenticationSession?

    private let anchor = AnchorProvider()

    func signIn() {
        guard !clientID.isEmpty else { error = "Add your Spotify Client ID first."; return }
        let verifier = Self.randomString(64)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [.init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
                        .init(name: "redirect_uri", value: Self.redirect),
                        .init(name: "scope", value: "playlist-read-private playlist-read-collaborative user-library-read"),
                        .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge)]
        let s = ASWebAuthenticationSession(url: c.url!, callbackURLScheme: "melodia") { url, err in
            Task { @MainActor in
                guard let url, let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
                    if let err { self.error = err.localizedDescription }; return
                }
                await self.exchange(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
                                     "client_id": self.clientID, "code_verifier": verifier])
                await self.loadPlaylists()
            }
        }
        s.presentationContextProvider = anchor
        s.prefersEphemeralWebBrowserSession = false
        session = s
        s.start()
    }

    func signOut() {
        UserDefaults.standard.removeObject(forKey: "spotifyRefresh")
        token = nil; signedIn = false; playlists = []
    }

    private func exchange(_ form: [String: String]) async {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" }
            .joined(separator: "&").data(using: .utf8)
        struct Tok: Decodable { let access_token: String?; let refresh_token: String?; let expires_in: Double?; let error_description: String? }
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let t = try? JSONDecoder().decode(Tok.self, from: data) else { error = "Couldn't reach Spotify."; return }
        guard let a = t.access_token else { error = t.error_description ?? "Spotify sign-in failed."; return }
        token = a
        tokenExpiry = Date().addingTimeInterval((t.expires_in ?? 3600) - 60)
        if let r = t.refresh_token { UserDefaults.standard.set(r, forKey: "spotifyRefresh") }
        signedIn = true
        error = nil
    }

    private func validToken() async -> String? {
        if let token, Date() < tokenExpiry { return token }
        guard let r = UserDefaults.standard.string(forKey: "spotifyRefresh") else { return nil }
        await exchange(["grant_type": "refresh_token", "refresh_token": r, "client_id": clientID])
        return token
    }

    private func get<T: Decodable>(_ path: String, as: T.Type) async -> T? {
        guard let tok = await validToken(), let url = URL(string: path.hasPrefix("http") ? path : "https://api.spotify.com/v1" + path) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return nil }
        if (resp as? HTTPURLResponse)?.statusCode == 403 { error = "Spotify refused this request. In your Spotify developer app, add your Spotify email under User Management." }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func loadPlaylists() async {
        struct Page: Decodable { let items: [Playlist]? }
        playlists = (await get("/me/playlists?limit=50", as: Page.self))?.items ?? []
    }

    func tracks(playlist: String?) async -> [Item] {
        struct T: Decodable { let id: String?; let name: String?; let uri: String?; let artists: [A]?; let album: Al?
            struct A: Decodable { let name: String }; struct Al: Decodable { let images: [Playlist.Img]? } }
        struct Row: Decodable { let track: T?; let item: T? }
        struct Page: Decodable { let items: [Row]? }
        let path = playlist.map { "/playlists/\($0)/tracks?limit=100" } ?? "/me/tracks?limit=50"
        let rows = (await get(path, as: Page.self))?.items ?? []
        return rows.compactMap { r in
            guard let t = r.track ?? r.item, let id = t.id, let uri = t.uri else { return nil }
            return Item(id: id, name: t.name ?? "", artist: t.artists?.map(\.name).joined(separator: ", ") ?? "",
                        image: t.album?.images?.first?.url, uri: uri)
        }
    }

    func open(_ uri: String) {
        if let u = URL(string: uri), UIApplication.shared.canOpenURL(u) { UIApplication.shared.open(u) }
        else if let web = URL(string: "https://open.spotify.com/" + uri.replacingOccurrences(of: "spotify:", with: "").replacingOccurrences(of: ":", with: "/")) {
            UIApplication.shared.open(web)
        }
    }

    static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<n).map { _ in chars.randomElement()! })
    }
}

struct SpotifyView: View {
    @ObservedObject private var sp = SpotifyClient.shared
    @State private var idField = SpotifyClient.shared.clientID

    var body: some View {
        List {
            if !sp.signedIn {
                Section {
                    TextField("Spotify Client ID", text: $idField).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Sign in to Spotify") { sp.clientID = idField; sp.signIn() }
                } footer: {
                    Text("One-time setup: at developer.spotify.com › Dashboard, create an app, add the Redirect URI melodia://spotify-callback, tick iOS, and paste its Client ID here. Songs play in the Spotify app; Spotify doesn't let other apps play or caption its audio.")
                }
            } else {
                NavigationLink { SpotifyTracks(title: "Liked Songs", playlist: nil) } label: { Label("Liked Songs", systemImage: "heart.fill") }
                ForEach(sp.playlists) { p in
                    NavigationLink { SpotifyTracks(title: p.name, playlist: p.id) } label: {
                        HStack {
                            AsyncImage(url: URL(string: p.images?.first?.url ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.green.opacity(0.4) }
                                .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(p.name)
                        }
                    }
                }
                Button("Sign Out", role: .destructive) { sp.signOut() }
            }
            if let e = sp.error { Text(e).font(.footnote).foregroundStyle(.orange) }
            Color.clear.frame(height: 60).listRowSeparator(.hidden)
        }
        .listStyle(.insetGrouped)
        .task { if sp.signedIn && sp.playlists.isEmpty { await sp.loadPlaylists() } }
        .refreshable { await sp.loadPlaylists() }
    }
}

struct SpotifyTracks: View {
    let title: String
    let playlist: String?
    @State private var items: [SpotifyClient.Item] = []
    var body: some View {
        List(items) { t in
            Button { SpotifyClient.shared.open(t.uri) } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: t.image ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.3) }
                        .frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading) {
                        Text(t.name).foregroundStyle(.primary).lineLimit(1)
                        Text(t.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .task { items = await SpotifyClient.shared.tracks(playlist: playlist) }
    }
}

// MARK: - Podcasts: search, download episodes for offline, then they're transcribed like any file

struct PodcastShow: Identifiable, Decodable, Hashable {
    let collectionId: Int
    let collectionName: String
    let artistName: String?
    let feedUrl: String?
    let artworkUrl600: String?
    var id: Int { collectionId }
}

struct Episode: Identifiable, Hashable {
    let id: String
    let title: String
    let date: String
    let audioURL: URL
    /// Published transcript (<podcast:transcript url= type=>) when the feed has one; preferred by Ask.
    var transcriptURL: URL? = nil
    var transcriptType: String = ""
    /// Show notes (description), plain text, used by Ask when there's no transcript yet.
    var notes: String = ""
}

final class RSSParser: NSObject, XMLParserDelegate {
    var episodes: [Episode] = []
    private var inItem = false, text = "", title = "", date = "", guid = "", enclosure: URL?
    private var transcripts: [(URL, String)] = [], notes = ""
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "item" { inItem = true; title = ""; date = ""; guid = ""; enclosure = nil; transcripts = []; notes = "" }
        if inItem, name == "enclosure", let u = attributes["url"], let url = URL(string: u) { enclosure = url }
        if inItem, name == "podcast:transcript" || name.hasSuffix(":transcript"), let u = attributes["url"], let url = URL(string: u) {
            transcripts.append((url, (attributes["type"] ?? "").lowercased()))
        }
        text = ""
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) { text += String(data: CDATABlock, encoding: .utf8) ?? "" }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard inItem else { return }
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "title": if title.isEmpty { title = v }
        case "pubDate": date = String(v.prefix(16))
        case "guid": guid = v
        case "description", "itunes:summary", "content:encoded":
            let plain = AskText.plain(v)
            if plain.count > notes.count { notes = String(plain.prefix(6000)) }
        case "item":
            inItem = false
            if let e = enclosure {
                // Prefer timed formats: WebVTT > SRT > JSON > HTML/plain text.
                func rank(_ t: String) -> Int { t.contains("vtt") ? 0 : t.contains("srt") || t.contains("subrip") ? 1 : t.contains("json") ? 2 : 3 }
                let best = transcripts.sorted { rank($0.1) < rank($1.1) }.first
                episodes.append(Episode(id: guid.isEmpty ? e.absoluteString : guid, title: title, date: date, audioURL: e,
                                        transcriptURL: best?.0, transcriptType: best?.1 ?? "", notes: notes))
            }
        default: break
        }
    }
}

@MainActor
final class Downloads: ObservableObject {
    static let shared = Downloads()
    @Published var progress: [String: Double] = [:]
    @Published var done: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "downloadedEpisodes") ?? [])

    func download(_ ep: Episode, show: PodcastShow) {
        guard progress[ep.id] == nil else { return }
        progress[ep.id] = 0.01
        Task {
            let folder = Library.documentsURL.appendingPathComponent("Podcasts").appendingPathComponent(Self.safe(show.collectionName))
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Show artwork next to the episodes, so every episode gets the right cover.
            let cover = folder.appendingPathComponent("cover.jpg")
            if !FileManager.default.fileExists(atPath: cover.path), let a = show.artworkUrl600, let u = URL(string: a),
               let (d, _) = try? await URLSession.shared.data(from: u) { try? d.write(to: cover) }
            let ext = ep.audioURL.pathExtension.isEmpty ? "mp3" : ep.audioURL.pathExtension
            let dest = folder.appendingPathComponent(Self.safe(ep.title)).appendingPathExtension(ext)
            let ticker = Task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 400_000_000); if let p = progress[ep.id], p < 0.9 { progress[ep.id] = p + 0.02 } } }
            defer { ticker.cancel() }
            do {
                let (tmp, _) = try await URLSession.shared.download(from: ep.audioURL)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                EpisodeMeta.save(fileName: dest.lastPathComponent, episode: ep)
                progress[ep.id] = nil
                done.insert(ep.id)
                UserDefaults.standard.set(Array(done), forKey: "downloadedEpisodes")
                await Library.shared.scan()
            } catch {
                progress[ep.id] = nil
            }
        }
    }

    static func safe(_ s: String) -> String {
        String(s.map { "/\\:?*\"<>|".contains($0) ? "-" : $0 }.prefix(80)).trimmingCharacters(in: .whitespaces)
    }
}

struct PodcastSearchView: View {
    @State private var query = ""
    @State private var shows: [PodcastShow] = []
    @State private var searching = false

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Search podcasts (English or عربي)", text: $query).onSubmit { Task { await search() } }
                    if searching { ProgressView() }
                }
            } footer: { Text("Downloaded episodes play offline and get live captions.") }
            ForEach(shows) { s in
                NavigationLink { EpisodesView(show: s) } label: {
                    HStack(spacing: 12) {
                        AsyncImage(url: URL(string: s.artworkUrl600 ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.purple.opacity(0.3) }
                            .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Text(s.collectionName).lineLimit(2)
                            Text(s.artistName ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            Color.clear.frame(height: 60).listRowSeparator(.hidden)
        }
        .listStyle(.insetGrouped)
    }

    func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, var c = URLComponents(string: "https://itunes.apple.com/search") else { return }
        searching = true; defer { searching = false }
        c.queryItems = [.init(name: "term", value: q), .init(name: "media", value: "podcast"), .init(name: "limit", value: "25"),
                        .init(name: "country", value: Transcriber.looksArabic(q) ? "eg" : "us")]
        struct R: Decodable { let results: [PodcastShow] }
        guard let url = c.url, let (d, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(R.self, from: d) else { return }
        shows = r.results.filter { $0.feedUrl != nil }
    }
}

struct EpisodesView: View {
    let show: PodcastShow
    @State private var episodes: [Episode] = []
    @State private var loading = true
    @State private var asking: Episode?
    @ObservedObject private var dl = Downloads.shared
    @ObservedObject private var player = Player.shared

    static func streamID(_ ep: Episode) -> String { "stream-podcast-" + ep.id }

    /// Tap an episode to stream it right away (the rest of the list follows as the queue).
    private func playEpisode(_ ep: Episode) {
        let art = show.artworkUrl600
        let tracks: [Track] = episodes.map { e in
            var t = Track(id: Self.streamID(e), source: .files, title: e.title, artist: show.artistName ?? show.collectionName,
                          album: show.collectionName, genre: "Podcast", duration: 0, location: e.audioURL.absoluteString,
                          rootKey: "stream", persistentID: nil, addedAt: Date())
            t.theme = "Talks & Podcasts"
            var i = SongInfo(); i.artworkURL = art; i.sourceName = show.collectionName; i.onlineChecked = true
            t.info = i
            t.transcriptState = .done
            return t
        }
        guard let i = episodes.firstIndex(of: ep) else { return }
        player.playStream(tracks, startAt: i)
    }

    var body: some View {
        List {
            if loading { ProgressView() }
            ForEach(episodes) { ep in
                HStack {
                    Button { playEpisode(ep) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: player.current?.id == Self.streamID(ep) && player.isPlaying ? "speaker.wave.2.fill" : "play.circle.fill")
                                .font(.title2).foregroundStyle(.white)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ep.title).lineLimit(2)
                                Text(ep.date).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play \(ep.title)")
                    Button { asking = ep } label: { Image(systemName: "bubble.left.and.text.bubble.right").font(.title3) }
                        .buttonStyle(.borderless).accessibilityLabel("Ask this episode")
                    if dl.done.contains(ep.id) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
                    } else if let p = dl.progress[ep.id] {
                        ProgressView(value: p).frame(width: 44)
                    } else {
                        Button { dl.download(ep, show: show) } label: { Image(systemName: "arrow.down.circle").font(.title2) }
                            .buttonStyle(.borderless)
                    }
                }
            }
            Color.clear.frame(height: 60).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .navigationTitle(show.collectionName)
        .sheet(item: $asking) { ep in AskEpisodeSheet(target: AskTarget.online(ep, show: show), onlineURL: ep.audioURL.absoluteString) }
        .task {
            defer { loading = false }
            guard let f = show.feedUrl, let url = URL(string: f), let (d, _) = try? await URLSession.shared.data(from: url) else { return }
            let p = RSSParser()
            let x = XMLParser(data: d)
            x.delegate = p
            x.parse()
            episodes = Array(p.episodes.prefix(100))
        }
    }
}

final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first(where: { $0.isKeyWindow }) }.first ?? ASPresentationAnchor()
    }
}

// MARK: - Download from a pasted link (direct audio files, podcasts, archive.org, Dropbox, Google Drive)

@MainActor
final class LinkDownloader: ObservableObject {
    static let shared = LinkDownloader()
    @Published var active: String?
    @Published var message: String?

    static func normalize(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard var c = URLComponents(string: s), let host = c.host?.lowercased() else { return nil }
        if host.contains("youtube.com") || host.contains("youtu.be") || host.contains("spotify.com") { return nil }
        if host.contains("dropbox.com") {
            var q = (c.queryItems ?? []).filter { $0.name != "dl" }
            q.append(URLQueryItem(name: "dl", value: "1"))
            c.queryItems = q
        }
        if host.contains("drive.google.com") {
            let parts = c.path.split(separator: "/")
            if let i = parts.firstIndex(of: "d"), i + 1 < parts.count {
                return URL(string: "https://drive.google.com/uc?export=download&id=\(parts[i + 1])")
            }
        }
        return c.url
    }

    func download(_ raw: String) {
        guard let url = Self.normalize(raw) else {
            message = "That link can't be downloaded here. YouTube and Spotify keep their audio inside their own apps."
            return
        }
        active = url.lastPathComponent
        message = nil
        Task {
            defer { active = nil }
            do {
                let (tmp, resp) = try await URLSession.shared.download(from: url)
                let type = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
                var name = resp.suggestedFilename ?? url.lastPathComponent
                var ext = (name as NSString).pathExtension.lowercased()
                if !Library.audioExtensions.contains(ext) {
                    if type.contains("mpeg") { ext = "mp3" } else if type.contains("mp4") || type.contains("m4a") || type.contains("aac") { ext = "m4a" }
                    else if type.contains("wav") { ext = "wav" } else if type.contains("ogg") { ext = "ogg" } else if type.contains("flac") { ext = "flac" }
                    else { throw URLError(.cannotDecodeContentData) }
                    name = (name as NSString).deletingPathExtension + "." + ext
                }
                let folder = Library.documentsURL.appendingPathComponent("Downloads")
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let dest = folder.appendingPathComponent(Downloads.safe(name))
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
                message = "Saved “\(dest.deletingPathExtension().lastPathComponent)” to your library."
                await Library.shared.scan()
            } catch {
                message = "That link isn't an audio file I can save. Try a direct link that ends in .mp3 or .m4a."
            }
        }
    }
}
