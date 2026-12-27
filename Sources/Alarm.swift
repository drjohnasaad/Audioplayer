import SwiftUI
import UserNotifications
import AVFoundation

/// H. Wake-up alarm. Two parts, and the screen says so plainly:
/// 1) a local notification at the time, whose sound is a 29-second clip of the chosen song
///    (iOS plays custom notification sounds up to 30 s from Library/Sounds) — this works even when the app is closed;
/// 2) if AudioScribe is still running (open, or in the background playing audio), the whole song starts
///    in the app with a 45-second fade-in.
@MainActor
final class AlarmManager: ObservableObject {
    static let shared = AlarmManager()
    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "alarmOn")
    @Published var time: Date = (UserDefaults.standard.object(forKey: "alarmTime") as? Date) ?? Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: Date())!
    @Published var trackID: String? = UserDefaults.standard.string(forKey: "alarmTrack")
    @Published var status: String?
    private var timer: Timer?
    private var fadeTimer: Timer?

    static let soundName = "audioscribe-alarm.caf"

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Task { @MainActor in AlarmManager.shared.check() } }
    }

    var nextFire: Date {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.nextDate(after: Date(), matching: c, matchingPolicy: .nextTime) ?? Date()
    }

    func save() {
        UserDefaults.standard.set(enabled, forKey: "alarmOn")
        UserDefaults.standard.set(time, forKey: "alarmTime")
        UserDefaults.standard.set(trackID, forKey: "alarmTrack")
        UserDefaults.standard.set(nextFire, forKey: "alarmNextFire")
        Task { await schedule() }
    }

    private func schedule() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["alarm"])
        guard enabled else { status = nil; return }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { status = "Notifications are off for Melodia. Turn them on in iPhone Settings so the alarm can ring."; return }
        let t = trackID.flatMap { Library.shared.track($0) }
        var soundOK = false
        if let t { soundOK = await Self.makeClip(t) }
        let content = UNMutableNotificationContent()
        content.title = "Wake up"
        content.body = t.map { "\($0.title) — \($0.displayArtist). Open Melodia to keep playing." } ?? "Melodia alarm"
        content.sound = soundOK ? UNNotificationSound(named: UNNotificationSoundName(Self.soundName)) : .default
        content.userInfo = ["alarmTrack": trackID ?? ""]
        let comps = Calendar.current.dateComponents([.hour, .minute], from: time)
        let req = UNNotificationRequest(identifier: "alarm", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: true))
        try? await center.add(req)
        status = "Rings \(nextFire.formatted(date: .abbreviated, time: .shortened))" + (soundOK ? " with a clip of the song." : ".")
    }

    /// Writes a 29 s PCM .caf clip of the song (from its first loud part) to Library/Sounds.
    static func makeClip(_ t: Track) async -> Bool {
        guard let resolved = Library.shared.resolveURL(for: t) else { return false }
        defer { resolved.1() }
        guard let url = try? await Player.cachedReadable(resolved.0, id: t.id) else { return false }
        return await Task.detached(priority: .utility) { () -> Bool in
            let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Sounds")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let out = dir.appendingPathComponent(AlarmManager.soundName)
            try? FileManager.default.removeItem(at: out)
            guard let f = try? AVAudioFile(forReading: url) else { return false }
            let sr = f.processingFormat.sampleRate
            let frames = AVAudioFrameCount(min(29 * sr, Double(f.length)))
            f.framePosition = min(AVAudioFramePosition(8 * sr), max(0, f.length - AVAudioFramePosition(frames)))
            guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: frames),
                  (try? f.read(into: buf, frameCount: frames)) != nil else { return false }
            // gentle 3 s fade-in
            if let ch = buf.floatChannelData {
                let fade = Int(min(3 * sr, Double(buf.frameLength)))
                for c in 0..<Int(buf.format.channelCount) { for i in 0..<fade { ch[c][i] *= Float(i) / Float(fade) } }
            }
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr,
                                           AVNumberOfChannelsKey: buf.format.channelCount, AVLinearPCMBitDepthKey: 16,
                                           AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false]
            guard let w = try? AVAudioFile(forWriting: out, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) else { return false }
            return (try? w.write(from: buf)) != nil
        }.value
    }

    /// In-app alarm: runs while the app is alive (open or playing in the background).
    private func check() {
        guard enabled, let due = UserDefaults.standard.object(forKey: "alarmNextFire") as? Date else { return }
        let now = Date()
        guard now >= due else { return }
        UserDefaults.standard.set(nextFire, forKey: "alarmNextFire")
        guard now.timeIntervalSince(due) < 120 else { return }     // missed while suspended: the notification covered it
        ring()
    }

    func ring() {
        guard let id = trackID, let t = Library.shared.track(id) else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["alarm"])
        let p = Player.shared
        p.setFadeVolume(0.02)
        p.play(t, in: [t], startAt: 0)
        let start = Date()
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { tm in
            Task { @MainActor in
                let f = Float(Date().timeIntervalSince(start) / 45)
                Player.shared.setFadeVolume(max(0.02, min(f, 1)))
                if f >= 1 { tm.invalidate() }
            }
        }
    }
}

struct AlarmView: View {
    @ObservedObject private var alarm = AlarmManager.shared
    @EnvironmentObject var library: Library
    var body: some View {
        Form {
            Section {
                Toggle(isOn: $alarm.enabled) { Label("Alarm", systemImage: "alarm.fill") }
                DatePicker("Time", selection: $alarm.time, displayedComponents: .hourAndMinute)
                Picker("Song", selection: $alarm.trackID) {
                    Text("Choose…").tag(String?.none)
                    ForEach(library.tracks.filter { $0.isSongLike }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) { t in
                        Text("\(t.title) — \(t.displayArtist)").tag(String?.some(t.id))
                    }
                }
                Button { alarm.save() } label: { Label("Save Alarm", systemImage: "checkmark.circle.fill") }
                if let s = alarm.status { Text(s).font(.footnote).foregroundStyle(.secondary) }
            } footer: {
                Text("How it rings: iOS lets apps ring only through a notification, so at the time you get a notification that plays a 29-second clip of your song (works even if Melodia is closed, but not on Silent or in Focus without notifications). If Melodia is still open or playing in the background, the full song also starts in the app and fades in over 45 seconds. If the app was closed, tap the notification to keep listening.")
            }
            Section { Button("Test Now") { alarm.ring() } }
        }
        .navigationTitle("Wake-Up Alarm")
        .onChange(of: alarm.enabled) { _ in alarm.save() }
    }
}
