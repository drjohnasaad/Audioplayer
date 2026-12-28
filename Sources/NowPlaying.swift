import SwiftUI
import MediaPlayer
import AVKit

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @ObservedObject private var epLyrics = EpisodeLyrics.shared

    var body: some View {
        if let t = player.current {
            HStack(spacing: 12) {
                ArtworkView(track: library.track(t.id) ?? t, size: 44, corner: 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .accessibilityLabel("Now playing: \(t.title)")
                    if let line = currentLine(epLyrics.display(library.track(t.id) ?? t), time: player.time) {
                        Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Text(t.displayArtist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3).frame(width: 44, height: 44) }
                    .accessibilityLabel("Next track")
            }
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.horizontal, 8).padding(.bottom, 4)
        }
    }
}

func currentLine(_ t: Track, time: Double) -> String? {
    let lt = t.sync.toLyrics(time)
    guard let l = t.transcript.last(where: { $0.start <= lt + 0.2 }), lt < l.start + l.duration + 3 else { return nil }
    return l.text
}

func nextLine(_ t: Track, time: Double) -> String? {
    let lt = t.sync.toLyrics(time)
    return t.transcript.first(where: { $0.start > lt + 0.2 })?.text
}

struct NowPlayingView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @EnvironmentObject var transcriber: Transcriber
    @AppStorage("showLyrics") private var showTranscript = true
    @State private var showSound = false
    @State private var showLyricsText = false
    @State private var addingBookmark = false
    @State private var bookmarkNote = ""
    @ObservedObject private var video = VideoMode.shared
    @ObservedObject private var epLyrics = EpisodeLyrics.shared
    @ObservedObject private var podcasts = PodcastStore.shared
    @State private var allEpisodesShow: PodcastShow?

    var track: Track? { (player.current.flatMap { library.track($0.id) } ?? player.current).map { epLyrics.display($0) } }

    var body: some View {
        if let t = track {
            ZStack {
                VStack(spacing: 18) {
                    Capsule().fill(.white.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 8)

                    if showTranscript {
                        TranscriptView(track: t)
                    } else {
                        Spacer(minLength: 0)
                        ArtworkView(track: t, size: min(UIScreen.main.bounds.width - 60, 340), corner: 14)
                            .shadow(color: .black.opacity(0.4), radius: 24, y: 12)
                            .scaleEffect(player.isPlaying ? 1 : 0.85)
                            .animation(.spring(response: 0.45, dampingFraction: 0.7), value: player.isPlaying)
                        Spacer(minLength: 0)
                    }

                    if t.isVideo { VideoModeToggle() }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.title2.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                            HStack(spacing: 6) {
                                Text(t.displayArtist).font(.callout.weight(.medium)).opacity(0.7).lineLimit(1)
                                if player.rate != 1 {
                                    Text(String(format: "%.3g×", player.rate)).font(.caption.weight(.bold))
                                        .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(.white.opacity(0.18)))
                                }
                                if player.loopOn { Image(systemName: "repeat").font(.caption.weight(.bold)).opacity(0.8) }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { if !KidsMode.shared.enabled { SheetRouter.shared.show(.info(t.id)) } }
                        Spacer()
                        Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { library.toggleFavorite(t.id) } } label: {
                            Image(systemName: t.favorite == true ? "heart.fill" : "heart")
                                .font(.system(size: 26, weight: .semibold))
                                .scaleEffect(t.favorite == true ? 1.1 : 1)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(t.favorite == true ? "Remove from Favorites" : "Add to Favorites")
                        if let pod = podcasts.context(for: t) {
                            Button { podcasts.toggleBookmark(pod) } label: {
                                Image(systemName: podcasts.isBookmarked(pod.ep.id) ? "star.fill" : "star")
                                    .font(.system(size: 24, weight: .semibold)).frame(width: 40, height: 44)
                            }
                            .accessibilityLabel(podcasts.isBookmarked(pod.ep.id) ? "Remove episode bookmark" : "Bookmark episode")
                        }
                        if !KidsMode.shared.enabled {
                        Menu { TrackMenu(track: t) } label: {
                            Image(systemName: "ellipsis.circle.fill").font(.title2).symbolRenderingMode(.hierarchical)
                        }
                        .accessibilityLabel("More options")
                        }
                    }

                    ZStack {
                        SoundWave().frame(height: 44).offset(y: -14).allowsHitTesting(false)
                        Scrubber(time: player.time, duration: max(player.duration, t.duration)) { player.seek($0) }
                    }

                    // Transport: three big controls, evenly spaced, like Apple Music. Long audio gets skip buttons instead.
                    let long = max(player.duration, t.duration) > 600
                    HStack {
                        Button { player.shuffle.toggle() } label: {
                            Image(systemName: "shuffle").font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(player.shuffle ? Theme.accent : .white.opacity(0.85))
                                .overlay(alignment: .bottom) { if player.shuffle { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 10) } }
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Shuffle")
                        .accessibilityValue(player.shuffle ? "On" : "Off")
                        Spacer()
                        TransportButton(icon: long ? "gobackward.15" : "backward.end.fill", size: 30, label: long ? "Back 15 seconds" : "Previous track") {
                            long ? player.skip(-15) : player.previous()
                        }
                        Spacer()
                        Button { player.toggle() } label: {
                            ZStack {
                                Circle().fill(.white)
                                if player.loading { ProgressView().tint(.black) }
                                else {
                                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                        .font(.system(size: 30, weight: .black))
                                        .foregroundStyle(.black)
                                        .offset(x: player.isPlaying ? 0 : 2)
                                        .transition(.scale.combined(with: .opacity))
                                        .id(player.isPlaying)
                                }
                            }
                            .frame(width: 70, height: 70)
                            .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: player.isPlaying)
                        }
                        .buttonStyle(PressScale())
                        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                        Spacer()
                        TransportButton(icon: long ? "goforward.30" : "forward.end.fill", size: 30, label: long ? "Forward 30 seconds" : "Next track") {
                            long ? player.skip(30) : player.next()
                        }
                        Spacer()
                        Button { player.repeatOne.toggle() } label: {
                            Image(systemName: "repeat.1").font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(player.repeatOne ? Theme.accent : .white.opacity(0.85))
                                .overlay(alignment: .bottom) { if player.repeatOne { Circle().fill(Theme.accent).frame(width: 4, height: 4).offset(y: 10) } }
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Repeat this song")
                        .accessibilityValue(player.repeatOne ? "On" : "Off")
                    }

                    VolumeBar().frame(height: 34)

                    if let e = player.loadError { Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote) }

                    // Bottom row: captions, voice/karaoke, sound, AirPlay, more
                    HStack {
                        BottomIcon(icon: showTranscript ? "quote.bubble.fill" : "quote.bubble", on: showTranscript) {
                            withAnimation(.spring()) { showTranscript.toggle() }
                        }
                        .accessibilityLabel(showTranscript ? "Hide lyrics" : "Show lyrics")
                        Spacer()
                        TranslateButton(track: t, showLyrics: $showTranscript)
                        Spacer()
                        if AskTarget.eligible(t) && !KidsMode.shared.enabled && t.rootKey != "stream-live" {
                            BottomIcon(icon: "bubble.left.and.text.bubble.right", on: false) { SheetRouter.shared.show(.ask(t.id)) }
                                .accessibilityLabel("Ask this episode")
                            Spacer()
                        }
                        Menu {
                            ForEach(VoiceMode.allCases) { m in
                                Button { player.setVoiceMode(m) } label: {
                                    Label(m.title + (player.voiceMode == m ? "  ✓" : ""), systemImage: m.icon)
                                }
                            }
                            if !Separator.shared.isReady(t.id) {
                                Button { Separator.shared.separate(t.id) } label: { Label("Make AI Karaoke", systemImage: "wand.and.stars") }
                            }
                        } label: {
                            BottomIconLabel(icon: player.voiceMode.icon, on: player.voiceMode != .original)
                        }
                        .accessibilityLabel("Voice and karaoke")
                        .accessibilityValue(player.voiceMode.title)
                        Spacer()
                        BottomIcon(icon: player.spatial3D ? "airpodspro" : "slider.vertical.3", on: player.spatial3D || player.boostDB > 0) { showSound = true }
                            .accessibilityLabel("Sound settings")
                        Spacer()
                        Group {
                        SleepMenu()
                        Spacer()
                        AirPlayButton().frame(width: 30, height: 30).accessibilityLabel("AirPlay")
                        Spacer()
                        Menu {
                            if let pod = podcasts.context(for: t) {
                                Button { allEpisodesShow = pod.show } label: { Label("All Episodes · Previous Episodes", systemImage: "list.number") }
                            }
                            if !KidsMode.shared.enabled {
                                Button { SheetRouter.shared.show(.info(t.id)) } label: { Label("Song Info", systemImage: "info.circle") }
                                Button { bookmarkNote = ""; addingBookmark = true } label: { Label("Add Bookmark at \(fmtTime(player.time))", systemImage: "bookmark") }
                                Button { SheetRouter.shared.show(.bookmarks(t.id)) } label: { Label("Bookmarks (\(t.bookmarks?.count ?? 0))", systemImage: "bookmark.circle") }
                            }
                            Menu {
                                ForEach(Player.speeds, id: \.self) { sp in
                                    Button { player.setRate(sp) } label: { Text(String(format: "%.3g×", sp) + (abs(player.rate - sp) < 0.01 ? "  ✓" : "")) }
                                }
                            } label: { Label("Speed (\(String(format: "%.3g×", player.rate)))", systemImage: "speedometer") }
                            Button { SheetRouter.shared.show(.learn) } label: { Label("Learn This Song (A–B loop, slow)", systemImage: "graduationcap") }
                            if !t.transcript.isEmpty {
                                Button { SheetRouter.shared.show(.sing) } label: { Label("Sing Along (score)", systemImage: "music.mic") }
                            }
                            if !KidsMode.shared.enabled {
                                if AskTarget.eligible(t) && t.rootKey != "stream-live" {
                                    Button { SheetRouter.shared.show(.ask(t.id)) } label: { Label("Ask this Episode", systemImage: "bubble.left.and.text.bubble.right") }
                                }
                                if !t.transcript.isEmpty {
                                    Button { SheetRouter.shared.show(.talk(t.id)) } label: { Label("Summary, Chapters & Verses", systemImage: "list.bullet.rectangle") }
                                }
                                Button { SharePackage.share(t.id) } label: { Label("Share with Lyrics", systemImage: "square.and.arrow.up") }
                            }
                            if !t.transcript.isEmpty {
                                Button { showLyricsText = true } label: { Label("Translate with iPhone (unlimited)", systemImage: "character.bubble") }
                            }
                            if !long {
                                Button { player.skip(-15) } label: { Label("Back 15 Seconds", systemImage: "gobackward.15") }
                                Button { player.skip(15) } label: { Label("Forward 15 Seconds", systemImage: "goforward.15") }
                            } else {
                                Button { player.previous() } label: { Label("Previous", systemImage: "backward.fill") }
                                Button { player.next() } label: { Label("Next", systemImage: "forward.fill") }
                            }
                        } label: {
                            BottomIconLabel(icon: "ellipsis", on: false)
                        }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 10)
                }
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(.white)
                .tint(.white)
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                // Spotify-style: the cover's colour fading into black
                LinearGradient(colors: [Color(Artwork.shared.color(for: t)), Color(Artwork.shared.color(for: t)).opacity(0.55), .black],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.6), value: t.id)
            }
            .presentationDragIndicator(.hidden)
            .sheet(isPresented: $showSound) { SoundView().environmentObject(player) }
            .fullScreenCover(isPresented: Binding(get: { video.active }, set: { if !$0 { player.exitVideo() } })) {
                VideoScreen().environmentObject(player)
            }
            .sheet(isPresented: $showLyricsText) { LyricsTextSheet(track: t) }
            .sheet(item: $allEpisodesShow) { show in AllEpisodesSheet(show: show).environmentObject(player).environmentObject(library) }
            .modifier(RoutedSheets(inNowPlaying: true))
            .alert("Add Bookmark", isPresented: $addingBookmark) {
                TextField("Note (optional)", text: $bookmarkNote)
                Button("Add") { library.addBookmark(t.id, at: player.time, note: bookmarkNote) }
                Button("Cancel", role: .cancel) {}
            } message: { Text("At \(fmtTime(player.time))") }
        }
    }

    func fmt(_ s: Double) -> String {
        guard s.isFinite else { return "0:00" }
        let x = Int(s)
        return x >= 3600 ? String(format: "%d:%02d:%02d", x / 3600, x % 3600 / 60, x % 60)
                         : String(format: "%d:%02d", x / 60, x % 60)
    }
}

