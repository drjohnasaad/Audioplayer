import Foundation
import ActivityKit
import Combine
import WidgetKit

/// Rolling lyrics on the Lock Screen and in the Dynamic Island (Live Activity), and the data for the home-screen widget.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var bag = Set<AnyCancellable>()
    private var lastState: AnyHashable?
    private var anyActivity: Any?
    private var lastWidgetKey = ""

    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "liveLyrics") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "liveLyrics") }
    }

    func removeAll() {
        guard #available(iOS 16.1, *) else { return }
        for a in Activity<ScribeActivityAttributes>.activities { Task { await a.end(dismissalPolicy: .immediate) } }
        anyActivity = nil; lastState = nil
    }

    func start() {
        removeAll()
        bag.removeAll()
        let p = Player.shared
        p.$current.map { $0?.id }.removeDuplicates()
            .combineLatest(p.$isPlaying.removeDuplicates(), p.$time.map { Int($0 * 4) }.removeDuplicates())
            .throttle(for: .milliseconds(500), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &bag)
    }

    func settingChanged() {
        if Self.enabled { refresh() } else { removeAll() }
    }

    private func refresh() {
        let p = Player.shared
        guard let cur = p.current, let track = Library.shared.track(cur.id) else { endSoon(); return }
        updateWidget(track, p)
        guard #available(iOS 16.1, *), Self.enabled, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        if !p.isPlaying && anyActivity == nil { return }
        let state = ScribeActivityAttributes.ContentState(
            title: track.title, artist: track.displayArtist,
            line: currentLine(track, time: p.time) ?? "", next: nextLine(track, time: p.time) ?? "",
            isPlaying: p.isPlaying, elapsed: p.time, duration: max(p.duration, track.duration), updatedAt: Date())
        // only push when the words change, play/pause flips, or every ~10 s for the progress bar
        let key = AnyHashable([state.title, state.line, state.next, "\(state.isPlaying)", "\(Int(state.elapsed / 10))"])
        if key == lastState { return }
        lastState = key
        if let a = anyActivity as? Activity<ScribeActivityAttributes> {
            Task { await a.update(using: state) }
        } else {
            anyActivity = try? Activity.request(attributes: ScribeActivityAttributes(appName: "AudioScribe"),
                                                contentState: state, pushType: nil)
        }
    }

    private func endSoon() {
        guard #available(iOS 16.1, *) else { return }
        if let a = anyActivity as? Activity<ScribeActivityAttributes> {
            Task { await a.end(dismissalPolicy: .after(Date().addingTimeInterval(3))) }
        }
        anyActivity = nil; lastState = nil
    }

    /// Hands the widget the whole song's lines with their times, so it can roll them by itself.
    private func updateWidget(_ t: Track, _ p: Player) {
        let startedAt = Date().addingTimeInterval(-p.time)
        let key = "\(t.id)|\(p.isPlaying)|\(Int(startedAt.timeIntervalSince1970 / 2))|\(t.transcript.count)|\(t.lyricsOffset ?? 0)"
        if key == lastWidgetKey { return }
        lastWidgetKey = key
        let sync = t.sync
        let snap = SharedLyrics.Snapshot(title: t.title, artist: t.displayArtist, isPlaying: p.isPlaying,
                                         songStartedAt: startedAt, pausedAt: p.time,
                                         lines: t.transcript.map { .init(time: sync.toAudio($0.start), text: $0.text) })
        SharedLyrics.write(snap)
        WidgetCenter.shared.reloadAllTimelines()
    }
}
