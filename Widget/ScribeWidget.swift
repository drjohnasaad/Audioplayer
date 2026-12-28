import WidgetKit
import SwiftUI
import ActivityKit

@main
struct ScribeWidgets: WidgetBundle {
    var body: some Widget {
        LyricsHomeWidget()
        ScribeLiveActivity()
    }
}

// MARK: - Lock Screen + Dynamic Island: rolling lyrics

struct ScribeLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScribeActivityAttributes.self) { ctx in
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: ctx.state.isPlaying ? "waveform" : "pause.fill").font(.caption)
                    Text(ctx.state.title).font(.caption.weight(.semibold)).lineLimit(1)
                    Text("· " + ctx.state.artist).font(.caption).opacity(0.6).lineLimit(1)
                    Spacer(minLength: 0)
                }
                Text(ctx.state.line.isEmpty ? "♪" : ctx.state.line)
                    .font(.system(size: 20, weight: .bold)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !ctx.state.next.isEmpty {
                    Text(ctx.state.next).font(.system(size: 15, weight: .semibold)).opacity(0.45).lineLimit(1)
                }
                ProgressBar(state: ctx.state).frame(height: 3)
            }
            .foregroundColor(.white)
            .padding(14)
            .activityBackgroundTint(Color.black.opacity(0.85))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Text(ctx.state.title).font(.caption.weight(.semibold)).lineLimit(1).opacity(0.7)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ctx.state.line.isEmpty ? "♪" : ctx.state.line)
                            .font(.system(size: 18, weight: .bold)).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !ctx.state.next.isEmpty {
                            Text(ctx.state.next).font(.subheadline.weight(.semibold)).opacity(0.45).lineLimit(1)
                        }
                    }
                    .foregroundColor(.white)
                }
            } compactLeading: {
                Image(systemName: ctx.state.isPlaying ? "waveform" : "pause.fill").foregroundColor(.white)
            } compactTrailing: {
                Text(ctx.state.line.isEmpty ? "♪" : ctx.state.line)
                    .font(.caption2.weight(.semibold)).lineLimit(1).frame(maxWidth: 70).foregroundColor(.white)
            } minimal: {
                Image(systemName: "waveform").foregroundColor(.white)
            }
            .keylineTint(.white)
        }
    }
}

struct ProgressBar: View {
    let state: ScribeActivityAttributes.ContentState
    var body: some View {
        if state.isPlaying, state.duration > 0 {
            // keeps moving on its own between updates
            let start = state.updatedAt.addingTimeInterval(-state.elapsed)
            ProgressView(timerInterval: start...start.addingTimeInterval(state.duration), countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .tint(.white)
        } else {
            ProgressView(value: state.duration > 0 ? min(state.elapsed / state.duration, 1) : 0).tint(.white)
        }
    }
}

// MARK: - Home-screen widget: rolls the lyrics line by line on its own timeline

struct LyricsEntry: TimelineEntry {
    let date: Date
    let title: String
    let artist: String
    let line: String
    let next: String
    let playing: Bool
}

struct LyricsProvider: TimelineProvider {
    /// How far ahead one timeline reaches; after that WidgetKit asks again and we re-read the App Group.
    static let window: TimeInterval = 120

    func placeholder(in context: Context) -> LyricsEntry {
        LyricsEntry(date: Date(), title: "Melodia", artist: "", line: "Lyrics roll here while you listen", next: "", playing: false)
    }
    func getSnapshot(in context: Context, completion: @escaping (LyricsEntry) -> Void) {
        completion(entries(now: Date()).0.first ?? fallback())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LyricsEntry>) -> Void) {
        let now = Date()
        let (e, playing) = entries(now: now)
        // while playing: one entry per upcoming line for the next ~2 minutes, then ask again (the app also reloads
        // this widget on song/seek/play-pause and, throttled, on line changes). Paused or nothing playing: wait for the app.
        let policy: TimelineReloadPolicy = playing ? .after(now.addingTimeInterval(Self.window)) : .never
        completion(Timeline(entries: e.isEmpty ? [fallback()] : e, policy: policy))
    }

    /// Shown when there is no shared data: either nothing has played yet, or this install's signing removed the
    /// App Group so the widget can't see Melodia's data at all.
    func fallback() -> LyricsEntry {
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedLyrics.group) != nil
        return LyricsEntry(date: Date(), title: "Melodia", artist: "",
                           line: shared ? "Play a song with lyrics in Melodia" : "Widget can't reach Melodia's data (App Group missing in this install's signing)",
                           next: "", playing: false)
    }

    func entries(now: Date) -> ([LyricsEntry], Bool) {
        guard let s = SharedLyrics.read() else { return ([], false) }
        let lines = s.lines
        func at(_ pos: Double) -> (String, String) {
            guard let i = lines.lastIndex(where: { $0.time <= pos + 0.2 }) else { return ("\u{266A}", lines.first?.text ?? "") }
            return (lines[i].text, i + 1 < lines.count ? lines[i + 1].text : "")
        }
        if !s.isPlaying || lines.isEmpty {
            let (l, n) = lines.isEmpty ? ("\u{266A}", "") : at(s.pausedAt)
            return ([LyricsEntry(date: now, title: s.title, artist: s.artist, line: l, next: n, playing: s.isPlaying)], false)
        }
        let pos = now.timeIntervalSince(s.songStartedAt)
        let end = pos + Self.window
        var out: [LyricsEntry] = []
        let (l0, n0) = at(pos)
        out.append(LyricsEntry(date: now, title: s.title, artist: s.artist, line: l0, next: n0, playing: true))
        for (i, ln) in lines.enumerated() where ln.time > pos && ln.time <= end {
            let d = s.songStartedAt.addingTimeInterval(ln.time)
            // lines closer than a second apart would be coalesced by iOS anyway; keep the later one
            if let last = out.last, d.timeIntervalSince(last.date) < 1, out.count > 1 { out.removeLast() }
            out.append(LyricsEntry(date: d, title: s.title, artist: s.artist, line: ln.text,
                                   next: i + 1 < lines.count ? lines[i + 1].text : "", playing: true))
        }
        return (out, true)
    }
}

struct LyricsWidgetView: View {
    let entry: LyricsEntry
    @Environment(\.widgetFamily) var family
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: entry.playing ? "waveform" : "pause.fill").font(.caption2)
                Text(entry.title).font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .opacity(0.7)
            Spacer(minLength: 0)
            Text(entry.line).font(.system(size: family == .systemSmall ? 16 : 20, weight: .bold))
                .lineLimit(family == .systemSmall ? 4 : 3).minimumScaleFactor(0.7)
            if family != .systemSmall, !entry.next.isEmpty {
                Text(entry.next).font(.system(size: 14, weight: .semibold)).opacity(0.4).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundColor(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.black)
        .widgetURL(URL(string: "melodia://nowplaying"))
    }
}

struct LyricsHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedLyrics.widgetKind, provider: LyricsProvider()) { e in LyricsWidgetView(entry: e) }
            .configurationDisplayName("Melodia Live Lyrics")
            .description("The lyrics of what's playing, line by line.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
