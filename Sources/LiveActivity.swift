import Foundation
import ActivityKit
import Combine
import WidgetKit
import UIKit

/// Rolling lyrics on the Lock Screen and in the Dynamic Island (Live Activity), and the data for the home-screen widget.
///
/// 3.0.1: the lyric line is now driven by its own timer (common run-loop modes, keeps firing in the background while
/// audio plays) instead of a Combine pipeline on `Player.$time`. The Activity is updated whenever the synced line
/// changes (at most once a second, serialized so an older line can never overwrite a newer one), with a staleDate.
/// The widget snapshot is only rewritten when the song, play state or position really changes (seek), and
/// `reloadTimelines(ofKind:)` is throttled; the widget builds entries at each upcoming line for the next ~2 minutes.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var bag = Set<AnyCancellable>()
    private var anyActivity: Any?
    private var driver: Timer?

    // Live Activity bookkeeping
    private var lastKey = ""              // track|lineIndex|playing
    private var lastPush = Date.distantPast
    private var pendingPush = false
    private var lastPushedElapsed: (elapsed: Double, at: Date)?
    private var updateChain: Task<Void, Never>?

    // Widget bookkeeping
    private var widgetTrack = ""
    private var widgetPlaying = false
    private var widgetStartedAt = Date.distantPast
    private var widgetLinesSig = ""
    private var lastWidgetReload = Date.distantPast
    private var lastWidgetLineIndex = -1

    /// Last ActivityKit error, shown in Settings › Live Lyrics to help diagnose.
    private(set) var lastError: String?

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "liveLyrics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "liveLyrics") }
    }

    /// True when this install can actually share data with the widget (the App Group survived re-signing).
    static var appGroupAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedLyrics.group) != nil
    }

    func removeAll() {
        guard #available(iOS 16.1, *) else { return }
        for a in Activity<ScribeActivityAttributes>.activities { Task { await a.end(dismissalPolicy: .immediate) } }
        anyActivity = nil; lastKey = ""
    }

    func start() {
        bag.removeAll()
        // Re-adopt an activity that survived a relaunch instead of ending it (a new one can only be started in the foreground).
        if #available(iOS 16.1, *) {
            let existing = Activity<ScribeActivityAttributes>.activities
            if let first = existing.first {
                anyActivity = first
                for extra in existing.dropFirst() { Task { await extra.end(dismissalPolicy: .immediate) } }
            }
        }
        let p = Player.shared
        // Song changes and play/pause react immediately.
        p.$current.map { $0?.id }.removeDuplicates().combineLatest(p.$isPlaying.removeDuplicates())
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.tick(force: true) }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.tick(force: true) }
            .store(in: &bag)
        driver?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { _ in Task { @MainActor in LiveActivityManager.shared.tick(force: false) } }
        RunLoop.main.add(t, forMode: .common)
        driver = t
        tick(force: true)
    }

    func settingChanged() {
        if Self.enabled { tick(force: true) } else { removeAll() }
    }

    // MARK: - Line tracking

    /// Index of the synced line playing at `time`, using the same rules as Now Playing.
    private func lineIndex(_ t: Track, time: Double) -> Int? {
        let lt = t.sync.toLyrics(time)
        guard let i = t.transcript.lastIndex(where: { $0.start <= lt + 0.2 }) else { return nil }
        let l = t.transcript[i]
        return lt < l.start + l.duration + 3 ? i : nil
    }

    private func tick(force: Bool) {
        let p = Player.shared
        guard let cur = p.current, let found = Library.shared.track(cur.id) ?? (cur.rootKey?.hasPrefix("stream") == true ? cur : nil) else {
            endSoon(); return
        }
        let track = EpisodeLyrics.shared.display(found)   // streamed episodes: their transcript as the lyric line
        let idx = lineIndex(track, time: p.time)
        updateWidget(track, p, lineIndex: idx ?? -1, force: force)
        guard #available(iOS 16.1, *), Self.enabled else { return }

        let key = "\(track.id)|\(idx ?? -1)|\(p.isPlaying)"
        // a seek moves the progress bar: detect a jump against where the last pushed state predicts
        var jumped = false
        if let lp = lastPushedElapsed, p.isPlaying {
            let expected = lp.elapsed + Date().timeIntervalSince(lp.at) * Double(p.rate)
            jumped = abs(expected - p.time) > 2.5
        }
        if key == lastKey && !jumped && !force && !pendingPush { return }
        // at most one Activity update per second; a skipped change is pushed as soon as the second is up
        if Date().timeIntervalSince(lastPush) < 1.0 && !force { pendingPush = true; return }
        pendingPush = false
        lastKey = key
        push(track, p, index: idx)
    }

    @available(iOS 16.1, *)
    private func push(_ track: Track, _ p: Player, index: Int?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { lastError = "Live Activities are turned off for Melodia in Settings."; return }
        if !p.isPlaying && anyActivity == nil { return }
        let lines = track.transcript
        let line = index.map { lines[$0].text } ?? ""
        let nextI = index.map { $0 + 1 } ?? lines.firstIndex(where: { $0.start > track.sync.toLyrics(p.time) + 0.2 })
        let next = nextI.flatMap { lines.indices.contains($0) ? lines[$0].text : nil } ?? ""
        let state = ScribeActivityAttributes.ContentState(
            title: track.title, artist: track.displayArtist, line: line, next: next,
            isPlaying: p.isPlaying, elapsed: p.time, duration: max(p.duration, track.duration), updatedAt: Date())
        lastPush = Date()
        lastPushedElapsed = (p.time, Date())
        // stale once the next line should have appeared (plus margin) without an update from us
        var stale: Date? = nil
        if p.isPlaying {
            let gap = nextI.flatMap { lines.indices.contains($0) ? track.sync.toAudio(lines[$0].start) - p.time : nil } ?? 30
            stale = Date().addingTimeInterval(max(gap, 1) / Double(max(p.rate, 0.5)) + 20)
        }
        if let a = anyActivity as? Activity<ScribeActivityAttributes>, a.activityState == .active {
            let prev = updateChain
            updateChain = Task {
                await prev?.value            // serialize: updates land in order
                if #available(iOS 16.2, *) {
                    await a.update(ActivityContent(state: state, staleDate: stale))
                } else {
                    await a.update(using: state)
                }
            }
        } else {
            do {
                if #available(iOS 16.2, *) {
                    anyActivity = try Activity.request(attributes: ScribeActivityAttributes(appName: "Melodia"),
                                                       content: ActivityContent(state: state, staleDate: stale), pushType: nil)
                } else {
                    anyActivity = try Activity.request(attributes: ScribeActivityAttributes(appName: "Melodia"),
                                                       contentState: state, pushType: nil)
                }
                lastError = nil
            } catch {
                // starting needs the app in the foreground; we retry on the next foreground/tick
                lastError = error.localizedDescription
                anyActivity = nil
            }
        }
    }

    private func endSoon() {
        guard #available(iOS 16.1, *) else { return }
        if let a = anyActivity as? Activity<ScribeActivityAttributes> {
            Task { await a.end(dismissalPolicy: .after(Date().addingTimeInterval(3))) }
        }
        anyActivity = nil; lastKey = ""; lastPushedElapsed = nil
    }

    // MARK: - Home-screen widget

    /// Hands the widget the whole song's lines with their times (App Group), so its timeline can roll them.
    /// Rewrites/reloads only on real changes; WidgetKit doesn't charge reloads to the budget while the app plays audio,
    /// but iOS can still delay them, so the widget also schedules entries at each upcoming line by itself.
    private func updateWidget(_ t: Track, _ p: Player, lineIndex: Int, force: Bool) {
        let startedAt = Date().addingTimeInterval(-p.time / Double(max(p.rate, 0.1)))
        let sig = "\(t.transcript.count)|\(t.lyricsOffset ?? 0)|\(t.syncAnchors?.count ?? 0)|\(p.rate)"
        let changed = t.id != widgetTrack || p.isPlaying != widgetPlaying || sig != widgetLinesSig ||
            (p.isPlaying && abs(startedAt.timeIntervalSince(widgetStartedAt)) > 1.5)
        if changed {
            widgetTrack = t.id; widgetPlaying = p.isPlaying; widgetStartedAt = startedAt; widgetLinesSig = sig
            let sync = t.sync
            let rate = Double(max(p.rate, 0.1))
            // line times are scaled by the playback speed so the widget's wall-clock entries match
            let snap = SharedLyrics.Snapshot(title: t.title, artist: t.displayArtist, isPlaying: p.isPlaying,
                                             songStartedAt: startedAt, pausedAt: p.time / rate,
                                             lines: t.transcript.map { .init(time: sync.toAudio($0.start) / rate, text: $0.text) })
            SharedLyrics.write(snap)
            if Date().timeIntervalSince(lastWidgetReload) > 1 { reloadWidget() }
            return
        }
        // on a line change, nudge the widget (throttled) in case iOS dropped or delayed its timeline entries
        if lineIndex != lastWidgetLineIndex {
            lastWidgetLineIndex = lineIndex
            if p.isPlaying && Date().timeIntervalSince(lastWidgetReload) > 10 { reloadWidget() }
        }
        if force && Date().timeIntervalSince(lastWidgetReload) > 2 { reloadWidget() }
    }

    private func reloadWidget() {
        lastWidgetReload = Date()
        WidgetCenter.shared.reloadTimelines(ofKind: SharedLyrics.widgetKind)
    }
}
