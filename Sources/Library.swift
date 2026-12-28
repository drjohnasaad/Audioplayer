import Foundation
import MediaPlayer
import AVFoundation
import SwiftUI

@MainActor
final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var tracks: [Track] = []
    @Published var isScanning = false
    @Published var statusText = ""
    @Published var musicAccess: MPMediaLibraryAuthorizationStatus = MPMediaLibrary.authorizationStatus()

    private(set) var folderBookmarks: [String: Data] = [:]
    nonisolated static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac", "m4b", "mp4", "alac", "opus", "ogg"]
    /// Video containers the user can import (their sound plays like any song; Video mode shows the picture).
    nonisolated static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    private var storeURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("library.json")
    }
    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    init() { load() }

    // MARK: Persistence
    func load() {
        try? FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: storeURL),
              let snap = try? JSONDecoder().decode(LibrarySnapshot.self, from: data) else { return }
        tracks = snap.tracks
        folderBookmarks = snap.folderBookmarks
    }

    func save() {
        let snap = LibrarySnapshot(tracks: tracks, folderBookmarks: folderBookmarks)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }

    private var saveTask: Task<Void, Never>?
    func update(_ id: String, _ change: (inout Track) -> Void) {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        change(&tracks[i])
        scheduleSave()
    }
    /// Saves at most every 2 seconds so live transcription updates don't stall the UI.
    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            self?.save()
        }
    }

    func track(_ id: String) -> Track? { tracks.first { $0.id == id } }

    /// Adds (or replaces) a track made by the app itself, e.g. a PDF audiobook, without waiting for a scan.
    func adopt(_ t: Track) {
        if let i = tracks.firstIndex(where: { $0.id == t.id }) { tracks[i] = t } else { tracks.append(t) }
        save()
    }

    /// The id a scan of the app's own folder gives this file (same rule as scanFolder).
    nonisolated static func docsTrackID(for file: URL) -> String? {
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        while let url = e.nextObject() as? URL {
            if url.lastPathComponent == file.lastPathComponent && url.deletingLastPathComponent().lastPathComponent == file.deletingLastPathComponent().lastPathComponent {
                return "file-docs-" + url.path.replacingOccurrences(of: root.path, with: "")
            }
        }
        return nil
    }

    /// "This line starts now": pins a lyric line to the current playback time.
    func anchorLine(_ id: String, lyricsTime: Double, audioTime: Double) {
        update(id) { t in
            var a = (t.syncAnchors ?? []).filter { abs($0[0] - lyricsTime) > 0.5 }
            a.append([lyricsTime, audioTime - (t.lyricsOffset ?? 0)])
            t.syncAnchors = a
        }
        save()
    }
    func nudgeLyrics(_ id: String, by s: Double) { update(id) { $0.lyricsOffset = ($0.lyricsOffset ?? 0) + s }; save() }
    func setLyricsOffset(_ id: String, _ v: Double, save doSave: Bool = false) {
        update(id) { $0.lyricsOffset = (v * 10).rounded() / 10 }
        if doSave { save() }
    }
    func resetSync(_ id: String) { update(id) { $0.syncAnchors = nil; $0.lyricsOffset = nil }; save() }

    var recentlyPlayed: [Track] {
        tracks.filter { $0.lastPlayedAt != nil }.sorted { $0.lastPlayedAt! > $1.lastPlayedAt! }
    }
    var favorites: [Track] { tracks.filter { $0.favorite == true }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
    func toggleFavorite(_ id: String) {
        update(id) { $0.favorite = !($0.favorite ?? false) }
        save()
    }

    // MARK: Grouping
    var themes: [String] {
        let order = ThemeClassifier.themeOrder
        let present = Set(tracks.map(\.theme))
        return order.filter { present.contains($0) } + present.subtracting(order).sorted()
    }
    func tracks(inTheme theme: String) -> [Track] {
        tracks.filter { $0.theme == theme }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }
    struct Album: Identifiable { let name: String; let artist: String; let tracks: [Track]; var id: String { name } }
    var albums: [Album] {
        let groups = Dictionary(grouping: tracks) { $0.album.isEmpty ? "Unknown Album" : $0.album }
        return groups.map { Album(name: $0.key, artist: $0.value.first?.displayArtist ?? "", tracks: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Scanning
    func requestMusicAccess() async {
        let status = await withCheckedContinuation { cont in
            MPMediaLibrary.requestAuthorization { cont.resume(returning: $0) }
        }
        musicAccess = status
    }

    func addFolder(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        if let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            folderBookmarks[url.lastPathComponent + "-" + UUID().uuidString.prefix(6)] = data
            save()
        }
        Task { await scan() }
    }

    func importFiles(_ urls: [URL]) {
        for url in urls {
            let ok = url.startAccessingSecurityScopedResource()
            let dest = Self.documentsURL.appendingPathComponent(url.lastPathComponent)
            if !FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.copyItem(at: url, to: dest)
            }
            if ok { url.stopAccessingSecurityScopedResource() }
        }
        Task { await scan() }
    }

    func scan() async {
        guard !isScanning else { return }
        isScanning = true
        statusText = "Scanning…"
        var found: [Track] = []

        // 1. Music library (local, non-DRM files only; cloud/Apple Music items have no assetURL)
        if musicAccess == .notDetermined { await requestMusicAccess() }
        if musicAccess == .authorized {
            let items = MPMediaQuery.songs().items ?? []
            for item in items {
                guard let url = item.assetURL, !item.hasProtectedAsset, !item.isCloudItem else { continue }
                let id = "music-\(item.persistentID)"
                found.append(Track(id: id, source: .musicLibrary,
                                   title: item.title ?? "Untitled",
                                   artist: item.artist ?? "",
                                   album: item.albumTitle ?? "",
                                   genre: item.genre ?? "",
                                   duration: item.playbackDuration,
                                   location: url.absoluteString,
                                   rootKey: nil,
                                   persistentID: item.persistentID,
                                   addedAt: item.dateAdded))
            }
        }

        // 2. Melodia's own folder (visible in Files › On My iPhone › Melodia)
        found += await scanFolder(Self.documentsURL, rootKey: nil)

        // 3. Folders the user picked in Files
        for (key, data) in folderBookmarks {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                let ok = url.startAccessingSecurityScopedResource()
                found += await scanFolder(url, rootKey: key)
                if ok { url.stopAccessingSecurityScopedResource() }
            }
        }

        // Merge, keeping transcripts and artwork already computed
        let existing = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var merged: [Track] = []
        for var t in found {
            if let old = existing[t.id] {
                t.transcriptState = old.transcriptState == .running ? .queued : old.transcriptState
                t.transcript = old.transcript
                t.transcriptLanguage = old.transcriptLanguage
                t.keywords = old.keywords
                t.theme = old.theme
                t.artworkFile = old.artworkFile
                t.artworkLookupDone = old.artworkLookupDone
                t.artworkSource = old.artworkSource
                t.artworkTries = old.artworkTries
                t.words = old.words
                t.doneChunks = old.doneChunks
                t.transcriptVersion = old.transcriptVersion
                t.captionSource = old.captionSource
                t.noLyrics = old.noLyrics
                t.favorite = old.favorite
                t.lastPlayedAt = old.lastPlayedAt
                t.syncAnchors = old.syncAnchors
                t.lyricsOffset = old.lyricsOffset
                t.resumeAt = old.resumeAt
                t.translation = old.translation
                t.addedAt = old.addedAt
                t.carryExtras(from: old)
            } else {
                t.theme = ThemeClassifier.classify(track: t)
            }
            merged.append(t)
        }
        tracks = merged
        save()
        isScanning = false
        statusText = "\(tracks.count) audio files"

        Artwork.shared.fillMissing()
        Transcriber.shared.enqueueAll()
    }

    private nonisolated func scanFolder(_ root: URL, rootKey: String?) async -> [Track] {
        var result: [Track] = []
        let fm = FileManager.default
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey],
                                    options: [.skipsHiddenFiles]) else { return [] }
        var urls: [URL] = []
        while let url = e.nextObject() as? URL {
            let ext = url.pathExtension.lowercased()
            if Library.audioExtensions.contains(ext) || Library.videoExtensions.contains(ext) { urls.append(url) }
        }
        for url in urls {
            let rel = url.path.replacingOccurrences(of: root.path, with: "")
            let id = "file-\(rootKey ?? "docs")-\(rel)"
            let meta = await Self.readMetadata(url)
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let fallbackTitle = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
            var title = Library.tidyTitle(meta.title ?? fallbackTitle)
            var artist = meta.artist ?? ""
            // "Artist - Title" file names: split them so the artist isn't Unknown
            if artist.isEmpty || artist.lowercased() == "unknown artist" {
                let parts = title.components(separatedBy: " - ")
                if parts.count >= 2, parts[0].count <= 40 {
                    artist = parts[0].trimmingCharacters(in: .whitespaces)
                    title = parts.dropFirst().joined(separator: " - ").trimmingCharacters(in: .whitespaces)
                }
            }
            var tr = Track(id: id, source: .files,
                                title: title,
                                artist: artist,
                                album: meta.album ?? url.deletingLastPathComponent().lastPathComponent,
                                genre: meta.genre ?? "",
                                duration: meta.duration,
                                location: rel, rootKey: rootKey, persistentID: nil, addedAt: created)
            if meta.video { tr.hasVideo = true }
            result.append(tr)
        }
        return result
    }

    /// Removes download leftovers like "[c2JdlaioaMU]" (video ids) and "(8D AUDIO)" from titles.
    nonisolated static func tidyTitle(_ t: String) -> String {
        var x = t.replacingOccurrences(of: #"\s*[\[\(][A-Za-z0-9_-]{11}[\]\)]"#, with: "", options: .regularExpression)
        x = x.replacingOccurrences(of: #"(?i)\s*[\[\(](official\s*)?(music\s*)?(video|audio|lyrics?|lyric video|visualizer|hd|hq|4k)[\]\)]"#, with: "", options: .regularExpression)
        x = x.replacingOccurrences(of: #"(?i)\s*[|\-–]?\s*(official\s+)?(music\s+|lyric\s+)?(video|audio|visualizer)\s*$"#, with: "", options: .regularExpression)
        x = x.replacingOccurrences(of: #"(?i)\s*official\s+(lyric\s+|music\s+)?(video|audio)\b.*$"#, with: "", options: .regularExpression)
        x = x.replacingOccurrences(of: "“", with: "").replacingOccurrences(of: "”", with: "")
        x = x.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " |-–"))
        return x.isEmpty ? t : x
    }

    struct Meta { var title, artist, album, genre: String?; var duration: Double; var video = false }

    nonisolated static func readMetadata(_ url: URL) async -> Meta {
        let asset = AVURLAsset(url: url)
        var m = Meta(duration: 0)
        if let d = try? await asset.load(.duration) { m.duration = d.seconds.isFinite ? d.seconds : 0 }
        if Library.videoExtensions.contains(url.pathExtension.lowercased()),
           let v = try? await asset.loadTracks(withMediaType: .video), !v.isEmpty { m.video = true }
        let items = (try? await asset.load(.commonMetadata)) ?? []
        for item in items {
            guard let key = item.commonKey else { continue }
            let value = try? await item.load(.stringValue)
            switch key {
            case .commonKeyTitle: m.title = value
            case .commonKeyArtist: m.artist = value
            case .commonKeyAlbumName: m.album = value
            case .commonKeyType: m.genre = value
            default: break
            }
        }
        return m
    }

    /// Resolves a playable/readable URL for a track. Caller must stop security scope via the returned closure.
    func resolveURL(for track: Track) -> (URL, () -> Void)? {
        switch track.source {
        case .musicLibrary:
            guard let url = URL(string: track.location) else { return nil }
            return (url, {})
        case .files:
            if let key = track.rootKey, let data = folderBookmarks[key] {
                var stale = false
                guard let root = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
                let ok = root.startAccessingSecurityScopedResource()
                return (URL(fileURLWithPath: root.path + track.location), { if ok { root.stopAccessingSecurityScopedResource() } })
            }
            return (URL(fileURLWithPath: Self.documentsURL.path + track.location), {})
        }
    }
}
