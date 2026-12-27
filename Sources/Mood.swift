import Foundation
import AVFoundation
import Accelerate

/// S. Mood mixes. A 30-second sample from the middle of each song is analysed on the device:
/// loudness (RMS), tempo (autocorrelation of a spectral-flux onset envelope) and brightness
/// (spectral centroid). Songs in the Faith & Worship theme are labelled Worship.
@MainActor
final class MoodAnalyzer: ObservableObject {
    static let shared = MoodAnalyzer()
    static let moods = ["Calm", "Upbeat", "Energetic", "Worship"]
    @Published private(set) var running = false
    @Published private(set) var done = 0
    static var enabled: Bool { UserDefaults.standard.object(forKey: "moodAnalysis") as? Bool ?? true }

    static func icon(_ m: String) -> String {
        switch m { case "Calm": return "leaf.fill"; case "Upbeat": return "sun.max.fill"; case "Energetic": return "bolt.fill"; default: return "hands.sparkles.fill" }
    }

    func analyzeAll(force: Bool = false) {
        guard Self.enabled, !running else { return }
        running = true
        Task {
            defer { running = false }
            let ids = Library.shared.tracks.filter { $0.isSongLike && (force || $0.mood == nil) }.map(\.id)
            for id in ids {
                guard let t = Library.shared.track(id) else { continue }
                if t.theme == "Faith & Worship" { Library.shared.update(id) { $0.mood = "Worship" }; done += 1; continue }
                guard let resolved = Library.shared.resolveURL(for: t) else { continue }
                let url = try? await Player.cachedReadable(resolved.0, id: id)
                guard let url else { resolved.1(); continue }
                let stats = await Task.detached(priority: .utility) { MoodAnalyzer.analyze(url: url, duration: t.duration) }.value
                resolved.1()
                if let st = stats {
                    let mood = Self.label(rms: st.0, bpm: st.1, centroid: st.2)
                    Library.shared.update(id) { $0.mood = mood; $0.moodStats = [st.0, st.1, st.2] }
                }
                done += 1
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            Library.shared.save()
        }
    }

    nonisolated static func label(rms: Double, bpm: Double, centroid: Double) -> String {
        // energy 0…1 from loudness, tempo and brightness
        let loud = min(max((rms + 30) / 20, 0), 1)          // -30 dBFS → 0, -10 dBFS → 1
        let fast = min(max((bpm - 70) / 80, 0), 1)          // 70 → 0, 150 → 1
        let bright = min(max((centroid - 1000) / 2500, 0), 1)
        let e = loud * 0.45 + fast * 0.3 + bright * 0.25
        if e < 0.38 { return "Calm" }
        if e < 0.62 { return "Upbeat" }
        return "Energetic"
    }

    /// Returns (RMS dBFS, BPM, centroid Hz) for 30 s from the middle of the file.
    nonisolated static func analyze(url: URL, duration: Double) -> (Double, Double, Double)? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let sr = file.processingFormat.sampleRate
        let total = file.length
        let want = AVAudioFramePosition(min(30, max(duration, 1)) * sr)
        file.framePosition = max(0, (total - want) / 2)
        guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(want)),
              (try? file.read(into: buf, frameCount: AVAudioFrameCount(want))) != nil,
              let ch = buf.floatChannelData, buf.frameLength > 4096 else { return nil }
        let n = Int(buf.frameLength)
        var mono = [Float](repeating: 0, count: n)
        let chans = Int(buf.format.channelCount)
        var scale = 1 / Float(chans)
        mono.withUnsafeMutableBufferPointer { m in
            for c in 0..<chans { vDSP_vadd(m.baseAddress!, 1, ch[c], 1, m.baseAddress!, 1, vDSP_Length(n)) }
            vDSP_vsmul(m.baseAddress!, 1, &scale, m.baseAddress!, 1, vDSP_Length(n))
        }
        var ms: Float = 0
        vDSP_measqv(mono, 1, &ms, vDSP_Length(n))
        let rms = 10 * log10(Double(max(ms, 1e-10)))

        // spectral flux + centroid on 1024-point frames, hop 512
        let size = 1024, hop = 512, half = size / 2
        let log2n = vDSP_Length(10)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        var window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        var prev = [Float](repeating: 0, count: half)
        var flux: [Float] = []
        var centroidSum = 0.0, centroidCount = 0.0
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var frame = [Float](repeating: 0, count: size)
        var mag = [Float](repeating: 0, count: half)
        var pos = 0
        while pos + size <= n {
            vDSP_vmul(Array(mono[pos..<(pos + size)]), 1, window, 1, &frame, 1, vDSP_Length(size))
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvabs(&split, 1, &mag, 1, vDSP_Length(half))
                }
            }
            var f: Float = 0, wsum = 0.0, msum = 0.0
            for k in 1..<half {
                let d = mag[k] - prev[k]
                if d > 0 { f += d }
                wsum += Double(mag[k]) * Double(k) * sr / Double(size)
                msum += Double(mag[k])
            }
            if msum > 1e-6 { centroidSum += wsum / msum; centroidCount += 1 }
            flux.append(f)
            prev = mag
            pos += hop
        }
        guard flux.count > 200 else { return nil }
        // normalise onset envelope, autocorrelate over 60–180 BPM
        let mean = flux.reduce(0, +) / Float(flux.count)
        let env = flux.map { max($0 - mean, 0) }
        let fps = sr / Double(hop)
        var best = 0.0, bestLag = 0
        let minLag = Int(fps * 60 / 180), maxLag = Int(fps * 60 / 60)
        for lag in minLag...min(maxLag, env.count - 1) {
            var s: Float = 0
            vDSP_dotpr(env, 1, Array(env[lag...]), 1, &s, vDSP_Length(env.count - lag))
            // slight preference for 90–130 BPM to avoid octave errors
            let bpm = 60 * fps / Double(lag)
            let w = 1 - min(abs(bpm - 110) / 220, 0.35)
            let v = Double(s) / Double(env.count - lag) * w
            if v > best { best = v; bestLag = lag }
        }
        let bpm = bestLag > 0 ? 60 * fps / Double(bestLag) : 0
        let centroid = centroidCount > 0 ? centroidSum / centroidCount : 0
        return (rms, bpm, centroid)
    }
}