func fmtTime(_ s: Double) -> String {
    guard s.isFinite, s >= 0 else { return "0:00" }
    let x = Int(s)
    return x >= 3600 ? String(format: "%d:%02d:%02d", x / 3600, x % 3600 / 60, x % 60)
                     : String(format: "%d:%02d", x / 60, x % 60)
}

/// Apple Music–style progress bar: drag anywhere on it, it grows while held, seeks when released.
struct Scrubber: View {
    let time: Double
    let duration: Double
    let onSeek: (Double) -> Void
    @State private var dragValue: Double?

    var body: some View {
        let shown = dragValue ?? time
        let frac = duration > 0 ? min(max(shown / duration, 0), 1) : 0
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    Capsule().fill(.white.opacity(dragValue == nil ? 0.75 : 1))
                        .frame(width: max(geo.size.width * frac, 0))
                }
                .frame(height: dragValue == nil ? 7 : 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard duration > 0 else { return }
                        dragValue = min(max(g.location.x / geo.size.width, 0), 1) * duration
                    }
                    .onEnded { g in
                        guard duration > 0 else { return }
                        let v = min(max(g.location.x / geo.size.width, 0), 1) * duration
                        onSeek(v)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { dragValue = nil }
                    })
                .animation(.easeOut(duration: 0.15), value: dragValue == nil)
            }
            .frame(height: 30)
            HStack {
                Text(fmtTime(shown))
                Spacer()
                Text("-" + fmtTime(max(duration - shown, 0)))
            }
            .font(.caption.monospacedDigit()).opacity(0.7)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue("\(fmtTime(shown)) of \(fmtTime(duration))")
        .accessibilityAdjustableAction { dir in
            guard duration > 0 else { return }
            switch dir {
            case .increment: onSeek(min(time + 15, duration))
            case .decrement: onSeek(max(time - 15, 0))
            @unknown default: break
            }
        }
    }
}

