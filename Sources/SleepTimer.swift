import Foundation
import CoreMotion
import AVFoundation

/// Sleep mode: stop after a set time / at the end of the song, or when the phone has lain still
/// for 15 minutes (you've fallen asleep). Always fades out gently over 30 seconds.
@MainActor
final class SleepTimer: ObservableObject {
    static let shared = SleepTimer()

    enum Mode: Equatable { case off, minutes(Int), endOfSong, whenAsleep }
    @Published private(set) var mode: Mode = .off
    @Published private(set) var endsAt: Date?
    @Published private(set) var fading = false

    private var timer: Timer?
    private let motion = CMMotionManager()
    private var stillSince: Date?
    private var lastAccel: CMAcceleration?
    static let stillMinutes: Double = 15

    func set(_ m: Mode) {
        cancel()
        mode = m
        switch m {
        case .off: return
        case .minutes(let n): endsAt = Date().addingTimeInterval(Double(n) * 60)
        case .endOfSong: endsAt = nil
        case .whenAsleep: startMotion()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in SleepTimer.shared.tick() }
        }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        motion.stopAccelerometerUpdates()
        stillSince = nil; lastAccel = nil
        endsAt = nil; mode = .off
        if fading { Player.shared.setFadeVolume(1); fading = false }
    }

    var label: String {
        switch mode {
        case .off: return "Off"
        case .endOfSong: return "End of song"
        case .whenAsleep: return "When I fall asleep"
        case .minutes:
            guard let e = endsAt else { return "" }
            let s = max(0, Int(e.timeIntervalSinceNow))
            return String(format: "%d:%02d left", s / 60, s % 60)
        }
    }

    private func startMotion() {
        guard motion.isAccelerometerAvailable else { return }
        motion.accelerometerUpdateInterval = 1
        stillSince = Date()
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let a = data?.acceleration else { return }
            if let l = self.lastAccel {
                let d = abs(a.x - l.x) + abs(a.y - l.y) + abs(a.z - l.z)
                if d > 0.06 { self.stillSince = Date() }      // phone moved: you're awake
            }
            self.lastAccel = a
        }
    }

    private func tick() {
        let p = Player.shared
        guard p.isPlaying || fading else { return }
        var remaining: Double? = nil
        switch mode {
        case .off: return
        case .minutes: remaining = endsAt.map { $0.timeIntervalSinceNow }
        case .endOfSong: remaining = max(p.duration - p.time, 0)
        case .whenAsleep:
            if let s = stillSince { remaining = Self.stillMinutes * 60 - Date().timeIntervalSince(s) }
        }
        objectWillChange.send()
        guard let r = remaining else { return }
        if r <= 30 {
            fading = true
            p.setFadeVolume(Float(max(r, 0) / 30))
            if r <= 0 {
                p.pause()
                p.setFadeVolume(1)
                fading = false
                cancel()
            }
        } else if fading {
            fading = false; p.setFadeVolume(1)        // moved again in "asleep" mode: back to full volume
        }
    }
}
