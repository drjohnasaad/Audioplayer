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
    // v3.0 additions (all optional so older library.json files still load)
    /// Credits and file details for the Song Info sheet (embedded tags + iTunes Search + MusicBrainz).
    var info: SongInfo?
    var bookmarks: [Bookmark]?
    var playCount: Int?
    /// Parent allowed this item in Kids Mode.
    var kidsOK: Bool?
    /// Calm / Upbeat / Energetic / Worship, from on-device audio analysis.
    var mood: String?
    /// [RMS dBFS, tempo BPM, spectral centroid Hz] behind `mood`.
    var moodStats: [Double]?
    /// Remembered playback speed (long audio / podcasts).
    var speed: Double?
    /// English translation, one entry per line of `transcript` (used for Arabic lyrics and voice notes).
    var translationEN: [String]?
    /// On-device extractive summary of long speech audio.
    var summary: TalkSummary?
    /// Best Sing Along score (0-100).
    var karaokeBest: Int?
    /// Imported video file (has a picture track); read from the file on every scan.
    var hasVideo: Bool?

    /// Copies everything computed for a track (not read from the file) from an older copy of it.
    mutating func carryExtras(from o: Track) {
        info = o.info; bookmarks = o.bookmarks; playCount = o.playCount; kidsOK = o.kidsOK
        mood = o.mood; moodStats = o.moodStats; speed = o.speed; translationEN = o.translationEN
        summary = o.summary; karaokeBest = o.karaokeBest
    }

    var isSongLike: Bool { duration > 45 && duration < 900 && theme != "Talks & Podcasts" && theme != "Voice Notes" }

    var fullTranscript: String { transcript.map(\.text).joined(separator: " ") }
    var displayArtist: String { artist.isEmpty ? "Unknown Artist" : artist }
    var isRTL: Bool { (transcriptLanguage ?? "").hasPrefix("ar") }
}

struct SongInfo: Codable, Hashable {
    var albumArtist: String?
    var composer: String?
    var lyricist: String?
    var year: String?
    var genre: String?
    var trackNumber: String?
    var format: String?
    var bitrate: Int?          // bits per second
    var sampleRate: Double?
    var channels: Int?
    var fileSize: Int64?
    /// Where the details came from: "file tags", "Music library", "iTunes", "MusicBrainz".
    var sources: [String]?
    var onlineChecked: Bool?
    var iTunesAlbum: String?
    var iTunesArtist: String?
    // Free Music (V): licence and attribution of streamed / saved items
    var license: String?
    var licenseURL: String?
    var attribution: String?
    var sourceName: String?     // Internet Archive, ccMixter, Radio Browser, LibriVox
    var sourcePage: String?
    var artworkURL: String?
}

struct Bookmark: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var time: Double
    var note: String
    var createdAt: Date = Date()
}

struct TimedText: Codable, Hashable, Identifiable {
    var id: Double { start }
    var start: Double
    var text: String
}

struct TalkSummary: Codable, Hashable {
    var points: [TimedText]
    var chapters: [TimedText]
    var transcriptLines: Int
    var createdAt: Date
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