/// Lays words out left-to-right (or right-to-left for Arabic) and wraps them like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 7
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += lineH + lineSpacing; lineH = 0 }
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
        return CGSize(width: width, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > bounds.width { x = 0; y += lineH + lineSpacing; lineH = 0 }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}

/// Live captions: words light up as they're spoken. Tap any word to jump the audio to it.
struct TranscriptView: View {
    let track: Track
    @EnvironmentObject var player: Player
    @EnvironmentObject var transcriber: Transcriber
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showFranco") private var showFranco = true
    @AppStorage("lyricsLayout") private var lyricsLayout = "stacked"
    @ObservedObject private var art = Artwork.shared
    @State private var showSyncBar = false

    struct Line: Identifiable { let id: Int; let start: Double; let end: Double; let words: [TranscriptSegment] }

    /// Lines with their own words. Old (v1) transcripts have no word timing, so their words are spread evenly.
    var lines: [Line] {
        let words = track.words ?? []
        if !words.isEmpty {
            var out: [Line] = []
            var wi = 0
            for (i, l) in track.transcript.enumerated() {
                let end = l.start + l.duration + 0.01
                var ws: [TranscriptSegment] = []
                while wi < words.count, words[wi].start < end { ws.append(words[wi]); wi += 1 }
                if !ws.isEmpty { out.append(Line(id: i, start: l.start, end: end, words: ws)) }
            }
            return out
        }
        return track.transcript.enumerated().map { i, l in
            let parts = l.text.split(separator: " ").map(String.init)
            let step = l.duration / Double(max(parts.count, 1))
            let ws = parts.enumerated().map { j, p in TranscriptSegment(start: l.start + Double(j) * step, duration: step, text: p) }
            return Line(id: i, start: l.start, end: l.start + l.duration, words: ws)
        }
    }

