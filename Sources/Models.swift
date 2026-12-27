import Foundation

enum TrackSource: String, Codable {
    case musicLibrary   // from the iPhone's Music library (MPMediaItem)
    case files          // from AudioScribe's Documents folder or a folder the user picked
}

struct TranscriptSegment: Codable, Hashable, Identifiable {
    var id: Double { start }
    let start: Double
    let duration: Double
    let text: String
}

enum TranscriptionState: String, Codable {
    case none, queued, running, done, failed
}

struct Track: Codable, Identifiable, Hashable {
    /// Stable id: persistent id for Music library items, relative path / bookmark key for files.
    let id: String
    var source: TrackSource
    var title: String
    var artist: String
    var album: String
    var genre: String
    var duration: Double
    /// For files: path relative to its root. For Music items: the ipod-library asset URL string.
    var location: String
    /// For files inside a user-picked folder: key of that folder's bookmark.
    var rootKey: String?
    var persistentID: UInt64?
    var addedAt: Date

    var transcriptState: TranscriptionState = .none
    var transcript: [TranscriptSegment] = []
    var transcriptLanguage: String?
    var keywords: [String] = []
    var theme: String = "Unsorted"
    var artworkFile: String?        // file name inside the artwork cache
    var artworkLookupDone: Bool = false
    /// Where the cover came from: embedded, itunes, deezer, generated. nil = made by v1, look again.
    var artworkSource: String?
    var artworkTries: Int?
    /// Word-by-word timing for live captions (v2). Lines in `transcript` are built from these.
    var words: [TranscriptSegment]?
    /// Seconds of audio already transcribed, as chunk start offsets.
    var doneChunks: [Double]?
    /// Transcription engine version that produced the transcript (3 = overlapping pieces + retries).
    var transcriptVersion: Int?
    /// "lyrics" when captions came from a synced-lyrics database, "speech" when transcribed.
    var captionSource: String?
    /// Set when the user asked for speech transcription instead of database lyrics.
    var noLyrics: Bool?
    var favorite: Bool?
    var lastPlayedAt: Date?
    /// Manual lyric timing fixes: [lyrics time, audio time] pairs, plus an overall shift in seconds.
    var syncAnchors: [[Double]]?
    var lyricsOffset: Double?
    var sync: LyricSync { LyricSync(anchors: (syncAnchors ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }, offset: lyricsOffset ?? 0) }
    /// Where playback stopped, to continue from there next time.
    var resumeAt: Double?
    /// Arabic translation, one entry per line of `transcript`.
    var translation: [String]?
    var isSongLike: Bool { duration > 45 && duration < 900 && theme != "Talks & Podcasts" && theme != "Voice Notes" }

    var fullTranscript: String { transcript.map(\.text).joined(separator: " ") }
    var displayArtist: String { artist.isEmpty ? "Unknown Artist" : artist }
    var isRTL: Bool { (transcriptLanguage ?? "").hasPrefix("ar") }
}

struct LibrarySnapshot: Codable {
    var tracks: [Track]
    var folderBookmarks: [String: Data]
}


/// Maps lyric timestamps to the song's real time using the user's anchors (piecewise linear) and shift.
struct LyricSync {
    let anchors: [(Double, Double)]
    let offset: Double

    private static func map(_ t: Double, _ pairs: [(Double, Double)]) -> Double {
        let a = pairs.sorted { $0.0 < $1.0 }
        guard let first = a.first, let last = a.last else { return t }
        if a.count == 1 || t <= first.0 { return t + (first.1 - first.0) }
        if t >= last.0 { return t + (last.1 - last.0) }
        for i in 0..<(a.count - 1) where t >= a[i].0 && t <= a[i + 1].0 {
            let span = a[i + 1].0 - a[i].0
            let f = span > 0 ? (t - a[i].0) / span : 0
            return a[i].1 + f * (a[i + 1].1 - a[i].1)
        }
        return t
    }
    /// lyrics time -> audio time
    func toAudio(_ t: Double) -> Double { Self.map(t, anchors) + offset }
    /// audio time -> lyrics time
    func toLyrics(_ x: Double) -> Double { Self.map(x - offset, anchors.map { ($0.1, $0.0) }) }
}
