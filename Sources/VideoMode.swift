import SwiftUI
import AVKit
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers

/// X. Video files the user imports himself (mp4, mov, m4v from Files, Photos or the share sheet).
/// "Audio only" (default) plays the video's sound through the normal audio engine, so EQ, karaoke,
/// lyrics, transcription, background play and Lock Screen controls all work as for any song (the audio
/// track is exported once to an .m4a when AVAudioFile can't read the container directly).
/// "Video" switches to an AVPlayer on the original file at the same position, shown in an
/// AVPlayerViewController with Picture in Picture and AirPlay to Apple TV / AirPlay TVs.
/// Only local, user-owned files; nothing is downloaded or streamed from video sites.
@MainActor
final class VideoMode: ObservableObject {
    static let shared = VideoMode()
    @Published private(set) var active = false
    @Published var pipActive = false
    private(set) var player: AVPlayer?
    private(set) var trackID: String?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var release: (() -> Void)?

    static let movieTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, UTType("com.apple.m4v-video") ?? .movie]

    /// Starts video playback of `t` at `time`. Returns false when the file can't be opened.
    func start(for t: Track, at time: Double, playing: Bool, rate: Float) -> Bool {
        stop()
        guard let resolved = Library.shared.resolveURL(for: t) else { return false }
        release = resolved.1
        let item = AVPlayerItem(url: resolved.0)
        item.audioTimePitchAlgorithm = .timeDomain
        let p = AVPlayer(playerItem: item)
        p.allowsExternalPlayback = true                         // AirPlay video to Apple TV / AirPlay TVs
        p.usesExternalPlaybackWhileExternalScreenIsActive = true
        p.seek(to: CMTime(seconds: max(0, time), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        player = p
        trackID = t.id
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { tm in
            Task { @MainActor in
                guard VideoMode.shared.active, tm.seconds.isFinite else { return }
                Player.shared.time = tm.seconds
                Player.shared.videoTick()
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { _ in
            Task { @MainActor in Player.shared.videoEnded() }
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if playing { p.playImmediately(atRate: rate) }
        active = true
        return true
    }

    /// Stops video playback; returns where it was and whether it was playing.
    @discardableResult func stop() -> (time: Double, playing: Bool) {
        guard let p = player else { active = false; return (0, false) }
        let t = p.currentTime().seconds
        let playing = p.rate > 0
        p.pause()
        if let o = timeObserver { p.removeTimeObserver(o) }
        timeObserver = nil
        if let e = endObserver { NotificationCenter.default.removeObserver(e) }
        endObserver = nil
        player = nil
        trackID = nil
        release?(); release = nil
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        active = false
        pipActive = false
        return (t.isFinite ? t : 0, playing)
    }

    func play(rate: Float) { player?.playImmediately(atRate: rate) }
    func pause() { player?.pause() }
    func seek(_ s: Double) { player?.seek(to: CMTime(seconds: max(0, s), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }
    func setRate(_ r: Float) { if let p = player, p.rate > 0 { p.rate = r } }
}

extension Track {
    /// True for imported video files (mp4 / mov / m4v that contain a picture track).
    var isVideo: Bool { hasVideo == true }
}

// MARK: - UI

/// "Audio only / Video" switch shown in Now Playing for video files.
struct VideoModeToggle: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var video = VideoMode.shared

    var body: some View {
        Picker("Playback", selection: Binding(get: { video.active }, set: { $0 ? player.enterVideo() : player.exitVideo() })) {
            Label("Audio only", systemImage: "headphones").tag(false)
            Label("Video", systemImage: "play.rectangle").tag(true)
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Audio only or video")
    }
}

/// Full-screen video with the system controls, Picture in Picture and AirPlay.
struct VideoScreen: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var video = VideoMode.shared

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if let p = video.player {
                SystemVideoPlayer(player: p).ignoresSafeArea()
            }
            HStack {
                Button { player.exitVideo() } label: {
                    Label("Audio only", systemImage: "headphones")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .accessibilityHint("Switches back to audio with lyrics")
                Spacer()
                RoutePicker().frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .accessibilityLabel("AirPlay")
            }
            .padding(.horizontal).padding(.top, 8)
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
    }
}

/// AVPlayerViewController with Picture in Picture. When the app goes to the background without PiP, the
/// player is detached from the view so its sound keeps playing (iOS pauses video that's attached to a
/// visible layer otherwise), and re-attached when the app comes back.
struct SystemVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.updatesNowPlayingInfoCenter = false            // Melodia keeps the Lock Screen info itself
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.delegate = context.coordinator
        context.coordinator.vc = vc
        context.coordinator.observe()
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player && !context.coordinator.detached { vc.player = player }
        context.coordinator.player = player
    }

    func makeCoordinator() -> Coordinator { Coordinator(player: player) }

    final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
        weak var vc: AVPlayerViewController?
        var player: AVPlayer
        var detached = false
        var pip = false
        private var tokens: [NSObjectProtocol] = []
        init(player: AVPlayer) { self.player = player }

        func observe() {
            let nc = NotificationCenter.default
            tokens.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, let vc = self.vc else { return }
                if !self.pip && !self.player.isExternalPlaybackActive { vc.player = nil; self.detached = true }
            })
            tokens.append(nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.detached else { return }
                self.vc?.player = self.player; self.detached = false
            })
        }
        deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }

        func playerViewControllerDidStartPictureInPicture(_ c: AVPlayerViewController) {
            pip = true
            Task { @MainActor in VideoMode.shared.pipActive = true }
        }
        func playerViewControllerDidStopPictureInPicture(_ c: AVPlayerViewController) {
            pip = false
            Task { @MainActor in VideoMode.shared.pipActive = false }
        }
    }
}

/// System AirPlay picker (AVRoutePickerView), for sending video to an Apple TV or AirPlay TV.
struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = true
        v.tintColor = .white
        v.activeTintColor = .white
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

/// Copies a picked video into Documents/Videos (Files › Melodia › Videos).
enum VideoImport {
    nonisolated static func store(_ file: URL) -> URL? {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("Videos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var dst = dir.appendingPathComponent(file.lastPathComponent)
        if FileManager.default.fileExists(atPath: dst.path) {
            dst = dir.appendingPathComponent(String(UUID().uuidString.prefix(6)) + "-" + file.lastPathComponent)
        }
        return (try? FileManager.default.copyItem(at: file, to: dst)) != nil ? dst : nil
    }
}

/// Photos picker (PHPickerViewController) limited to videos.
struct PhotosVideoPicker: UIViewControllerRepresentable {
    let done: () -> Void
    func makeUIViewController(context: Context) -> PHPickerViewController {
        var cfg = PHPickerConfiguration()
        cfg.filter = .videos
        cfg.selectionLimit = 20
        cfg.preferredAssetRepresentationMode = .current
        let vc = PHPickerViewController(configuration: cfg)
        vc.delegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            let group = DispatchGroup()
            for r in results {
                let p = r.itemProvider
                guard let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .movie) == true }) else { continue }
                group.enter()
                p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                    if let url { _ = VideoImport.store(url) }      // the temporary file is gone after this returns
                    group.leave()
                }
            }
            group.notify(queue: .main) { [done] in
                done()
                Task { @MainActor in await Library.shared.scan() }
            }
        }
    }
}

struct PhotosVideoImporter: ViewModifier {
    @Binding var isPresented: Bool
    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) { PhotosVideoPicker { isPresented = false }.ignoresSafeArea() }
    }
}
