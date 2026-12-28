import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared rows

struct TrackRow: View {
    let track: Track
    @EnvironmentObject var player: Player

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(track: track, size: 48, corner: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.body).lineLimit(1)
                    .foregroundStyle(.primary).fontWeight(player.current?.id == track.id ? .bold : .regular)
                Text(track.displayArtist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if track.isVideo {
                Image(systemName: "film").font(.caption).foregroundStyle(.secondary).accessibilityLabel("Video")
            }
            TranscriptBadge(state: track.transcriptState)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(track.title), \(track.displayArtist)\(track.isVideo ? ", video" : "")")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Plays this track")
    }
}

struct TranscriptBadge: View {
    let state: TranscriptionState
    var body: some View {
        switch state {
        case .done: Image(systemName: "text.quote").foregroundStyle(.secondary).font(.caption)
        case .running: ProgressView().controlSize(.mini)
        case .queued: Image(systemName: "clock").foregroundStyle(.tertiary).font(.caption)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
        case .none: EmptyView()
        }
    }
}

struct TrackList: View {
    let title: String
    let tracks: [Track]
    var album: Library.Album? = nil
    @EnvironmentObject var player: Player
    @State private var toDelete: Track?
    @State private var hidden = Set<String>()

    var body: some View {
        List {
            if let album {
                AlbumHeader(album: album).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
            Section {
                HStack(spacing: 12) {
                    Button { if let f = tracks.first { player.shuffle = false; player.play(f, in: tracks) } } label: {
                        Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    Button { if let f = tracks.randomElement() { player.shuffle = true; player.play(f, in: tracks) } } label: {
                        Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large).tint(.white).foregroundStyle(.black)
                .listRowSeparator(.hidden)
            }
            ForEach(tracks.filter { !hidden.contains($0.id) }) { t in
                TrackRow(track: t).onTapGesture { player.play(t, in: tracks) }
                    .contextMenu { TrackMenu(track: t) }
                    .songSwipes(t, favoritesList: title == "Favorites") { toDelete = t }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .songDeleteConfirmation($toDelete) { hidden.insert($0) }
        .navigationTitle(title)
    }
}

struct TrackMenu: View {
    let track: Track
    var body: some View {
        if KidsMode.shared.enabled {
            Button { Library.shared.toggleFavorite(track.id) } label: {
                Label(track.favorite == true ? "Remove from Favorites" : "Add to Favorites", systemImage: track.favorite == true ? "heart.slash" : "heart")
            }
        } else {
            fullMenu
        }
    }

    @MainActor @ViewBuilder var fullMenu: some View {
        Button { SheetRouter.shared.show(.info(track.id)) } label: { Label("Song Info", systemImage: "info.circle") }
        Button { SharePackage.share(track.id) } label: { Label("Share with Lyrics", systemImage: "square.and.arrow.up") }
        Button { KidsMode.shared.toggleAllowed(track.id) } label: {
            Label(track.kidsOK == true ? "Remove from Kids Mode" : "Allow in Kids Mode", systemImage: track.kidsOK == true ? "checkmark.shield.fill" : "checkmark.shield")
        }
        Button { Transcriber.shared.prioritize(track.id) } label: {
            Label("Transcribe Now", systemImage: "waveform.and.mic")
        }
        Menu {
            Button { Transcriber.shared.retranscribe(track.id, language: nil, useLyrics: true) } label: { Label("Find Song Lyrics", systemImage: "music.note.list") }
            Button("Auto-detect") { Transcriber.shared.retranscribe(track.id, language: nil) }
            Button("Arabic – عربي") { Transcriber.shared.retranscribe(track.id, language: Transcriber.arabicLocale) }
            Button("English") { Transcriber.shared.retranscribe(track.id, language: "en-US") }
            Button("Spanish – Español") { Transcriber.shared.retranscribe(track.id, language: "es-US") }
            Button("German – Deutsch") { Transcriber.shared.retranscribe(track.id, language: "de-DE") }
        } label: { Label("Transcribe Again In…", systemImage: "character.bubble") }
        Button { Artwork.shared.retry(track.id) } label: { Label("Find Artwork Again", systemImage: "photo") }
        Button { Library.shared.toggleFavorite(track.id) } label: {
            Label(track.favorite == true ? "Remove from Favorites" : "Add to Favorites", systemImage: track.favorite == true ? "heart.slash" : "heart")
        }
        Button { Separator.shared.separate(track.id) } label: { Label("Make AI Karaoke", systemImage: "wand.and.stars") }
        Menu {
            ForEach(ThemeClassifier.themeOrder, id: \.self) { theme in
                Button { Library.shared.update(track.id) { $0.theme = theme } } label: { Label(theme, systemImage: ThemeStyle.icon(theme)) }
            }
        } label: { Label("Move to Theme", systemImage: "square.grid.2x2") }
    }
}

// MARK: - Library

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showFolderPicker = false
    @State private var showFilePicker = false
    @State private var showPhotosPicker = false
    @State private var showLink = false
    @State private var linkText = ""
    @ObservedObject private var linker = LinkDownloader.shared

    @AppStorage("libraryTab") private var libTab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("Library", selection: $libTab) { Text("Songs").tag(0); Text("Downloads").tag(1); Text("Audiobooks").tag(2); Text("Podcasts").tag(3) }
                    .pickerStyle(.segmented)
                OfflineQuickToggle()
            }
            .padding(.horizontal).padding(.bottom, 6)
            if libTab == 1 {
                DownloadsList()
            } else if libTab == 2 {
                AudiobooksView()
            } else if libTab == 3 {
                LibraryPodcastsView()
            } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if library.tracks.isEmpty && !library.isScanning { EmptyLibrary() }

                    if !library.tracks.isEmpty {
                        HomeHeader()
                        LibraryLinks()
                        DownloadsShelf(tab: $libTab)

                        SmartPlaylistsShelf()

                        ForEach(library.themes, id: \.self) { theme in
                            ThemeShelf(theme: theme, tracks: library.tracks(inTheme: theme))
                        }

                        Text("Recently Added").font(.title2.bold()).padding(.horizontal)
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], spacing: 16) {
                            ForEach(library.tracks.sorted { $0.addedAt > $1.addedAt }.prefix(12)) { t in
                                Button { player.play(t, in: library.tracks) } label: { Tile(track: t) }
                                    .buttonStyle(.plain)
                                    .contextMenu { TrackMenu(track: t) }
                            }
                        }
                        .padding(.horizontal)
                    }
                    Color.clear.frame(height: 80)
                }
            }
            }
            }
            .navigationTitle("Library")
            .refreshable { await library.scan() }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showFilePicker = true } label: { Label("Import Audio or Video Files", systemImage: "doc.badge.plus") }
                        Button { showPhotosPicker = true } label: { Label("Import Videos from Photos", systemImage: "film.stack") }
                        Button { showFolderPicker = true } label: { Label("Add a Folder to Scan", systemImage: "folder.badge.plus") }
                        Button { SheetRouter.shared.show(.pdf(nil)) } label: { Label("Make Audio from PDF", systemImage: "doc.richtext") }
                        Button { linkText = UIPasteboard.general.string ?? ""; showLink = true } label: { Label("Download from Link", systemImage: "link.badge.plus") }
                        Button { Task { await library.scan() } } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    } label: { Image(systemName: "plus.circle.fill").font(.title3) }
                    .accessibilityLabel("Add music")
                    .accessibilityHint("Import files, add a folder, make audio from a PDF, or download from a link")
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    if library.isScanning || linker.active != nil { ProgressView() }
                }
            }
            .alert("Download from Link", isPresented: $showLink) {
                TextField("https://…", text: $linkText)
                Button("Download") { linker.download(linkText) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Paste a direct audio link, podcast episode, archive.org, Dropbox or Google Drive link.") }
            .alert(linker.message ?? "", isPresented: Binding(get: { linker.message != nil }, set: { if !$0 { linker.message = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { library.addFolder(url) }
            }
            .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.audio] + VideoMode.movieTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { library.importFiles(urls) }
            }
            .modifier(PhotosVideoImporter(isPresented: $showPhotosPicker))
        }
    }
}