    var body: some View {
        let ls = lines
        let sync = track.sync
        let now = sync.toLyrics(player.time)
        let active = ls.lastIndex(where: { $0.start <= now + 0.15 })
        Group {
            if !ls.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(Array(ls.enumerated()), id: \.element.id) { idx, line in
                                LyricLineView(trackID: track.id, sync: sync, line: line, idx: idx, active: active, now: now, rtl: track.isRTL,
                                              translation: showTranslation ? lineTranslation(line.id) : nil,
                                              franco: showFranco ? lineFranco(line) : nil,
                                              columns: lyricsLayout == "columns")
                                    .id(line.id)
                            }
                            if track.transcriptState == .running || track.transcriptState == .queued {
                                HStack(spacing: 8) {
                                    ProgressView().tint(.white)
                                    Text("Still transcribing… \(Int((transcriber.currentTrackID == track.id ? transcriber.progress : 0) * 100))%")
                                        .opacity(0.8)
                                }
                            }
                        }
                        .padding(.vertical, 140)
                    }
                    .onChange(of: active) { new in
                        if let new, ls.indices.contains(new) {
                            withAnimation(.easeInOut(duration: 0.45)) { proxy.scrollTo(ls[new].id, anchor: UnitPoint(x: 0.5, y: 0.35)) }
                        }
                    }
                    .mask(LinearGradient(colors: [.clear, .black, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
                }
                .overlay(alignment: .topTrailing) {
                    if !showSyncBar {
                        Button { withAnimation(.spring()) { showSyncBar = true } } label: {
                            Image(systemName: "timer").font(.system(size: 15, weight: .semibold))
                                .padding(9).background(.white.opacity(0.12), in: Circle())
                        }
                        .buttonStyle(PressScale())
                        .padding(.top, 4)
                    }
                }
                .overlay(alignment: .bottom) {
                    if showSyncBar {
                        SyncBar(track: track) { withAnimation(.spring()) { showSyncBar = false } }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else if track.id.hasPrefix("stream-podcast-") {
                EpisodeLyricsPlaceholder(track: track)
            } else {
                switch track.transcriptState {
                case .done:
                    placeholder("No words found", "This one sounds like music without clear vocals. If it's in Arabic or English, try the other language from the ••• menu.")
                case .running:
                    VStack(spacing: 12) {
                        ProgressView(value: transcriber.currentTrackID == track.id ? transcriber.progress : 0).frame(width: 200).tint(.white)
                        Text("Listening… words will appear here in a few seconds").opacity(0.8).multilineTextAlignment(.center)
                    }.frame(maxHeight: .infinity)
                case .queued:
                    placeholder("Starting soon", "It's next in line.")
                case .failed:
                    VStack(spacing: 10) {
                        placeholder("Couldn't transcribe", transcriber.lastError ?? "Try again from the menu.")
                        Button("Try Again") { Transcriber.shared.enqueue(track.id, front: true) }.buttonStyle(.bordered)
                    }
                case .none:
                    VStack(spacing: 10) {
                        placeholder("Not transcribed yet", "")
                        Button("Transcribe Now") { Transcriber.shared.prioritize(track.id) }.buttonStyle(.bordered)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
        .background {
            // the singer's photo (or the cover) faintly behind the lyrics
            GeometryReader { geo in
                let img = art.artistImage(for: track) ?? art.image(for: track)
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .opacity(0.22)
                        .saturation(0.6)
                        .mask(LinearGradient(colors: [.clear, .black, .black, .clear], startPoint: .top, endPoint: .bottom))
                        .id(art.version)
                }
            }
            .padding(.horizontal, -24)
            .allowsHitTesting(false)
        }
    }

    /// Arabic songs show the English translation; others show the Arabic one.
    func lineTranslation(_ i: Int) -> String? {
        let arr = track.isRTL ? track.translationEN : track.translation
        return arr.flatMap { i < $0.count ? $0[i] : nil }
    }

    /// Franco under Arabic lyrics (or under the Arabic translation of other songs when it's shown).
    func lineFranco(_ line: Line) -> String? {
        if track.isRTL || Franco.containsArabic(line.words.first?.text ?? "") {
            return Franco.transliterate(line.words.map(\.text).joined(separator: " "))
        }
        return nil
    }

    func placeholder(_ title: String, _ sub: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "text.quote").font(.largeTitle).opacity(0.6)
            Text(title).font(.headline)
            if !sub.isEmpty { Text(sub).font(.subheadline).opacity(0.7).multilineTextAlignment(.center) }
        }
        .frame(maxHeight: .infinity)
    }
}

struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.85 : 1)
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.15 : 0)).padding(-6))
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct TransportButton: View {
    let icon: String
    let size: CGFloat
    var label: String = ""
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .semibold))
                .frame(width: 64, height: 64).contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(label)
    }
}

