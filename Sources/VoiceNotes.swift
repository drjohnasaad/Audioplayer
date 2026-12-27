import SwiftUI
import AVFoundation

/// Q. Voice notes studio: records AAC .m4a into Documents/Voice Notes, adds it to the library under the
/// "Voice Notes" theme, transcribes it with the existing Transcriber, and can translate it (Arabic ⇄ English).
@MainActor
final class VoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = VoiceRecorder()
    @Published private(set) var recording = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var level: Float = 0
    @Published var error: String?
    @Published var lastSavedID: String?
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var url: URL?

    static var folder: URL {
        let d = Library.documentsURL.appendingPathComponent("Voice Notes")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func start() async {
        error = nil
        let ok: Bool = await withCheckedContinuation { c in AVAudioSession.sharedInstance().requestRecordPermission { c.resume(returning: $0) } }
        guard ok else { error = "Allow the microphone for Melodia in iPhone Settings."; return }
        Player.shared.pause()
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetooth])
            try s.setActive(true)
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let u = Self.folder.appendingPathComponent("Voice Note \(f.string(from: Date())).m4a")
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
                                           AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue, AVEncoderBitRateKey: 96000]
            let r = try AVAudioRecorder(url: u, settings: settings)
            r.isMeteringEnabled = true
            r.delegate = self
            guard r.record() else { throw CocoaError(.fileWriteUnknown) }
            recorder = r; url = u; recording = true; elapsed = 0
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                Task { @MainActor in
                    let me = VoiceRecorder.shared
                    guard let r = me.recorder else { return }
                    r.updateMeters()
                    me.elapsed = r.currentTime
                    me.level = max(0, (r.averagePower(forChannel: 0) + 50) / 50)
                }
            }
        } catch {
            self.error = "Couldn't start recording."
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        }
    }

    func stop(transcribe: Bool = true) {
        guard let r = recorder, let u = url else { return }
        r.stop()
        timer?.invalidate(); timer = nil
        recorder = nil; recording = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        Task {
            await Library.shared.scan()
            guard let t = Library.shared.tracks.first(where: { $0.source == .files && $0.rootKey == nil && $0.location.hasSuffix("/Voice Notes/" + u.lastPathComponent) }) else { return }
            Library.shared.update(t.id) { $0.theme = "Voice Notes"; $0.noLyrics = true; $0.artist = $0.artist.isEmpty ? "Voice Note" : $0.artist }
            Library.shared.save()
            lastSavedID = t.id
            if transcribe { Transcriber.shared.enqueue(t.id, front: true) }
        }
    }

    func cancel() {
        recorder?.stop(); recorder?.deleteRecording()
        timer?.invalidate(); timer = nil
        recorder = nil; recording = false
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }
}

struct VoiceNotesView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var transcriber: Transcriber
    @ObservedObject private var rec = VoiceRecorder.shared
    @ObservedObject private var tr = Translator.shared

    var notes: [Track] { library.tracks.filter { $0.theme == "Voice Notes" || $0.location.contains("/Voice Notes/") }.sorted { $0.addedAt > $1.addedAt } }

    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    Text(fmtTime(rec.elapsed)).font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    Capsule().fill(.white.opacity(0.85)).frame(width: max(8, CGFloat(rec.level) * 260), height: 6).animation(.linear(duration: 0.1), value: rec.level)
                    HStack(spacing: 30) {
                        if rec.recording {
                            Button { rec.cancel() } label: { Image(systemName: "xmark").font(.title2).frame(width: 56, height: 56).background(Theme.card, in: Circle()) }
                        }
                        Button {
                            if rec.recording { rec.stop() } else { Task { await rec.start() } }
                        } label: {
                            ZStack {
                                Circle().fill(.white).frame(width: 76, height: 76)
                                Image(systemName: rec.recording ? "stop.fill" : "mic.fill").font(.system(size: 30, weight: .bold)).foregroundStyle(.black)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    if let e = rec.error { Text(e).font(.footnote).foregroundStyle(.orange) }
                    Text(rec.recording ? "Recording… tap stop to save and transcribe." : "Tap to record. Notes are saved in Files › Melodia › Voice Notes and transcribed automatically.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
            }
            Section("Your voice notes") {
                if notes.isEmpty { Text("No voice notes yet.").foregroundStyle(.secondary) }
                ForEach(notes) { t in
                    VStack(alignment: .leading, spacing: 6) {
                        TrackRow(track: t).onTapGesture { player.play(t, in: notes) }
                        if !t.transcript.isEmpty {
                            Text(t.fullTranscript).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                                .environment(\.layoutDirection, t.isRTL ? .rightToLeft : .leftToRight)
                            if let en = t.translationEN, en.contains(where: { !$0.isEmpty }) {
                                Text(en.joined(separator: " ")).font(.subheadline).lineLimit(4)
                            }
                            if let ar = t.translation, ar.contains(where: { !$0.isEmpty }) {
                                Text(ar.joined(separator: " ")).font(.subheadline).lineLimit(4).multilineTextAlignment(.trailing)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            HStack {
                                if t.isRTL {
                                    Button { tr.translateToEnglish(t.id) } label: { Label("Translate to English", systemImage: "character.book.closed") }
                                } else {
                                    Button { tr.translate(t.id) } label: { Label("Translate to Arabic", systemImage: "character.book.closed.ar") }
                                }
                                if tr.working.contains(t.id) { ProgressView() }
                                Spacer()
                                Button { presentShare([t.fullTranscript]) } label: { Image(systemName: "square.and.arrow.up") }
                            }
                            .buttonStyle(.borderless).font(.caption.weight(.semibold))
                        } else if t.transcriptState == .running || t.transcriptState == .queued {
                            HStack { ProgressView(); Text("Transcribing…").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .contextMenu { TrackMenu(track: t) }
                }
            }
            Color.clear.frame(height: 70).listRowSeparator(.hidden)
        }
        .navigationTitle("Voice Notes")
    }
}
