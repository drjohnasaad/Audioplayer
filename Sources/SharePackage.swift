import Foundation
import UIKit

/// U. "Share with Lyrics": a .melodia file (.audioscribe before 3.0.1) is a zip holding the audio, lyrics.json (synced words, lines,
/// translations, timing fixes) and cover.jpg. Opening one in Melodia adds the song with its synced lyrics.
enum SharePackage {
    static let ext = "melodia"
    /// Opened/imported: new .melodia files and .audioscribe files made by older versions.
    static let importExtensions: Set<String> = ["melodia", "audioscribe"]

    struct Payload: Codable {
        var format = 1
        var title: String
        var artist: String
        var album: String
        var genre: String
        var duration: Double
        var audioFile: String
        var language: String?
        var captionSource: String?
        var transcript: [TranscriptSegment]
        var words: [TranscriptSegment]?
        var translation: [String]?
        var translationEN: [String]?
        var syncAnchors: [[Double]]?
        var lyricsOffset: Double?
        var theme: String?
        var info: SongInfo?
    }

    @MainActor static func export(_ id: String) async -> URL? {
        guard let t = Library.shared.track(id), let resolved = Library.shared.resolveURL(for: t) else { return nil }
        defer { resolved.1() }
        guard let src = try? await Player.cachedReadable(resolved.0, id: id), let audio = try? Data(contentsOf: src) else { return nil }
        let safe = t.title.replacingOccurrences(of: "[/\\\\:?*\"<>|]", with: "-", options: .regularExpression)
        let audioName = safe + "." + (src.pathExtension.isEmpty ? "m4a" : src.pathExtension)
        let p = Payload(title: t.title, artist: t.artist, album: t.album, genre: t.genre, duration: t.duration, audioFile: audioName,
                        language: t.transcriptLanguage, captionSource: t.captionSource, transcript: t.transcript, words: t.words,
                        translation: t.translation, translationEN: t.translationEN, syncAnchors: t.syncAnchors, lyricsOffset: t.lyricsOffset,
                        theme: t.theme, info: t.info)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let json = try? enc.encode(p) else { return nil }
        var entries: [(String, Data)] = [("lyrics.json", json), (audioName, audio)]
        if let img = Artwork.shared.image(for: t), let jpg = img.jpegData(compressionQuality: 0.85) { entries.append(("cover.jpg", jpg)) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-\(UUID().uuidString.prefix(6))")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(safe + "." + ext)
        let data = entries
        let ok = await Task.detached(priority: .userInitiated) { (try? Zip.write(data, to: out)) != nil }.value
        return ok ? out : nil
    }

    @MainActor static func share(_ id: String) {
        Task {
            if let u = await export(id) { presentShare([u]) }
        }
    }

    /// Imports a .melodia (or older .audioscribe) file: audio to Documents/Shared, then lyrics + cover applied to the new track.
    @MainActor static func importPackage(_ url: URL) async -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let files = try? Zip.read(url), let json = files["lyrics.json"],
              let p = try? JSONDecoder().decode(Payload.self, from: json),
              let audio = files[p.audioFile] else { return false }
        let dir = Library.documentsURL.appendingPathComponent("Shared")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(p.audioFile)
        if FileManager.default.fileExists(atPath: dest.path), (try? Data(contentsOf: dest))?.count != audio.count {
            dest = dir.appendingPathComponent(UUID().uuidString.prefix(4) + " " + p.audioFile)
        }
        if !FileManager.default.fileExists(atPath: dest.path) { guard (try? audio.write(to: dest)) != nil else { return false } }
        // the inbox copy iOS may have made is no longer needed
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
        await Library.shared.scan()
        guard let t = Library.shared.tracks.first(where: { $0.source == .files && $0.rootKey == nil && $0.location.hasSuffix("/Shared/" + dest.lastPathComponent) }) else { return false }
        Library.shared.update(t.id) { x in
            x.title = p.title; x.artist = p.artist; x.album = p.album.isEmpty ? x.album : p.album; x.genre = p.genre
            x.transcript = p.transcript; x.words = p.words; x.translation = p.translation; x.translationEN = p.translationEN
            x.syncAnchors = p.syncAnchors; x.lyricsOffset = p.lyricsOffset; x.transcriptLanguage = p.language
            x.captionSource = p.captionSource ?? "lyrics"; x.transcriptState = p.transcript.isEmpty ? x.transcriptState : .done
            x.transcriptVersion = 6; x.noLyrics = p.captionSource != "lyrics" ? true : nil
            if let th = p.theme { x.theme = th }
            if let i = p.info { x.info = i }
        }
        if let cover = files["cover.jpg"] { Artwork.shared.setImported(cover, id: t.id) }
        Library.shared.save()
        return true
    }
}