struct LibraryLink: View {
    let icon: String, title: String, count: Int
    var body: some View {
        HStack {
            Image(systemName: icon).foregroundStyle(.white).frame(width: 36)
            Text(title).font(.title3).foregroundStyle(.primary)
            Spacer()
            Text("\(count)").foregroundStyle(.secondary)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(.vertical, 12)
    }
}

struct EmptyLibrary: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note.list").font(.system(size: 56)).foregroundStyle(.secondary)
            Text("No Audio Yet").font(.title2.bold())
            Text("Songs saved in your Music app show up here automatically. You can also tap + to import files or add a folder from Files, or drop audio into Files › On My iPhone › Melodia.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
        }
        .padding(40).frame(maxWidth: .infinity)
    }
}

struct Tile: View {
    let track: Track
    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 4) {
                ArtworkView(track: track, size: geo.size.width, corner: 10)
                    .overlay(alignment: .bottomTrailing) {
                        if track.isVideo {
                            Image(systemName: "film.fill").font(.caption.weight(.bold)).foregroundStyle(.white)
                                .padding(6).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6)).padding(6)
                        }
                    }
                Text(track.title).font(.subheadline).lineLimit(1)
                Text(track.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .aspectRatio(0.78, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(track.title), \(track.displayArtist)\(track.isVideo ? ", video" : "")")
    }
}