struct BottomIconLabel: View {
    let icon: String
    let on: Bool
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 19, weight: .semibold))
            .frame(width: 40, height: 40)
            .foregroundStyle(on ? Color.white : Color.white.opacity(0.65))
            .background(Circle().fill(Color.white.opacity(on ? 0.18 : 0)))
    }
}

struct BottomIcon: View {
    let icon: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) { BottomIconLabel(icon: icon, on: on) }.buttonStyle(PressScale())
    }
}


/// System volume slider (works with the hardware buttons), styled like Apple Music.
struct VolumeBar: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.caption).opacity(0.7)
            SystemVolume()
            Image(systemName: "speaker.wave.3.fill").font(.caption).opacity(0.7)
        }
    }
}

struct SystemVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = .white
        v.setVolumeThumbImage(UIImage(), for: .normal)
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.white.withAlphaComponent(0.75)
        v.activeTintColor = .white
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

enum Theme {
    static let accent = Color.white
    static let card = Color.white.opacity(0.08)
}

/// Live sound wave, faint, behind the time bar.
struct SoundWave: View {
    @ObservedObject private var spectrum = Spectrum.shared
    @ObservedObject private var offline = OfflineMode.shared
    var body: some View {
        if offline.enabled { Color.clear } else {
        GeometryReader { geo in
            let n = spectrum.levels.count
            let w = geo.size.width / CGFloat(n)
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(0..<n, id: \.self) { i in
                    Capsule()
                        .fill(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.08)], startPoint: .bottom, endPoint: .top))
                        .frame(width: max(w - 3, 1), height: max(2, CGFloat(spectrum.levels[i]) * geo.size.height))
                        .frame(width: w, height: geo.size.height, alignment: .bottom)
                }
            }
            .animation(.linear(duration: 0.06), value: spectrum.levels)
        }
        }
    }
}

