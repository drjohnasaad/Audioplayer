import SwiftUI

// MARK: - Library › Downloads: everything saved inside Melodia (Free Music, podcast episodes, PDF audiobooks, link downloads).

enum DownloadsIndex {
    /// Folders inside Melodia's Documents that hold things downloaded or made in the app, with their label.
    static let folders: [(String, String, String)] = [
        ("/Free Music/", "Free Music", "music.note"),
        ("/Podcasts/", "Podcast", "mic.fill"),
        ("/PDF Audiobooks/", "Audiobook", "book.fill"),
        ("/Downloads/", "Download", "arrow.down.circle"),
        ("/Recordings/", "Recording", "dot.radiowaves.left.and.right"),
    ]

    static func kind(_ t: Track) -> (label: String, icon: String)? {
        guard t.source == .files, t.rootKey == nil else { return nil }
        for f in folders where t.location.hasPrefix(f.0) { return (f.1, f.2) }
        return nil
    }

    @MainActor static func all() -> [Track] { Library.shared.tracks.filter { kind($0) != nil } }

    static func url(_ t: Track) -> URL { URL(fileURLWithPath: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path + t.location) }

    static func size(_ t: Track) -> Int64 {
        if let s = t.info?.fileSize, s > 0 { return s }
        return Int64((try? url(t).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    static func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

/// Deleted downloads wait a few seconds in a private folder so Undo can bring them back.
@MainActor
final class DownloadTrash: ObservableObject {
    static let shared = DownloadTrash()
    struct Item { let track: Track; let original: URL; let parked: URL }
    @Published private(set) var last: Item?
    @Published private(set) var hidden: Set<String> = []
    private var purge: Task<Void, Never>?

    private var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("DeletedDownloads")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func delete(_ t: Track) {
        finish()   // a previous delete is final once another one starts
        let src = DownloadsIndex.url(t)
        let dst = dir.appendingPathComponent(UUID().uuidString + "-" + src.lastPathComponent)
        guard (try? FileManager.default.moveItem(at: src, to: dst)) != nil else { return }
        if Player.shared.current?.id == t.id { Player.shared.next() }
        hidden.insert(t.id)
        last = Item(track: t, original: src, parked: dst)
        purge = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { self?.finish() }
        }
    }

    func undo() {
        purge?.cancel()
        guard let i = last else { return }
        try? FileManager.default.moveItem(at: i.parked, to: i.original)
        hidden.remove(i.track.id)
        last = nil
    }

    /// Makes the pending delete permanent and drops it from the library.
    func finish() {
        purge?.cancel()
        guard let i = last else { return }
        try? FileManager.default.removeItem(at: i.parked)
        Separator.shared.remove(i.track.id)
        last = nil
        Task { await Library.shared.scan(); hidden.remove(i.track.id) }
    }
}

struct DownloadsList: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var trash = DownloadTrash.shared
    @AppStorage("downloadsSort") private var sort = "newest"
    @State private var query = ""

    private var items: [Track] {
        var list = library.tracks.filter { DownloadsIndex.kind($0) != nil && !trash.hidden.contains($0.id) }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.artist.localizedCaseInsensitiveContains(q) || $0.album.localizedCaseInsensitiveContains(q) }
        }
        return sort == "name" ? list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                              : list.sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        let list = items
        let total = list.reduce(Int64(0)) { $0 + DownloadsIndex.size($1) }
        List {
            Section {
                HStack(spacing: 10) {
                    Button { if let f = list.first { player.shuffle = false; player.play(f, in: list, startAt: 0) } } label: {
                        Label("Play All", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                    Button { if let f = list.randomElement() { player.shuffle = true; player.play(f, in: list, startAt: 0) } } label: {
                        Label("Shuffle", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.white)
                }
                .disabled(list.isEmpty)
                .listRowSeparator(.hidden)
                HStack {
                    Label("\(list.count) item\(list.count == 1 ? "" : "s") · \(DownloadsIndex.format(total)) used", systemImage: "internaldrive")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Sort", selection: $sort) { Text("Newest").tag("newest"); Text("Name").tag("name") }
                        .pickerStyle(.menu).font(.footnote)
                }
                .listRowSeparator(.hidden)
            }
            if list.isEmpty {
                Text(query.isEmpty ? "Nothing downloaded yet. Free Music, podcast episodes, PDF audiobooks and link downloads show up here."
                                   : "No downloads match “\(query)”.")
                    .font(.subheadline).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
            ForEach(list) { t in
                DownloadRow(track: t)
                    .onTapGesture { player.play(t, in: list) }
                    .contextMenu { TrackMenu(track: t) }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) { withAnimation { trash.delete(t) } } label: { Label("Delete", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button { library.toggleFavorite(t.id) } label: {
                            Label(t.favorite == true ? "Unfavorite" : "Favorite", systemImage: t.favorite == true ? "heart.slash" : "heart")
                        }
                        .tint(.white.opacity(0.35))
                    }
            }
            Color.clear.frame(height: 80).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search downloads")
        .overlay(alignment: .bottom) {
            if let i = trash.last {
                HStack {
                    Text("Deleted “\(i.track.title)”").lineLimit(1).font(.subheadline)
                    Spacer()
                    Button("Undo") { withAnimation { trash.undo() } }.font(.subheadline.weight(.bold))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.16)))
                .padding(.horizontal, 16).padding(.bottom, 76)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut, value: trash.last?.track.id)
    }
}

struct DownloadRow: View {
    let track: Track
    @EnvironmentObject var player: Player
    var body: some View {
        let kind = DownloadsIndex.kind(track)
        HStack(spacing: 12) {
            ArtworkView(track: track, size: 52, corner: 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title).lineLimit(1).fontWeight(player.current?.id == track.id ? .bold : .regular)
                HStack(spacing: 6) {
                    if let k = kind { Label(k.label, systemImage: k.icon).labelStyle(.titleAndIcon) }
                    Text("· " + DownloadsIndex.format(DownloadsIndex.size(track)))
                    if track.duration > 0 { Text("· " + fmtTime(track.duration)) }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if track.favorite == true { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.white) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays this download. Swipe left to delete, right to favorite.")
    }
}

/// Library home: newest downloads, header opens the Downloads tab.
struct DownloadsShelf: View {
    @Binding var tab: Int
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    var body: some View {
        let list = library.tracks.filter { DownloadsIndex.kind($0) != nil }.sorted { $0.addedAt > $1.addedAt }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button { withAnimation { tab = 1 } } label: {
                    HStack(spacing: 6) {
                        Text("Downloads").font(.title2.bold()).foregroundStyle(.primary)
                        Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain).padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(list.prefix(20)) { t in
                            Button { player.play(t, in: list) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    ArtworkView(track: t, size: 150, corner: 10)
                                    Text(t.title).font(.subheadline).lineLimit(1).frame(width: 150, alignment: .leading)
                                    Text(DownloadsIndex.kind(t)?.label ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        .frame(width: 150, alignment: .leading)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu { TrackMenu(track: t) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}
