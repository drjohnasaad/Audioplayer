import Foundation
import ActivityKit

/// Shared by the app and the widget extension: what the Dynamic Island / Lock Screen shows.
@available(iOS 16.1, *)
struct ScribeActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var line: String          // the lyric line being sung now
        var next: String          // the line after it
        var isPlaying: Bool
        var elapsed: Double       // seconds into the song
        var duration: Double
        var updatedAt: Date       // when `elapsed` was true, so the bar keeps moving between updates
    }
    var appName: String
}

/// Shared with the home-screen widget through the App Group.
enum SharedLyrics {
    static let group = "group.com.johnsaad.audioscribe"
    static let widgetKind = "LyricsWidget"
    struct Snapshot: Codable {
        var title: String
        var artist: String
        var isPlaying: Bool
        var songStartedAt: Date          // wall-clock time of 0:00 while playing
        var pausedAt: Double             // position when paused (wall-clock seconds, i.e. divided by playback speed)
        var lines: [Line]
        struct Line: Codable { var time: Double; var text: String }
    }
    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }
    static func write(_ s: Snapshot) {
        if let d = try? JSONEncoder().encode(s) { defaults?.set(d, forKey: "nowPlaying") }
    }
    static func read() -> Snapshot? {
        guard let d = defaults?.data(forKey: "nowPlaying") else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: d)
    }
}