/// Shows/hides the Arabic translation under the lyrics; translates the first time.
struct TranslateButton: View {
    let track: Track
    @Binding var showLyrics: Bool
    @ObservedObject private var tr = Translator.shared
    @AppStorage("showTranslation") private var showTranslation = true

    var body: some View {
        let arr = track.isRTL ? track.translationEN : track.translation
        let has = arr?.contains { !$0.isEmpty } == true
        let complete = has && (arr?.filter { $0.isEmpty }.count ?? 1) <= max(2, track.transcript.count / 10)
        Button {
            if !complete { if track.isRTL { tr.translateToEnglish(track.id) } else { tr.translate(track.id) }; showTranslation = true }
            else { showTranslation.toggle() }
            if !showLyrics { withAnimation(.spring()) { showLyrics = true } }
        } label: {
            ZStack {
                if tr.working.contains(track.id) { ProgressView().tint(.white) }
                else { BottomIconLabel(icon: track.isRTL ? "character.book.closed" : "character.book.closed.ar", on: has && showTranslation) }
            }.frame(width: 40, height: 40)
            .overlay(alignment: .bottom) {
                if let st = tr.status, tr.working.contains(track.id) {
                    Text(st).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .fixedSize().offset(y: 22).allowsHitTesting(false)
                }
            }
        }
        .buttonStyle(PressScale())
        .alert(tr.error ?? "", isPresented: Binding(get: { tr.error != nil }, set: { if !$0 { tr.error = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .disabled(track.transcript.isEmpty)
        .opacity(track.transcript.isEmpty ? 0.35 : 1)
    }
}

struct LyricLineView: View {
    let trackID: String
    let sync: LyricSync
    let line: TranscriptView.Line
    let idx: Int
    let active: Int?
    let now: Double
    let rtl: Bool
    let translation: String?
    var franco: String? = nil
    var columns = false
    @EnvironmentObject var player: Player
    @ScaledMetric(relativeTo: .body) private var dynRaw: CGFloat = 1
    private var dyn: CGFloat { min(dynRaw, 1.6) }

    var isActive: Bool { idx == active }
    var text: String { line.words.map(\.text).joined(separator: " ") }

    func wordOpacity(_ w: TranscriptSegment) -> Double {
        if isActive { return now >= w.start ? 1 : 0.45 }
        return idx < (active ?? -1) ? 0.55 : 0.3
    }

    var words: some View {
        FlowLayout {
            ForEach(Array(line.words.enumerated()), id: \.offset) { _, w in
                WordView(word: w, sync: sync, opacity: wordOpacity(w),
                         current: isActive && now >= w.start && now < w.start + max(w.duration, 0.25), size: columns ? 21 : 27)
            }
        }
        .environment(\.layoutDirection, rtl ? .rightToLeft : .leftToRight)
        .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
    }

    @ViewBuilder var extras: some View {
        if let translation, !translation.isEmpty {
            let arabic = Franco.containsArabic(translation)
            Text(translation)
                .font(.system(size: (columns ? 16 : 19) * dyn, weight: .semibold))
                .foregroundStyle(Color.white.opacity(isActive ? 0.85 : 0.35))
                .multilineTextAlignment(arabic ? .trailing : .leading)
                .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
                .frame(maxWidth: .infinity, alignment: arabic ? .trailing : .leading)
                .onTapGesture { player.seek(sync.toAudio(line.start)) }
        }
        if let franco, !franco.isEmpty {
            Text(franco)
                .font(.system(size: (columns ? 14 : 16) * dyn, weight: .medium).italic())
                .foregroundStyle(Color.white.opacity(isActive ? 0.7 : 0.28))
                .frame(maxWidth: .infinity, alignment: rtl && !columns ? .trailing : .leading)
                .multilineTextAlignment(rtl && !columns ? .trailing : .leading)
                .onTapGesture { player.seek(sync.toAudio(line.start)) }
        }
    }

    var body: some View {
        Group {
            if columns && (translation?.isEmpty == false || franco?.isEmpty == false) {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) { extras }.frame(maxWidth: .infinity)
                    words.frame(maxWidth: .infinity)
                }
                .environment(\.layoutDirection, .leftToRight)
            } else {
                VStack(alignment: rtl ? .trailing : .leading, spacing: 4) {
                    words
                    extras
                }
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button { LyricActions.shared.shareLine(trackID: trackID, text: text) } label: { Label("Share Line", systemImage: "square.and.arrow.up") }
            Button { SheetRouter.shared.show(.meaning(LyricActions.LineRef(trackID: trackID, index: line.id, text: text, start: line.start))) } label: {
                Label("Meaning", systemImage: "character.book.closed")
            }
            Button { player.loopCurrentLineAt(sync.toAudio(line.start), end: sync.toAudio(line.end)) } label: { Label("Repeat This Line", systemImage: "repeat.1") }
            Button { UIPasteboard.general.string = text } label: { Label("Copy Line", systemImage: "doc.on.doc") }
            Divider()
            Button { Library.shared.anchorLine(trackID, lyricsTime: line.start, audioTime: player.time) } label: {
                Label("This Line Starts Now", systemImage: "pin.fill")
            }
            Button { Library.shared.nudgeLyrics(trackID, by: -0.5) } label: { Label("Lyrics Earlier (−0.5 s)", systemImage: "backward.frame") }
            Button { Library.shared.nudgeLyrics(trackID, by: 0.5) } label: { Label("Lyrics Later (+0.5 s)", systemImage: "forward.frame") }
            Button(role: .destructive) { Library.shared.resetSync(trackID) } label: { Label("Reset Timing", systemImage: "arrow.counterclockwise") }
        }
        .blur(radius: active == nil || abs(idx - (active ?? 0)) <= 1 ? 0 : 0.6)
    }
}

struct WordView: View {
    let word: TranscriptSegment
    let sync: LyricSync
    let opacity: Double
    let current: Bool
    var size: CGFloat = 27
    @EnvironmentObject var player: Player
    @ScaledMetric(relativeTo: .title) private var dyn: CGFloat = 1
    var body: some View {
        Text(word.text)
            .font(.system(size: size * min(dyn, 1.6), weight: .bold))
            .foregroundStyle(Color.white.opacity(opacity))
            .scaleEffect(current ? 1.06 : 1, anchor: .bottom)
            .animation(.easeOut(duration: 0.15), value: current)
            .onTapGesture { player.seek(sync.toAudio(word.start)) }
    }
}

/// All lyrics as selectable text, so the iPhone's own Translate (free, on-device) can be used on them.
struct LyricsTextSheet: View {
    let track: Track
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SelectableText(text: track.transcript.map(\.text).joined(separator: "\n"), rtl: track.isRTL)
                .padding(.horizontal)
                .navigationTitle(track.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
                .safeAreaInset(edge: .top) {
                    Label("Tap and hold, choose Select All, then Translate.", systemImage: "hand.tap")
                        .font(.footnote).foregroundStyle(.secondary).padding(.vertical, 6)
                }
        }
        .preferredColorScheme(.dark)
    }
}

struct SelectableText: UIViewRepresentable {
    let text: String
    let rtl: Bool
    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.backgroundColor = .clear
        v.font = .systemFont(ofSize: 20, weight: .semibold)
        v.textColor = .white
        v.textAlignment = rtl ? .right : .natural
        v.text = text
        return v
    }
    func updateUIView(_ v: UITextView, context: Context) { v.text = text }
}

/// Drag the ruler while the song plays: lyrics slide earlier/later live. Auto-Sync listens and lines them up.
struct SyncBar: View {
    let track: Track
    let close: () -> Void
    @EnvironmentObject var player: Player
    @State private var dragStart: Double?
    @State private var autoWorking = false
    @State private var autoMessage: String?

