import SwiftUI

/// K. Duplicate finder and storage cleanup.
enum Storage {
    static var appSupport: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static var caches: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    static func size(_ url: URL, excluding: Set<String> = []) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        var total: Int64 = 0
        let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let u = e?.nextObject() as? URL {
            if excluding.contains(where: { u.path.contains($0) }) { continue }
            total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    struct Usage { var downloads: Int64 = 0; var imported: Int64 = 0; var voiceNotes: Int64 = 0; var artwork: Int64 = 0; var stems: Int64 = 0
        var model: Int64 = 0; var exports: Int64 = 0; var library: Int64 = 0; var other: Int64 = 0
        var total: Int64 { downloads + imported + voiceNotes + artwork + stems + model + exports + library + other } }

    static func usage() -> Usage {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var u = Usage()
        u.downloads = size(docs.appendingPathComponent("Podcasts")) + size(docs.appendingPathComponent("Downloads"))
        u.voiceNotes = size(docs.appendingPathComponent("Voice Notes"))
        u.imported = max(0, size(docs) - u.downloads - u.voiceNotes)
        u.artwork = size(appSupport.appendingPathComponent("artwork")) + size(caches.appendingPathComponent("artwork"))
        u.model = size(appSupport.appendingPathComponent("stems/Demucs.mlmodelc"))
        u.stems = max(0, size(appSupport.appendingPathComponent("stems")) - u.model)
        u.exports = size(caches.appendingPathComponent("exports"))
        u.library = size(appSupport.appendingPathComponent("library.json"))
        return u
    }

    static func cleanTitle(_ s: String) -> String {
        Library.tidyTitle(s).lowercased()
            .replacingOccurrences(of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    /// Groups of likely duplicates: same cleaned title + artist and duration within 2 s, or same file size and duration.
    @MainActor static func duplicates() -> [[Track]] {
        let ts = Library.shared.tracks
        var groups: [[Track]] = []
        var used = Set<String>()
        let byKey = Dictionary(grouping: ts) { cleanTitle($0.title) + "|" + cleanTitle($0.artist) }
        for (_, g) in byKey where g.count > 1 {
            let sorted = g.sorted { $0.duration < $1.duration }
            var cur: [Track] = []
            for t in sorted {
                if let l = cur.last, abs(l.duration - t.duration) > 2 { if cur.count > 1 { groups.append(cur) }; cur = [] }
                cur.append(t)
            }
            if cur.count > 1 { groups.append(cur) }
        }
        for g in groups { for t in g { used.insert(t.id) } }
        let bySize = Dictionary(grouping: ts.filter { !used.contains($0.id) && ($0.info?.fileSize ?? 0) > 0 }) { "\($0.info!.fileSize!)|\(Int($0.duration.rounded()))" }
        for (_, g) in bySize where g.count > 1 { groups.append(g) }
        return groups.sorted { $0[0].title.localizedCaseInsensitiveCompare($1[0].title) == .orderedAscending }
    }

    /// Deletes an imported/downloaded file (Music-library items can't be deleted by apps).
    @MainActor static func deleteFile(_ t: Track) -> Bool {
        guard t.source == .files, let r = Library.shared.resolveURL(for: t) else { return false }
        defer { r.1() }
        do { try FileManager.default.removeItem(at: r.0) } catch { return false }
        Separator.shared.remove(t.id)
        return true
    }
}

struct StorageView: View {
    @EnvironmentObject var library: Library
    @State private var usage = Storage.Usage()
    @State private var dups: [[Track]] = []
    @State private var confirm: Action?
    @State private var loading = true

    enum Action: Identifiable { case exports, artwork, stems, transcripts, downloads, file(Track)
        var id: String { switch self { case .file(let t): return t.id; default: return "\(self)" } } }

    var body: some View {
        List {
            Section {
                row("Downloads & podcasts", usage.downloads, "arrow.down.circle")
                row("Imported audio", usage.imported, "doc")
                row("Voice notes", usage.voiceNotes, "mic")
                row("Artwork cache", usage.artwork, "photo")
                row("AI karaoke stems", usage.stems, "wand.and.stars")
                row("AI karaoke model (compiled)", usage.model, "cpu")
                row("Exported Music-app audio", usage.exports, "square.and.arrow.down")
                row("Lyrics, transcripts & library", usage.library, "text.quote")
                LabeledContent { Text(fmtBytes(usage.total)).bold() } label: { Text("Total").bold() }
            } header: { Text("Storage used by Melodia") } footer: { if loading { Text("Measuring…") } }
            Section {
                Button { confirm = .exports } label: { Label("Clear Exported Audio Cache", systemImage: "trash") }
                Button { confirm = .artwork } label: { Label("Clear Artwork Cache", systemImage: "photo.badge.arrow.down") }
                Button { confirm = .stems } label: { Label("Delete AI Karaoke Stems", systemImage: "wand.and.stars") }
                Button { confirm = .transcripts } label: { Label("Clear Lyrics & Transcripts", systemImage: "text.badge.xmark") }
                Button(role: .destructive) { confirm = .downloads } label: { Label("Delete Downloads & Podcasts", systemImage: "trash.fill") }
            } header: { Text("Clean up") } footer: {
                Text("Caches are rebuilt when needed: covers are looked up again, Music-app songs re-exported, lyrics found again. Deleting downloads removes the files.")
            }
            Section {
                if dups.isEmpty && !loading { Text("No duplicates found.").foregroundStyle(.secondary) }
                ForEach(Array(dups.enumerated()), id: \.offset) { _, g in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g[0].title).font(.headline)
                        ForEach(g) { t in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text("\(t.displayArtist) · \(fmtTime(t.duration))").font(.subheadline)
                                    Text(t.source == .musicLibrary ? "Music library" : t.location).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if t.source == .files && !KidsMode.shared.enabled {
                                    Button(role: .destructive) { confirm = .file(t) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            } header: { Text("Duplicates") } footer: {
                Text("Same title and artist with lengths within 2 seconds, or the same file size and length. Songs from the Music app can only be removed in the Music app.")
            }
        }
        .navigationTitle("Storage & Duplicates")
        .task { await refresh() }
        .refreshable { await refresh() }
        .confirmationDialog("Are you sure?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            if let c = confirm { Button(label(c), role: .destructive) { perform(c) } }
        }
    }

    func row(_ title: String, _ bytes: Int64, _ icon: String) -> some View {
        LabeledContent { Text(fmtBytes(bytes)).foregroundStyle(.secondary) } label: { Label(title, systemImage: icon) }
    }

    func label(_ a: Action) -> String {
        switch a {
        case .exports: return "Clear exported audio"
        case .artwork: return "Clear artwork (look up again)"
        case .stems: return "Delete all AI karaoke stems"
        case .transcripts: return "Clear all lyrics & transcripts"
        case .downloads: return "Delete all downloads & podcasts"
        case .file(let t): return "Delete “\(t.title)” file"
        }
    }

    func perform(_ a: Action) {
        let fm = FileManager.default
        switch a {
        case .exports: try? fm.removeItem(at: Storage.caches.appendingPathComponent("exports"))
        case .artwork:
            try? fm.removeItem(at: Storage.appSupport.appendingPathComponent("artwork"))
            try? fm.removeItem(at: Storage.caches.appendingPathComponent("artwork"))
            for t in library.tracks { library.update(t.id) { $0.artworkFile = nil; $0.artworkLookupDone = false; $0.artworkSource = nil; $0.artworkTries = nil } }
            library.save(); Artwork.shared.fillMissing()
        case .stems:
            let stems = Storage.appSupport.appendingPathComponent("stems")
            for u in (try? fm.contentsOfDirectory(at: stems, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent != "Demucs.mlmodelc" {
                try? fm.removeItem(at: u)
            }
            Separator.shared.objectWillChange.send()
        case .transcripts:
            for t in library.tracks {
                library.update(t.id) { $0.transcript = []; $0.words = nil; $0.transcriptState = .none; $0.doneChunks = nil; $0.translation = nil
                    $0.translationEN = nil; $0.captionSource = nil; $0.summary = nil; $0.transcriptVersion = nil }
            }
            library.save()
        case .downloads:
            try? fm.removeItem(at: Library.documentsURL.appendingPathComponent("Podcasts"))
            try? fm.removeItem(at: Library.documentsURL.appendingPathComponent("Downloads"))
            UserDefaults.standard.removeObject(forKey: "downloadedEpisodes")
            Task { await library.scan() }
        case .file(let t):
            if Storage.deleteFile(t) { Task { await library.scan(); await refresh() } }
        }
        Task { await refresh() }
    }

    func refresh() async {
        loading = true
        usage = await Task.detached(priority: .userInitiated) { Storage.usage() }.value
        for t in library.tracks where t.info?.fileSize == nil && t.source == .files { SongInfoService.shared.load(t.id, online: false) }
        dups = Storage.duplicates()
        loading = false
    }
}