struct ThemeShelf: View {
    let theme: String
    let tracks: [Track]
    @EnvironmentObject var player: Player

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink { TrackList(title: theme, tracks: tracks) } label: {
                HStack(spacing: 6) {
                    Text(theme).font(.title2.bold()).foregroundStyle(.primary)
                    Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(tracks.prefix(20)) { t in
                        Button { player.play(t, in: tracks) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                ArtworkView(track: t, size: 150, corner: 10)
                                Text(t.title).font(.subheadline).lineLimit(1).frame(width: 150, alignment: .leading)
                                Text(t.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 150, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .contextMenu { TrackMenu(track: t) }
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

struct AlbumsGrid: View {
    @EnvironmentObject var library: Library
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], spacing: 16) {
                ForEach(library.albums) { album in
                    NavigationLink { TrackList(title: album.name, tracks: album.tracks.sorted { (Int($0.info?.trackNumber ?? "") ?? 999, $0.title) < (Int($1.info?.trackNumber ?? "") ?? 999, $1.title) }, album: album) } label: {
                        GeometryReader { geo in
                            VStack(alignment: .leading, spacing: 4) {
                                ArtworkView(track: album.tracks.first(where: { $0.artworkFile != nil }) ?? album.tracks.first, size: geo.size.width, corner: 10)
                                Text(album.name).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                                Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .aspectRatio(0.78, contentMode: .fit)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
            Color.clear.frame(height: 80)
        }
        .navigationTitle("Albums")
    }
}

// MARK: - Themes

struct ThemesView: View {
    @EnvironmentObject var library: Library
    var embedded = false
    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
    var content: some View {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                    ForEach(library.themes, id: \.self) { theme in
                        let items = library.tracks(inTheme: theme)
                        NavigationLink { TrackList(title: theme, tracks: items) } label: {
                            ZStack(alignment: .bottomLeading) {
                                LinearGradient(colors: ThemeStyle.colors(theme), startPoint: .topLeading, endPoint: .bottomTrailing)
                                Image(systemName: ThemeStyle.icon(theme))
                                    .font(.system(size: 54)).foregroundStyle(.white.opacity(0.25))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(10)
                                VStack(alignment: .leading) {
                                    Text(theme).font(.headline).foregroundStyle(.white)
                                    Text("\(items.count) item\(items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.white.opacity(0.85))
                                }
                                .padding(12)
                            }
                            .frame(height: 110)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
                Text("Themes come from each file's details and, once transcribed, from what's said in it. Long-press any item to move it.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                Color.clear.frame(height: 80)
            }
            .navigationTitle("Themes")
    }
}

// MARK: - Search (titles, artists and the words inside the audio)

struct SearchView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var query = ""
    @State private var wordHits: [WordHit] = []
    @State private var searchDelete: Track?

    var titleHits: [Track] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let pool = KidsMode.shared.enabled ? library.tracks.filter { $0.kidsOK == true } : library.tracks
        return pool.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) || $0.album.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !titleHits.isEmpty {
                    Section("Songs") {
                        ForEach(titleHits) { t in
                            TrackRow(track: t).onTapGesture { player.play(t, in: titleHits) }.contextMenu { TrackMenu(track: t) }
                                .songSwipes(t, favoritesList: false) { searchDelete = t }
                        }
                    }
                }
                if !wordHits.isEmpty {
                    Section {
                        ForEach(wordHits) { h in
                            Button { player.play(h.track, in: [h.track], startAt: h.time) } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    ArtworkView(track: h.track, size: 40, corner: 5)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(h.track.title) — \(fmtTime(h.time))").font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(h.context).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                            .environment(\.layoutDirection, h.track.isRTL ? .rightToLeft : .leftToRight)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: { Text("In the audio · \(wordHits.count) moment\(wordHits.count == 1 ? "" : "s")") }
                }
                Color.clear.frame(height: 70).listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .overlay {
                if query.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("Search Your Audio").font(.title2.bold())
                        Text("Find songs by name, or every moment a word was said or sung, across all lyrics and transcripts. Tap a result to play from that second.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }.padding(40)
                    .allowsHitTesting(false)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Songs, artists, or spoken words")
            .songDeleteConfirmation($searchDelete) { _ in }
            .task(id: query) {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                let q = query
                let pool = KidsMode.shared.enabled ? library.tracks.filter { $0.kidsOK == true } : library.tracks
                wordHits = q.trimmingCharacters(in: .whitespaces).count < 2 ? [] : await Task.detached(priority: .userInitiated) { AudioSearch.search(q, in: pool) }.value
            }
            .navigationTitle("Search")
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var transcriber: Transcriber
    @AppStorage("transcriptionLanguage") private var language = "auto"
    @AppStorage("arabicLocale") private var arabic = "ar-SA"
    @AppStorage("useOnlineSpeech") private var useOnline = true
    @AppStorage("autoTranscribe") private var autoTranscribe = true
    @AppStorage("autoArtwork") private var autoArtwork = true
    @AppStorage("translateEmail") private var translateEmail = ""
    @AppStorage("geniusToken") private var geniusToken = ""
    @AppStorage("liveLyrics") private var liveLyrics = true
    @AppStorage("crossfadeSeconds") private var crossfade = 0.0
    @AppStorage("gapless") private var gapless = true
    @AppStorage("showFranco") private var showFranco = true
    @AppStorage("francoQaf") private var francoQaf = false
    @AppStorage("francoKh5") private var francoKh5 = true
    @AppStorage("lyricsLayout") private var lyricsLayout = "stacked"
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("creditsOnline") private var creditsOnline = true
    @AppStorage("moodAnalysis") private var moodAnalysis = true

    var body: some View {
        NavigationStack {
            Form {
                OfflineSettingsSection()
                Group {
                Section {
                    Toggle(isOn: $autoTranscribe) { Label("Transcribe Automatically", systemImage: "waveform.badge.mic") }
                    Picker(selection: $language) {
                        Text("Auto-detect").tag("auto")
                        Text("English").tag("en-US")
                        Text("Arabic – عربي").tag(arabic)
                        Text("Spanish – Español").tag("es-US")
                        Text("German – Deutsch").tag("de-DE")
                        Text("French").tag("fr-FR")
                    } label: { Label("Language", systemImage: "globe") }
                    Picker(selection: $arabic) {
                        Text("Saudi / Gulf").tag("ar-SA")
                        Text("UAE").tag("ar-AE")
                        Text("Kuwait").tag("ar-KW")
                        Text("Qatar").tag("ar-QA")
                    } label: { Label("Arabic Dialect", systemImage: "character.bubble") }
                    Toggle(isOn: $useOnline) { Label("Fast Mode (uses internet)", systemImage: "bolt.fill") }
                    if let id = transcriber.currentTrackID, let t = library.track(id) {
                        VStack(alignment: .leading) {
                            Text("Transcribing “\(t.title)”").font(.subheadline)
                            ProgressView(value: transcriber.progress)
                        }
                    }
                    if let err = transcriber.lastError { Text(err).font(.footnote).foregroundStyle(.orange) }
                    Button {
                        for t in library.tracks where t.transcriptState != .done { transcriber.enqueue(t.id) }
                    } label: { Label("Transcribe Everything Now", systemImage: "text.badge.plus") }
                } header: { Label("Live Captions", systemImage: "captions.bubble.fill") } footer: {
                    Text("Fast Mode sends audio to Apple's speech service, which is several times quicker and handles Arabic without any download. With it off, or with no internet, everything stays on this iPhone (Arabic then needs the Arabic Dictation language installed). The song you're playing is always done first, starting where you are.")
                }
                Section {
                    Toggle(isOn: $liveLyrics) { Label("Lyrics on Lock Screen & Dynamic Island", systemImage: "platter.filled.top.iphone") }
                        .onChange(of: liveLyrics) { _ in LiveActivityManager.shared.settingChanged() }
                } header: { Label("Live Lyrics", systemImage: "text.bubble") } footer: {
                    Text("Add the Live Lyrics widget to your Home Screen too: touch and hold the Home Screen, tap +, and search Melodia. The Dynamic Island and Lock Screen are the reliable live view; iOS may delay home-screen widget refreshes by a few seconds or more." + (LiveActivityManager.appGroupAvailable ? "" : "\n\nWidget link: this install's signing removed the App Group, so the home-screen widget can't read what's playing. Re-sign keeping the App Group group.com.johnsaad.audioscribe on both the app and the widget.") + (LiveActivityManager.shared.lastError.map { "\n\nLast Live Activity error: " + $0 } ?? ""))
                }
                Section {
                    NavigationLink { CarSettingsView() } label: { Label("Auto-play in the Car", systemImage: "car.fill") }
                } footer: { Text("Start music, a playlist or a radio station when CarPlay or your car's Bluetooth connects.") }
                Section {
                    SecureField("Genius access token (optional)", text: $geniusToken).textInputAutocapitalization(.never)
                } header: { Label("Find Lyrics by Heard Words", systemImage: "text.magnifyingglass") } footer: {
                    Text("When a song's name doesn't match, Melodia listens to it (Shazam) and, with a free Genius token, searches the lines it heard. Get a token at genius.com/api-clients: create an app, then Generate Access Token.")
                }
                Section {
                    TextField("Email (optional)", text: $translateEmail).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                } header: { Label("Translation", systemImage: "character.book.closed.ar") } footer: {
                    Text("Lyrics translate to Arabic on your iPhone with Google ML Kit: free, unlimited, and offline after a one-time ~30 MB download. MyMemory is only a backup if that fails; an email here raises its daily limit. Each song is translated once and saved.")
                }
                }
                Group {
                Section {
                    VStack(alignment: .leading) {
                        Label(crossfade == 0 ? "Crossfade: Off" : "Crossfade: \(Int(crossfade)) s", systemImage: "arrow.left.arrow.right")
                        Slider(value: $crossfade, in: 0...12, step: 1)
                    }
                    Toggle(isOn: $gapless) { Label("Gapless Playback", systemImage: "infinity") }
                        .disabled(crossfade > 0)
                } header: { Label("Playback", systemImage: "play.circle") } footer: {
                    Text("Crossfade fades the end of a song out and the next one in. Gapless (when crossfade is off) starts the next file the instant the last one ends, for live albums and DJ mixes. Speed (0.5×–2×, pitch kept) is in Now Playing › •••; podcasts and long audio remember their speed.")
                }
                Section {
                    Toggle(isOn: $showTranslation) { Label("Show Translation Under Lyrics", systemImage: "character.book.closed.ar") }
                    Toggle(isOn: $showFranco) { Label("Franco-Arabic Under Arabic Lyrics", systemImage: "textformat.abc") }
                    Picker(selection: $lyricsLayout) {
                        Text("Stacked").tag("stacked")
                        Text("Side by Side").tag("columns")
                    } label: { Label("Layout", systemImage: "rectangle.split.2x1") }
                    Toggle(isOn: $francoQaf) { Label("Write ق as q (instead of 2)", systemImage: "character") }
                    Toggle(isOn: $francoKh5) { Label("Write خ as 5 (instead of kh)", systemImage: "character") }
                } header: { Label("Lyrics Display", systemImage: "text.alignleft") } footer: {
                    Text("Arabic songs can show the Arabic, an English translation and Franco (Latin letters: ع=3, ح=7, ق=2, خ=5) together. Franco is made by rules on your iPhone, so short vowels are a best guess.")
                }
                Section {
                    Toggle(isOn: $creditsOnline) { Label("Look Up Credits Online", systemImage: "person.2.wave.2") }
                } header: { Label("Song Info", systemImage: "info.circle") } footer: {
                    Text("Song Info reads the file's own tags first, then fills gaps (year, genre, album, composer, lyricist) from the free iTunes Search API and MusicBrainz. Only the title and artist are sent.")
                }
                Section {
                    Toggle(isOn: $moodAnalysis) { Label("Sort Songs by Mood", systemImage: "waveform.path") }
                        .onChange(of: moodAnalysis) { on in if on { MoodAnalyzer.shared.analyzeAll() } }
                    NavigationLink { MoodsView() } label: { Label("Mood Mixes", systemImage: "sparkles") }
                } header: { Label("Moods", systemImage: "face.smiling.inverse") }
                Section {
                    NavigationLink { AlarmView() } label: { Label("Wake-Up Alarm", systemImage: "alarm") }
                    NavigationLink { VoiceNotesView() } label: { Label("Voice Notes Studio", systemImage: "mic") }
                    NavigationLink { StorageView() } label: { Label("Storage & Duplicates", systemImage: "internaldrive") }
                    NavigationLink { ShortcutsHelpView() } label: { Label("Siri & Shortcuts", systemImage: "wand.and.rays") }
                    NavigationLink { NarratorSettingsView() } label: { Label("Narrator Voice (PDF to Audio)", systemImage: "person.wave.2") }
                } header: { Label("Tools", systemImage: "wrench.and.screwdriver") }
                }
                Group {
                KidsModeSettings()
                Section {
                    NavigationLink { SoundView() } label: { Label("Equalizer, Boost & 3D Sound", systemImage: "slider.vertical.3") }
                } header: { Label("Sound", systemImage: "hifispeaker.2.fill") }
                Section {
                    Toggle(isOn: $autoArtwork) { Label("Download Album Art", systemImage: "photo.on.rectangle.angled") }
                    Button { Artwork.shared.fillMissing() } label: { Label("Find Better Artwork Now", systemImage: "sparkle.magnifyingglass") }
                } header: { Label("Artwork", systemImage: "photo.stack") } footer: { Text("Uses the cover inside the file first, then the iTunes and Deezer catalogs (only exact artist and title matches). Anything left gets a cover drawn from its theme, so every track has one.") }
                Section {
                    LabeledContent { Text("\(library.tracks.count)") } label: { Label("Items", systemImage: "music.note.list") }
                    LabeledContent { Text("\(library.tracks.filter { $0.transcriptState == .done }.count)") } label: { Label("Transcribed", systemImage: "text.quote") }
                    Button { Task { await library.scan() } } label: { Label("Rescan Now", systemImage: "arrow.clockwise") }
                    Button {
                        for t in library.tracks { library.update(t.id) { $0.theme = ThemeClassifier.classify(track: $0) } }
                    } label: { Label("Re-sort Themes", systemImage: "square.grid.3x3.square") }
                } header: { Label("Library", systemImage: "books.vertical.fill") }
                AboutCommunitySection()
                }
            }
            .navigationTitle("Settings")
        }
    }
}


// MARK: - Spotify-style home header: greeting, theme chips, quick tiles

struct HomeHeader: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    /// Jump back in: recently played first, then newest additions.
    var quick: [Track] {
        var out = Array(library.recentlyPlayed.prefix(6))
        for t in library.tracks.sorted(by: { $0.addedAt > $1.addedAt }) where out.count < 6 && !out.contains(where: { $0.id == t.id }) { out.append(t) }
        return out
    }

    var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 12 ? "Good morning" : (h < 18 ? "Good afternoon" : "Good evening")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(greeting).font(.title.weight(.bold)).padding(.horizontal)
            CommunityCard()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(library.themes, id: \.self) { theme in
                        NavigationLink { TrackList(title: theme, tracks: library.tracks(inTheme: theme)) } label: {
                            Label(theme, systemImage: ThemeStyle.icon(theme))
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Theme.card, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(quick) { t in
                    Button { player.play(t, in: library.tracks) } label: {
                        HStack(spacing: 10) {
                            ArtworkView(track: t, size: 56, corner: 0)
                            Text(t.title).font(.footnote.weight(.bold)).lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if player.current?.id == t.id && player.isPlaying {
                                Image(systemName: "waveform").foregroundStyle(Theme.accent).padding(.trailing, 6)
                            } else if t.favorite == true {
                                Image(systemName: "heart.fill").font(.caption).opacity(0.7).padding(.trailing, 8)
                            }
                        }
                        .frame(height: 56)
                        .overlay(alignment: .bottom) {
                            if let r = t.resumeAt, t.duration > 0 {
                                GeometryReader { g in
                                    Rectangle().fill(.white.opacity(0.8)).frame(width: g.size.width * min(r / t.duration, 1), height: 2)
                                }.frame(height: 2)
                            }
                        }
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .contextMenu { TrackMenu(track: t) }
                }
            }
            .padding(.horizontal)
        }
    }
}


struct LibraryLinks: View {
    @EnvironmentObject var library: Library
    var body: some View {
                        VStack(spacing: 0) {
                            NavigationLink { TrackList(title: "Recently Played", tracks: library.recentlyPlayed) } label: {
                                LibraryLink(icon: "clock.arrow.circlepath", title: "Recently Played", count: library.recentlyPlayed.count)
                            }
                            Divider().padding(.leading, 52)
                            NavigationLink { TrackList(title: "Favorites", tracks: library.favorites) } label: {
                                LibraryLink(icon: "heart.fill", title: "Favorites", count: library.favorites.count)
                            }
                            Divider().padding(.leading, 52)
                            NavigationLink { TrackList(title: "Songs", tracks: library.tracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) } label: {
                                LibraryLink(icon: "music.note", title: "Songs", count: library.tracks.count)
                            }
                            Divider().padding(.leading, 52)
                            NavigationLink { AlbumsGrid() } label: {
                                LibraryLink(icon: "square.stack", title: "Albums", count: library.albums.count)
                            }
                            Divider().padding(.leading, 52)
                            NavigationLink { TrackList(title: "Transcribed", tracks: library.tracks.filter { $0.transcriptState == .done }) } label: {
                                LibraryLink(icon: "text.quote", title: "Transcribed", count: library.tracks.filter { $0.transcriptState == .done }.count)
                            }
                            Group {
                            Divider().padding(.leading, 52)
                            NavigationLink { VideosGrid() } label: {
                                LibraryLink(icon: "film", title: "Videos", count: library.tracks.filter { $0.isVideo }.count)
                            }
                            Divider().padding(.leading, 52)
                            NavigationLink { BookmarksView() } label: {
                                LibraryLink(icon: "bookmark.fill", title: "Bookmarks", count: library.tracks.reduce(0) { $0 + ($1.bookmarks?.count ?? 0) })
                            }
                            Divider().padding(.leading, 52)
                            NavigationLink { VoiceNotesView() } label: {
                                LibraryLink(icon: "mic.fill", title: "Voice Notes", count: library.tracks.filter { $0.theme == "Voice Notes" || $0.location.contains("/Voice Notes/") }.count)
                            }
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal)
    }
}


// MARK: - Song row swipes (right = favorite, left = delete; in Favorites left only removes the favorite)

extension View {
    func songSwipes(_ t: Track, favoritesList: Bool, onDelete: @escaping () -> Void) -> some View {
        modifier(SongSwipes(track: t, favoritesList: favoritesList, onDelete: onDelete))
    }
    /// Asks before deleting a library file; `removed` hides the row at once.
    func songDeleteConfirmation(_ item: Binding<Track?>, removed: @escaping (String) -> Void) -> some View {
        modifier(SongDeleteConfirmation(item: item, removed: removed))
    }
}

struct SongSwipes: ViewModifier {
    let track: Track
    let favoritesList: Bool
    let onDelete: () -> Void
    @EnvironmentObject var library: Library
    func body(content: Content) -> some View {
        let fav = library.track(track.id)?.favorite == true
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { library.toggleFavorite(track.id) } label: {
                    Label(fav ? "Unfavorite" : "Favorite", systemImage: fav ? "heart.slash.fill" : "heart.fill")
                }
                .tint(Color(white: 0.35))
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if favoritesList {
                    Button(role: .destructive) { library.toggleFavorite(track.id) } label: { Label("Remove", systemImage: "heart.slash") }
                } else if track.source == .files && track.rootKey == nil {
                    Button(role: .destructive) { onDelete() } label: { Label("Delete", systemImage: "trash") }
                }
            }
    }
}

struct SongDeleteConfirmation: ViewModifier {
    @Binding var item: Track?
    let removed: (String) -> Void
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    func body(content: Content) -> some View {
        content.confirmationDialog("Delete \"\(item?.title ?? "")\" from this iPhone?", isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }),
                                   titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let t = item {
                    if player.current?.id == t.id { player.pause() }
                    if Storage.deleteFile(t) { removed(t.id); Task { await library.scan() } }
                }
                item = nil
            }
            Button("Cancel", role: .cancel) { item = nil }
        } message: { Text("The file is removed from Melodia's storage. This can't be undone.") }
    }
}