    var offset: Double { Library.shared.track(track.id)?.lyricsOffset ?? 0 }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Label("Lyrics timing", systemImage: "timer").font(.subheadline.weight(.semibold))
                Spacer()
                Text(String(format: "%+.1f s", offset)).font(.subheadline.monospacedDigit().weight(.bold))
            }
            // the ruler: 0.1 s per 12 points
            Group {
                let px: CGFloat = 12
                Canvas { ctx, size in
                    let mid = size.width / 2
                    let first = Int(((offset * 10) - Double(mid / px)).rounded(.down)) - 1
                    let last = Int(((offset * 10) + Double(mid / px)).rounded(.up)) + 1
                    for k in first...last {
                        let x = mid + CGFloat(Double(k) - offset * 10) * px
                        let major = k % 10 == 0
                        let h: CGFloat = major ? 22 : (k % 5 == 0 ? 15 : 9)
                        ctx.fill(Path(CGRect(x: x - 0.75, y: size.height - h, width: 1.5, height: h)),
                                 with: .color(.white.opacity(major ? 0.9 : 0.4)))
                        if major {
                            ctx.draw(Text("\(k / 10)").font(.system(size: 10)).foregroundColor(.white.opacity(0.7)),
                                     at: CGPoint(x: x, y: 6))
                        }
                    }
                }
                .overlay(Capsule().fill(.white).frame(width: 3, height: 30), alignment: .bottom)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1)
                    .onChanged { g in
                        if dragStart == nil { dragStart = offset }
                        let v = (dragStart ?? 0) - Double(g.translation.width / px) / 10
                        let snapped = (min(max(v, -30), 30) * 10).rounded() / 10
                        if snapped != offset {
                            Library.shared.setLyricsOffset(track.id, snapped)
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                    .onEnded { _ in dragStart = nil; Library.shared.save() })
            }
            .frame(height: 34)
            HStack(spacing: 10) {
                Button { Library.shared.setLyricsOffset(track.id, offset - 0.1, save: true) } label: { Image(systemName: "minus") }
                    .buttonStyle(.bordered)
                Button { Library.shared.setLyricsOffset(track.id, offset + 0.1, save: true) } label: { Image(systemName: "plus") }
                    .buttonStyle(.bordered)
                Button {
                    autoWorking = true; autoMessage = nil
                    Task {
                        let r = await Transcriber.shared.autoSyncOffset(track.id, at: player.time)
                        autoWorking = false
                        if let r { Library.shared.setLyricsOffset(track.id, r, save: true); autoMessage = "Synced to the singing." }
                        else { autoMessage = "Couldn't hear enough words here. Try during a verse, or drag the ruler." }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if autoWorking { ProgressView().tint(.black) } else { Image(systemName: "waveform.badge.magnifyingglass") }
                        Text("Auto-Sync")
                    }
                }
                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                .disabled(autoWorking)
                Spacer()
                Button("Reset") { Library.shared.resetSync(track.id) }.buttonStyle(.bordered)
                Button { close() } label: { Image(systemName: "checkmark") }.buttonStyle(.bordered)
            }
            .font(.subheadline.weight(.semibold))
            if let m = autoMessage { Text(m).font(.caption).opacity(0.75) }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
        .padding(.bottom, 6)
    }
}

struct SleepMenu: View {
    @ObservedObject private var sleep = SleepTimer.shared
    var body: some View {
        Menu {
            if sleep.mode != .off {
                Section(sleep.label) {
                    Button(role: .destructive) { sleep.cancel() } label: { Label("Turn Off Sleep Mode", systemImage: "moon.zzz") }
                }
            }
            Button { sleep.set(.whenAsleep) } label: { Label("When I Fall Asleep", systemImage: "bed.double.fill") }
            Button { sleep.set(.endOfSong) } label: { Label("End of Song", systemImage: "music.note") }
            ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                Button { sleep.set(.minutes(m)) } label: { Label("\(m) Minutes", systemImage: "timer") }
            }
        } label: {
            BottomIconLabel(icon: sleep.mode == .off ? "moon" : "moon.fill", on: sleep.mode != .off)
        }
        .accessibilityLabel("Sleep timer")
        .accessibilityValue(sleep.mode == .off ? "Off" : "On")
    }
}
