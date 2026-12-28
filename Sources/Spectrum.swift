import Foundation
import AVFoundation
import Accelerate

/// Live sound levels for the wave over the time bar, read straight from what's playing.
final class Spectrum: ObservableObject {
    static let shared = Spectrum()
    static let bands = 28
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: bands)

    private var smooth = [Float](repeating: 0, count: bands)
    private let n = 1024
    private lazy var setup = vDSP_create_fftsetup(vDSP_Length(log2(Float(n))), FFTRadix(kFFTRadix2))
    private lazy var window: [Float] = { var w = [Float](repeating: 0, count: n); vDSP_hann_window(&w, vDSP_Length(n), Int32(vDSP_HANN_NORM)); return w }()
    private var lastPublish = Date.distantPast

    func attach(to node: AVAudioNode) {
        node.installTap(onBus: 0, bufferSize: AVAudioFrameCount(n), format: nil) { [weak self] buf, _ in
            self?.process(buf)
        }
    }

    private func process(_ buf: AVAudioPCMBuffer) {
        guard !OfflineMode.isOn else { return }   // battery saver: no visualizer work
        guard let ch = buf.floatChannelData, Int(buf.frameLength) >= n, let setup else { return }
        var frame = [Float](repeating: 0, count: n)
        vDSP_vmul(ch[0], 1, window, 1, &frame, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
        var mags = [Float](repeating: 0, count: n / 2)
        re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in
            var sc = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
            frame.withUnsafeBufferPointer { f in
                f.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { vDSP_ctoz($0, 2, &sc, 1, vDSP_Length(n / 2)) }
            }
            vDSP_fft_zrip(setup, &sc, 1, vDSP_Length(log2(Float(n))), FFTDirection(kFFTDirection_Forward))
            vDSP_zvabs(&sc, 1, &mags, 1, vDSP_Length(n / 2))
        } }
        // log-spaced bands from ~40 Hz to ~16 kHz
        var out = [Float](repeating: 0, count: Self.bands)
        let maxBin = Float(n / 2 - 1)
        for b in 0..<Self.bands {
            let lo = Int(pow(maxBin, Float(b) / Float(Self.bands)) + 1)
            let hi = max(lo + 1, Int(pow(maxBin, Float(b + 1) / Float(Self.bands)) + 1))
            var m: Float = 0
            for k in lo..<min(hi, n / 2) { m = max(m, mags[k]) }
            let db = 20 * log10(max(m / Float(n) * 4, 1e-6))
            out[b] = max(0, min(1, (db + 60) / 60))
        }
        for b in 0..<Self.bands { smooth[b] = out[b] > smooth[b] ? out[b] : smooth[b] * 0.82 + out[b] * 0.18 }
        let now = Date()
        guard now.timeIntervalSince(lastPublish) > 1.0 / 30 else { return }
        lastPublish = now
        let snap = smooth
        DispatchQueue.main.async { self.levels = snap }
    }

    func fadeOut() {
        DispatchQueue.main.async { self.levels = Array(repeating: 0, count: Self.bands); self.smooth = Array(repeating: 0, count: Self.bands) }
    }
}
