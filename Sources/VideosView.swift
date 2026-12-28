import SwiftUI
import AVFoundation

/// E. Library › Videos: imported video files as a grid with thumbnails (AVAssetImageGenerator), duration,
/// sort by date or name, search and delete. Tapping plays the file and opens Now Playing, where the
/// Audio only / Video switch (Picture in Picture, AirPlay) lives.
@MainActor
final class VideoThumbs: ObservableObject {
    static let shared = VideoThumbs()
    @Published private(set) var images: [String: UIImage] = [:]
    private var working = Set<String>()

    func load(_ t: Track) {
        guard images[t.id] == nil, !working.contains(t.id), let r = Library.shared.resolveURL(for: t) else { return }
        working.insert(t.id)
        let url = r.0, release = r.1, id = t.id
        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 480, height: 480)
            let secs = CMTimeGetSeconds(asset.duration)
            let at = CMTime(seconds: secs.isFinite && secs > 4 ? min(secs * 0.1, 10) : 0, preferredTimescale: 600)
            let cg = try? gen.copyCGImage(at: at, actualTime: nil)
            await MainActor.run {
                release()
                VideoThumbs.shared.working.remove(id)
                if let cg { VideoThumbs.shared.images[id] = UIImage(cgImage: cg) }
            }
        }
    }
}

struct VideosGrid: View {
    enum Sort: String, CaseIterable, Identifiable { case date = "Date Added", name = "Name"; var id: String { rawValue } }
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var thumbs = VideoThumbs.shared
    @AppStorage("videosSort") private var sortRaw = Sort.date.rawValue
    @State private var search = ""
    @State private var toDelete: Track?

    var videos: [Track] {
        var v = library.tracks.filter { $0.isVideo }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { v = v.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.album.localizedCaseInsensitiveContains(q) } }
        if sortRaw == Sort.name.rawValue { v.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }
        else { v.sort { $0.addedAt > $1.addedAt } }
        return v
    }

    var body: some View {
        let list = videos
        List {
            if list.isEmpty {
                Text(search.isEmpty ? "No videos yet. Import mp4, mov or m4v files from Files or Photos with the + button in the Library." : "No videos match.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { i in
                HStack(alignment: .top, spacing: 12) {
                    cell(list[i], in: list)
                    if i + 1 < list.count { cell(list[i + 1], in: list) } else { Color.clear.frame(maxWidth: .infinity) }
                }
                .listRowSeparator(.hidden)
                .swipeActions {
                    if i + 1 < list.count {
                        Button(role: .destructive) { toDelete = list[i + 1] } label: { Label("Delete right", systemImage: "trash") }
                    }
                    Button(role: .destructive) { toDelete = list[i] } label: { Label(i + 1 < list.count ? "Delete left" : "Delete", systemImage: "trash") }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .searchable(text: $search, prompt: "Search videos")
        .navigationTitle("Videos")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sort by", selection: $sortRaw) { ForEach(Sort.allCases) { Text($0.rawValue).tag($0.rawValue) } }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                .accessibilityLabel("Sort videos")
            }
        }
        .confirmationDialog("Delete \"\(toDelete?.title ?? "")\" from this iPhone?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
            Button("Delete Video", role: .destructive) {
                if let t = toDelete {
                    if player.current?.id == t.id { player.pause() }
                    if Storage.deleteFile(t) { Task { await library.scan() } }
                }
                toDelete = nil
            }
        }
    }

    func cell(_ t: Track, in list: [Track]) -> some View {
        Button {
            player.play(t, in: list)
            SheetRouter.shared.nowPlayingRequested = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 10).fill(Theme.card)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .overlay {
                            if let img = thumbs.images[t.id] {
                                Image(uiImage: img).resizable().scaledToFill()
                            } else {
                                Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    if t.duration > 0 {
                        Text(fmtTime(t.duration)).font(.caption2.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.black.opacity(0.7), in: Capsule()).foregroundStyle(.white).padding(6)
                    }
                }
                Text(t.title).font(.subheadline).lineLimit(2).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear { thumbs.load(t) }
        .contextMenu {
            TrackMenu(track: t)
            Button(role: .destructive) { toDelete = t } label: { Label("Delete Video", systemImage: "trash") }
        }
        .accessibilityLabel("\(t.title), video, \(fmtTime(t.duration))")
    }
}
