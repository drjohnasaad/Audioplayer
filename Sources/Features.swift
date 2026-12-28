import SwiftUI

// MARK: - D. Bookmarks

extension Library {
    func addBookmark(_ id: String, at time: Double, note: String) {
        update(id) { $0.bookmarks = ($0.bookmarks ?? []) + [Bookmark(time: time, note: note.trimmingCharacters(in: .whitespacesAndNewlines))] }
        save()
    }
    func removeBookmark(_ id: String, _ b: Bookmark) {
        update(id) { $0.bookmarks?.removeAll { $0.id == b.id } }
        save()
    }

    // MARK: E. Smart playlists
    var mostPlayed: [Track] { tracks.filter { ($0.playCount ?? 0) > 0 }.sorted { ($0.playCount ?? 0) > ($1.playCount ?? 0) }.prefix(50).map { $0 } }
    var recentlyAdded: [Track] {
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        let recent = tracks.filter { $0.addedAt > cutoff }.sorted { $0.addedAt > $1.addedAt }
        return recent.count >= 10 ? recent : Array(tracks.sorted { $0.addedAt > $1.addedAt }.prefix(25))
    }
    var notPlayedLately: [Track] {
        let cutoff = Date().addingTimeInterval(-30 * 86400)
        return tracks.filter { ($0.lastPlayedAt ?? .distantPast) < cutoff && $0.isSongLike }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
    func tracks(mood: String) -> [Track] { tracks.filter { $0.mood == mood }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
}

struct BookmarkRow: View {
    let track: Track
    let b: Bookmark
    var showTitle = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "bookmark.fill").foregroundStyle(.white.opacity(0.8))
            VStack(alignment: .leading, spacing: 2) {
                if showTitle { Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1) }
                Text(b.note.isEmpty ? "Bookmark" : b.note).font(showTitle ? .caption : .body).lineLimit(2)
                    .foregroundStyle(showTitle ? .secondary : .primary)
            }
            Spacer()
            Text(fmtTime(b.time)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

/// Bookmarks of one song (sheet from Now Playing).
struct SongBookmarksSheet: View {
    let trackID: String
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) private var dismiss
    @State private var note = ""
    var body: some View {
        NavigationStack {
            List {
                if let t = library.track(trackID) {
                    Section {
                        HStack {
                            TextField("Note (optional)", text: $note)
                            Button { library.addBookmark(t.id, at: player.current?.id == t.id ? player.time : 0, note: note); note = "" } label: {
                                Label("Add at \(fmtTime(player.current?.id == t.id ? player.time : 0))", systemImage: "bookmark")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Section("Bookmarks") {
                        let bs = (t.bookmarks ?? []).sorted { $0.time < $1.time }
                        if bs.isEmpty { Text("No bookmarks yet.").foregroundStyle(.secondary) }
                        ForEach(bs) { b in
                            BookmarkRow(track: t, b: b).onTapGesture {
                                if player.current?.id == t.id { player.seek(b.time) } else { player.play(t, in: [t], startAt: b.time) }
                                dismiss()
                            }
                            .swipeActions { Button(role: .destructive) { library.removeBookmark(t.id, b) } label: { Label("Delete", systemImage: "trash") } }
                        }
                    }
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

/// All bookmarks across the library.
struct BookmarksView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    var body: some View {
        let items = library.tracks.filter { !($0.bookmarks ?? []).isEmpty }
        List {
            if items.isEmpty {
                Text("Add bookmarks from Now Playing (••• › Add Bookmark) to jump back to a moment later.").foregroundStyle(.secondary)
            }
            ForEach(items) { t in
                Section(t.title) {
                    ForEach((t.bookmarks ?? []).sorted { $0.time < $1.time }) { b in
                        BookmarkRow(track: t, b: b).onTapGesture { player.play(t, in: [t], startAt: b.time) }
                            .swipeActions { Button(role: .destructive) { library.removeBookmark(t.id, b) } label: { Label("Delete", systemImage: "trash") } }
                    }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .navigationTitle("Bookmarks")
    }
}

// MARK: - E/S. Smart playlists shelf on Library home

struct SmartPlaylistsShelf: View {
    @EnvironmentObject var library: Library
    struct Card: Identifiable { let id: String; let title: String; let icon: String; let count: Int; let tracks: [Track] }

    var body: some View {
        let cards: [Card] = [
            Card(id: "most", title: "Most Played", icon: "flame.fill", count: library.mostPlayed.count, tracks: library.mostPlayed),
            Card(id: "new", title: "Recently Added", icon: "sparkles", count: library.recentlyAdded.count, tracks: library.recentlyAdded),
            Card(id: "old", title: "Not Played in 30 Days", icon: "hourglass", count: library.notPlayedLately.count, tracks: library.notPlayedLately),
            Card(id: "fav", title: "Favorites", icon: "heart.fill", count: library.favorites.count, tracks: library.favorites)
        ] + MoodAnalyzer.moods.map { m in
            let ts = library.tracks(mood: m)
            return Card(id: "mood-" + m, title: m + " Mix", icon: MoodAnalyzer.icon(m), count: ts.count, tracks: ts)
        }.filter { $0.count > 0 }
        VStack(alignment: .leading, spacing: 10) {
            Text("Smart Playlists").font(.title2.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(cards) { c in
                        NavigationLink { TrackList(title: c.title, tracks: c.tracks) } label: { SmartCard(title: c.title, icon: c.icon, count: c.count) }
                            .buttonStyle(.plain)
                    }
                    NavigationLink { ThemesView(embedded: true) } label: { SmartCard(title: "By Theme", icon: "square.grid.2x2.fill", count: library.themes.count, unit: "themes") }
                        .buttonStyle(.plain)
                    NavigationLink { MoodsView() } label: { SmartCard(title: "By Mood", icon: "waveform.path", count: MoodAnalyzer.moods.filter { !library.tracks(mood: $0).isEmpty }.count, unit: "moods") }
                        .buttonStyle(.plain)
                }
                .padding(.horizontal)
            }
        }
    }
}

struct SmartCard: View {
    let title: String, icon: String, count: Int
    var unit = "songs"
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).font(.system(size: 26, weight: .semibold))
            Spacer()
            Text(title).font(.system(size: 15, weight: .bold)).lineLimit(2).multilineTextAlignment(.leading)
            Text("\(count) \(unit)").font(.caption).foregroundStyle(.secondary)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: 140, height: 140, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct MoodsView: View {
    @EnvironmentObject var library: Library
    @ObservedObject private var mood = MoodAnalyzer.shared
    var body: some View {
        List {
            ForEach(MoodAnalyzer.moods, id: \.self) { m in
                let ts = library.tracks(mood: m)
                NavigationLink { TrackList(title: m + " Mix", tracks: ts) } label: {
                    LibraryLink(icon: MoodAnalyzer.icon(m), title: m, count: ts.count)
                }
            }
            Section {
                if mood.running { HStack { ProgressView(); Text("Listening to your songs… \(mood.done) done").foregroundStyle(.secondary) } }
                else { Button { mood.analyzeAll() } label: { Label("Analyze New Songs", systemImage: "waveform.badge.magnifyingglass") } }
            } footer: {
                Text("Moods come from a 30-second sample of each song analysed on your iPhone: loudness, tempo and brightness. Faith & Worship songs go in Worship.")
            }
        }
        .navigationTitle("Moods")
    }
}

// MARK: - L. Search inside all audio (word-level, with timestamps)

struct WordHit: Identifiable {
    let id = UUID()
    let track: Track
    let time: Double
    let context: String
}

enum AudioSearch {
    static func fold(_ s: String) -> String {
        s.lowercased().folding(options: [.diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "[أإآ]", with: "ا", options: .regularExpression)
    }

    /// Every place the query is said or sung, with the audio time of its first word.
    static func search(_ query: String, in tracks: [Track], limit: Int = 200) -> [WordHit] {
        let qWords = fold(query).split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        guard !qWords.isEmpty else { return [] }
        var out: [WordHit] = []
        for t in tracks {
            let sync = t.sync
            let isLyrics = t.captionSource == "lyrics"
            var words = t.words ?? []
            if words.isEmpty {
                for l in t.transcript {
                    let parts = l.text.split(separator: " ")
                    let step = l.duration / Double(max(parts.count, 1))
                    for (j, p) in parts.enumerated() { words.append(TranscriptSegment(start: l.start + Double(j) * step, duration: step, text: String(p))) }
                }
            }
            guard words.count >= qWords.count else { continue }
            let folded = words.map { fold($0.text).trimmingCharacters(in: .punctuationCharacters) }
            var i = 0
            var lastHit = -10.0
            while i + qWords.count <= folded.count {
                var ok = true
                for (k, q) in qWords.enumerated() {
                    let w = folded[i + k]
                    if k == qWords.count - 1 ? !w.hasPrefix(q) : w != q { ok = false; break }
                }
                if ok {
                    let start = words[i].start
                    let audio = isLyrics ? sync.toAudio(start) : start
                    if audio - lastHit > 4 {
                        let a = max(0, i - 5), b = min(words.count, i + qWords.count + 6)
                        let ctx = (a > 0 ? "…" : "") + words[a..<b].map(\.text).joined(separator: " ") + (b < words.count ? "…" : "")
                        out.append(WordHit(track: t, time: max(0, audio), context: ctx))
                        lastHit = audio
                        if out.count >= limit { return out }
                    }
                    i += qWords.count
                } else { i += 1 }
            }
        }
        return out
    }
}

// MARK: - M. Learn a song

struct LearnSheet: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @ObservedObject private var separator = Separator.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let t = player.current.flatMap({ library.track($0.id) }) {
                    Section {
                        if let line = currentLine(t, time: player.time) {
                            Text(line).font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: t.isRTL ? .trailing : .leading)
                            if t.isRTL, UserDefaults.standard.object(forKey: "showFranco") as? Bool ?? true {
                                Text(Franco.transliterate(line)).foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Button { player.skip(-5) } label: { Image(systemName: "gobackward.5") }
                            Spacer()
                            Button { player.toggle() } label: { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title) }
                            Spacer()
                            Button { player.skip(5) } label: { Image(systemName: "goforward.5") }
                        }
                        .buttonStyle(.borderless).font(.title2).padding(.vertical, 4)
                        Text(fmtTime(player.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    }
                    Section {
                        Button { player.loopCurrentLine() } label: { Label("Repeat This Line", systemImage: "repeat.1") }
                        HStack {
                            Button { player.setLoopA() } label: { Text(player.loopA.map { "A  " + fmtTime($0) } ?? "Set A") .frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered)
                            Button { player.setLoopB() } label: { Text(player.loopB.map { "B  " + fmtTime($0) } ?? "Set B").frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered).disabled(player.loopA == nil)
                        }
                        Toggle(isOn: $player.loopOn) { Label("Loop A–B", systemImage: "repeat") }
                            .disabled(player.loopA == nil || player.loopB == nil)
                        if player.loopA != nil { Button(role: .destructive) { player.clearLoop() } label: { Label("Clear Loop", systemImage: "xmark.circle") } }
                    } header: { Text("Loop") }
                    Section {
                        SpeedPicker()
                    } header: { Text("Speed (pitch stays the same)") }
                    Section {
                        Picker("Hear", selection: Binding(get: { player.voiceMode }, set: { player.setVoiceMode($0) })) {
                            ForEach(VoiceMode.allCases) { m in Text(m.title).tag(m) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        if !separator.isReady(t.id) {
                            if let p = separator.progress[t.id] {
                                ProgressView(value: p) { Text("Making AI karaoke…") }
                            } else {
                                Button { separator.separate(t.id) } label: { Label("Make AI Karaoke (real vocals / music stems)", systemImage: "wand.and.stars") }
                            }
                        }
                    } header: { Text("Vocals / Instrumental") } footer: {
                        Text(separator.isReady(t.id) ? "Using the AI-separated stems." : "Until AI karaoke is made, Karaoke and Vocals Only use a quick stereo filter.")
                    }
                } else {
                    Text("Play a song first.").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Learn This Song")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { player.learning = true }
            .onDisappear { player.learning = false }
        }
        .preferredColorScheme(.dark)
    }
}

struct SpeedPicker: View {
    @EnvironmentObject var player: Player
    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(String(format: "%.3g×", player.rate)).font(.title3.monospacedDigit().weight(.bold))
                Spacer()
                if player.rate != 1 { Button("Reset") { player.setRate(1) }.buttonStyle(.borderless) }
            }
            Slider(value: Binding(get: { Double(player.rate) }, set: { player.setRate(Float(($0 * 20).rounded() / 20)) }), in: 0.5...2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Player.speeds, id: \.self) { s in
                        Button { player.setRate(s) } label: {
                            Text(String(format: "%.3g×", s)).font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(abs(player.rate - s) < 0.01 ? Color.white : Theme.card))
                                .foregroundStyle(abs(player.rate - s) < 0.01 ? Color.black : Color.white)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - One place that presents feature sheets (works from Library and from Now Playing)

@MainActor
final class SheetRouter: ObservableObject {
    static let shared = SheetRouter()
    enum Item: Identifiable {
        case info(String), bookmarks(String), talk(String), ask(String), learn, sing, meaning(LyricActions.LineRef), pdf(URL?), voiceNotes
        var id: String {
            switch self {
            case .pdf(let u): return "pdf" + (u?.path ?? "")
            case .voiceNotes: return "voiceNotes"
            case .info(let s): return "info" + s
            case .bookmarks(let s): return "bm" + s
            case .talk(let s): return "talk" + s
            case .ask(let s): return "ask" + s
            case .learn: return "learn"
            case .sing: return "sing"
            case .meaning(let r): return "meaning\(r.id)"
            }
        }
    }
    @Published var item: Item?
    @Published var nowPlayingOpen = false
    /// Set by Shortcuts / URL actions: open the Now Playing screen, switch tab, show Free Music.
    @Published var nowPlayingRequested = false
    @Published var tab = 0
    @Published var freeMusicRequested = 0
    func show(_ i: Item) {
        if item != nil { item = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.item = i } } else { item = i }
    }

    @ViewBuilder static func view(_ i: Item) -> some View {
        switch i {
        case .info(let id): SongInfoSheet(trackID: id)
        case .bookmarks(let id): SongBookmarksSheet(trackID: id)
        case .talk(let id): TalkToolsSheet(trackID: id)
        case .ask(let id):
            if let t = Library.shared.track(id) ?? (Player.shared.current?.id == id ? Player.shared.current : nil) {
                AskEpisodeSheet(target: AskTarget.track(t), onlineURL: t.rootKey == "stream" ? t.location : nil)
            }
        case .learn: LearnSheet()
        case .sing: SingAlongSheet()
        case .meaning(let r): LineMeaningSheet(ref: r)
        case .pdf(let u): PdfRouteSheet(initial: u)
        case .voiceNotes: NavigationStack { VoiceNotesView().toolbar { ToolbarItem(placement: .cancellationAction) { CloseButton() } } }.preferredColorScheme(.dark)
        }
    }
}

struct RoutedSheets: ViewModifier {
    let inNowPlaying: Bool
    @ObservedObject private var router = SheetRouter.shared
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var transcriber: Transcriber
    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { router.nowPlayingOpen == inNowPlaying ? router.item : nil },
                                    set: { if $0 == nil { router.item = nil } })) { i in
            SheetRouter.view(i).environmentObject(library).environmentObject(player).environmentObject(transcriber)
        }
    }
}

struct CloseButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { Button("Close") { dismiss() } }
}
