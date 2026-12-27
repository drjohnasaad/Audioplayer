import Foundation
import AVFoundation
import CoreML
import Accelerate
import CryptoKit

/// AI karaoke: Meta's HTDemucs model (MIT licence) running on the iPhone through Core ML.
/// Splits a song into a vocals track and a music track, saved per song, so Karaoke and
/// Vocals Only play the real separated stems.
/// STFT / iSTFT and the model I/O follow the DemucsDemo sample in john-rocky/CoreML-Models.
@MainActor
final class Separator: ObservableObject {
    static let shared = Separator()

    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var status: String = ""
    @Published var lastError: String?
    private var queue: [String] = []
    private var running = false
    private var model: MLModel?

    private static var root: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("stems")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static func folder(_ id: String) -> URL {
        let h = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        return root.appendingPathComponent(String(h))
    }

    func stemURL(_ id: String, vocals: Bool) -> URL? {
        let u = Self.folder(id).appendingPathComponent(vocals ? "vocals.m4a" : "music.m4a")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    func isReady(_ id: String) -> Bool { stemURL(id, vocals: true) != nil && stemURL(id, vocals: false) != nil }

    func remove(_ id: String) { try? FileManager.default.removeItem(at: Self.folder(id)); objectWillChange.send() }

    func separate(_ id: String) {
        guard !isReady(id), progress[id] == nil else { return }
        progress[id] = 0
        queue.append(id)
        Task { await run() }
    }

    private func run() async {
        guard !running else { return }
        running = true
        defer { running = false; status = "" }
        while !queue.isEmpty {
            let id = queue.removeFirst()
            guard let track = Library.shared.track(id), let resolved = Library.shared.resolveURL(for: track) else { progress[id] = nil; continue }
            do {
                status = "Preparing the AI model…"
                let model = try await loadModel()
                let src = try await Player.cachedReadable(resolved.0, id: id)
                resolved.1()
                status = "Separating “\(track.title)”"
                let out = Self.folder(id)
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                try await Task.detached(priority: .userInitiated) {
                    try DemucsDSP.separate(url: src, model: model, outFolder: out) { p in
                        Task { @MainActor in Separator.shared.progress[id] = p }
                    }
                }.value
                progress[id] = nil
                Player.shared.stemsReady(for: id)
                // Clean vocals make much better captions: redo this song's transcript from them.
                if Library.shared.track(id)?.captionSource != "lyrics" {
                    Transcriber.shared.retranscribe(id, language: Library.shared.track(id)?.transcriptLanguage)
                }
            } catch {
                resolved.1()
                progress[id] = nil
                lastError = "Karaoke failed: \(error.localizedDescription)"
            }
        }
    }

    /// The model ships inside the app as an .mlpackage and is compiled on the phone the first time.
    private func loadModel() async throws -> MLModel {
        if let model { return model }
        let compiled = Self.root.appendingPathComponent("Demucs.mlmodelc")
        if !FileManager.default.fileExists(atPath: compiled.path) {
            guard let pkg = Bundle.main.url(forResource: "HTDemucs_SourceSeparation_F32", withExtension: "mlpackage") else {
                throw DemucsDSP.Err.failed("The AI model is missing from the app.")
            }
            let tmp = try await MLModel.compileModel(at: pkg)
            try? FileManager.default.removeItem(at: compiled)
            try FileManager.default.moveItem(at: tmp, to: compiled)
        }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = .cpuOnly          // float32 math; the GPU's float16 overflows in this model
        let m = try MLModel(contentsOf: compiled, configuration: cfg)
        model = m
        return m
    }
}

enum DemucsDSP {
    enum Err: LocalizedError { case failed(String); var errorDescription: String? { if case .failed(let s) = self { return s }; return nil } }

    static let fftSize = 4096
    static let hopSize = 1024
    static let numBins = 2048
    static let numFrames = 336
    static let segmentLength = 343980
    static let sampleRate: Double = 44100
    static let overlap: Double = 0.25
    static let vocalsIndex = 3          // drums, bass, other, vocals

    static let window: [Float] = (0..<fftSize).map { Float(0.5 * (1.0 - cos(2.0 * .pi * Double($0) / Double(fftSize)))) }

    static func separate(url: URL, model: MLModel, outFolder: URL, progress: @escaping (Double) -> Void) throws {
        let (fullL, fullR) = try loadFullAudio(url: url)
        let total = fullL.count
        guard total > 0 else { throw Err.failed("Empty audio.") }
        let stride = Int(Double(segmentLength) * (1.0 - overlap))
        let chunks = max(1, Int(ceil(Double(max(0, total - segmentLength)) / Double(stride))) + 1)
        let weight = buildWeight()
        var accL = [Float](repeating: 0, count: total)
        var accR = [Float](repeating: 0, count: total)
        var wSum = [Float](repeating: 0, count: total)

        for c in 0..<chunks {
            try autoreleasepool {
                let offset = min(c * stride, max(0, total - segmentLength))
                let len = min(segmentLength, total - offset)
                var segL = Array(fullL[offset..<offset + len])
                var segR = Array(fullR[offset..<offset + len])
                if segL.count < segmentLength {
                    segL += [Float](repeating: 0, count: segmentLength - segL.count)
                    segR += [Float](repeating: 0, count: segmentLength - segR.count)
                }
                let v = try vocals(left: segL, right: segR, model: model)
                for i in 0..<len {
                    accL[offset + i] += v.0[i] * weight[i]
                    accR[offset + i] += v.1[i] * weight[i]
                    wSum[offset + i] += weight[i]
                }
            }
            progress(Double(c + 1) / Double(chunks) * 0.95)
        }
        var musL = [Float](repeating: 0, count: total)
        var musR = [Float](repeating: 0, count: total)
        for i in 0..<total {
            if wSum[i] > 1e-8 { accL[i] /= wSum[i]; accR[i] /= wSum[i] }
            musL[i] = fullL[i] - accL[i]
            musR[i] = fullR[i] - accR[i]
        }
        try writeM4A(left: accL, right: accR, to: outFolder.appendingPathComponent("vocals.m4a"))
        try writeM4A(left: musL, right: musR, to: outFolder.appendingPathComponent("music.m4a"))
        progress(1)
    }

    static func loadFullAudio(url: URL) throws -> ([Float], [Float]) {
        let src = try AVAudioFile(forReading: url)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        let outFrames = AVAudioFrameCount(Double(src.length) * sampleRate / src.processingFormat.sampleRate) + 4096
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outFrames) else { throw Err.failed("Out of memory.") }
        if src.processingFormat.sampleRate == sampleRate && src.processingFormat.channelCount == 2 {
            try src.read(into: out)
        } else {
            guard let conv = AVAudioConverter(from: src.processingFormat, to: target),
                  let inBuf = AVAudioPCMBuffer(pcmFormat: src.processingFormat, frameCapacity: AVAudioFrameCount(src.length)) else {
                throw Err.failed("Can't convert this audio.")
            }
            try src.read(into: inBuf)
            if src.processingFormat.channelCount == 1 { conv.channelMap = [0, 0] }
            var given = false
            var error: NSError?
            conv.convert(to: out, error: &error) { _, status in
                if given { status.pointee = .endOfStream; return nil }
                given = true
                status.pointee = .haveData
                return inBuf
            }
            if let error { throw error }
        }
        let n = Int(out.frameLength)
        let l = Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: n))
        let r = Array(UnsafeBufferPointer(start: out.floatChannelData![out.format.channelCount > 1 ? 1 : 0], count: n))
        return (l, r)
    }

    static func writeM4A(left: [Float], right: [Float], to url: URL) throws {
        let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 2, interleaved: false)!
        try? FileManager.default.removeItem(at: url)
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
                                       AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let block = 44100 * 10
        var pos = 0
        while pos < left.count {
            let n = min(block, left.count - pos)
            guard let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n)) else { break }
            b.frameLength = AVAudioFrameCount(n)
            left.withUnsafeBufferPointer { memcpy(b.floatChannelData![0], $0.baseAddress! + pos, n * 4) }
            right.withUnsafeBufferPointer { memcpy(b.floatChannelData![1], $0.baseAddress! + pos, n * 4) }
            try file.write(from: b)
            pos += n
        }
    }

    static func reflectPad(_ s: [Float], left: Int, right: Int) -> [Float] {
        let n = s.count
        var p = [Float](repeating: 0, count: n + left + right)
        for i in 0..<left { p[i] = s[left - i] }
        for i in 0..<n { p[left + i] = s[i] }
        for i in 0..<right { p[left + n + i] = s[n - 2 - i] }
        return p
    }

    static func forwardSTFT(_ signal: [Float]) -> ([Float], [Float], Int) {
        let log2n = vDSP_Length(log2(Float(fftSize)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return ([], [], 0) }
        defer { vDSP_destroy_fftsetup(setup) }
        let half = fftSize / 2
        let frames = max(1, (signal.count - fftSize) / hopSize + 1)
        var re = [Float](repeating: 0, count: numBins * frames)
        var im = [Float](repeating: 0, count: numBins * frames)
        var frame = [Float](repeating: 0, count: fftSize)
        var rp = [Float](repeating: 0, count: half)
        var ip = [Float](repeating: 0, count: half)
        for f in 0..<frames {
            let start = f * hopSize
            let avail = min(fftSize, max(0, signal.count - start))
            vDSP_vclr(&frame, 1, vDSP_Length(fftSize))
            if avail > 0 {
                signal.withUnsafeBufferPointer { b in frame.withUnsafeMutableBufferPointer { d in memcpy(d.baseAddress!, b.baseAddress! + start, avail * 4) } }
            }
            vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftSize))
            frame.withUnsafeBufferPointer { src in
                src.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                    rp.withUnsafeMutableBufferPointer { r in ip.withUnsafeMutableBufferPointer { i in
                        var sc = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                        vDSP_ctoz(cp, 2, &sc, 1, vDSP_Length(half))
                        vDSP_fft_zrip(setup, &sc, 1, log2n, FFTDirection(kFFTDirection_Forward))
                    } }
                }
            }
            re[f] = rp[0] * 0.5
            im[f] = 0
            for k in 1..<numBins {
                let idx = k * frames + f
                re[idx] = rp[k] * 0.5
                im[idx] = ip[k] * 0.5
            }
        }
        return (re, im, frames)
    }

    static func spectralInput(_ l: [Float], _ r: [Float]) -> [Float] {
        let padL = hopSize / 2 * 3
        let padR = padL + numFrames * hopSize - segmentLength
        let size = numBins * numFrames
        var out = [Float](repeating: 0, count: 4 * size)
        for (ch, sig) in [l, r].enumerated() {
            let (re, im, _) = forwardSTFT(reflectPad(sig, left: padL, right: padR))
            out.withUnsafeMutableBufferPointer { d in
                re.withUnsafeBufferPointer { memcpy(d.baseAddress! + (ch * 2) * size, $0.baseAddress!, size * 4) }
                im.withUnsafeBufferPointer { memcpy(d.baseAddress! + (ch * 2 + 1) * size, $0.baseAddress!, size * 4) }
            }
        }
        var scale = Float(1.0 / sqrt(Double(fftSize)))
        vDSP_vsmul(out, 1, &scale, &out, 1, vDSP_Length(out.count))
        return out
    }

    static func inverseSTFT(_ re: [Float], _ im: [Float], outputLength: Int) -> [Float] {
        let log2n = vDSP_Length(log2(Float(fftSize)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }
        let half = fftSize / 2
        let frames = re.count / numBins
        var out = [Float](repeating: 0, count: outputLength)
        var wsum = [Float](repeating: 0, count: outputLength)
        var rp = [Float](repeating: 0, count: half)
        var ip = [Float](repeating: 0, count: half)
        var frame = [Float](repeating: 0, count: fftSize)
        for f in 0..<frames {
            rp[0] = re[f] * 2; ip[0] = 0
            for k in 1..<numBins { let idx = k * frames + f; rp[k] = re[idx] * 2; ip[k] = im[idx] * 2 }
            rp.withUnsafeMutableBufferPointer { r in ip.withUnsafeMutableBufferPointer { i in
                var sc = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zrip(setup, &sc, 1, log2n, FFTDirection(kFFTDirection_Inverse))
                frame.withUnsafeMutableBufferPointer { d in
                    d.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in vDSP_ztoc(&sc, 1, cp, 2, vDSP_Length(half)) }
                }
            } }
            var s: Float = 1.0 / Float(2 * fftSize)
            vDSP_vsmul(frame, 1, &s, &frame, 1, vDSP_Length(fftSize))
            vDSP_vmul(frame, 1, window, 1, &frame, 1, vDSP_Length(fftSize))
            let start = f * hopSize
            for i in 0..<fftSize where start + i < outputLength {
                out[start + i] += frame[i]
                wsum[start + i] += window[i] * window[i]
            }
        }
        for i in 0..<outputLength where wsum[i] > 1e-8 { out[i] /= wsum[i] }
        return out
    }

    static func inverseSpec(_ re: [Float], _ im: [Float]) -> [Float] {
        let total = numFrames + 4
        let specPad = hopSize / 2 * 3
        let centerPad = fftSize / 2
        var pr = [Float](repeating: 0, count: numBins * total)
        var pi = [Float](repeating: 0, count: numBins * total)
        for b in 0..<numBins {
            for f in 0..<numFrames {
                pr[b * total + 2 + f] = re[b * numFrames + f]
                pi[b * total + 2 + f] = im[b * numFrames + f]
            }
        }
        let raw = inverseSTFT(pr, pi, outputLength: (total - 1) * hopSize + fftSize)
        let s = centerPad + specPad
        return Array(raw[s..<s + segmentLength])
    }

    static func channel4D(_ a: MLMultiArray, _ c: Int, h: Int, w: Int) -> [Float] {
        let st = a.strides.map { $0.intValue }
        var out = [Float](repeating: 0, count: h * w)
        if a.dataType == .float32 {
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: a.count)
            for y in 0..<h { for x in 0..<w { out[y * w + x] = p[c * st[1] + y * st[2] + x * st[3]] } }
        } else {
            let p = a.dataPointer.assumingMemoryBound(to: UInt16.self)
            if st[3] == 1 {
                for y in 0..<h {
                    var sb = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: p + c * st[1] + y * st[2]), height: 1, width: vImagePixelCount(w), rowBytes: w * 2)
                    out.withUnsafeMutableBufferPointer { d in
                        var db = vImage_Buffer(data: d.baseAddress! + y * w, height: 1, width: vImagePixelCount(w), rowBytes: w * 4)
                        vImageConvert_Planar16FtoPlanarF(&sb, &db, 0)
                    }
                }
            } else {
                for y in 0..<h { for x in 0..<w { out[y * w + x] = a[[0, c, y, x] as [NSNumber]].floatValue } }
            }
        }
        return out
    }

    static func channel3D(_ a: MLMultiArray, _ c: Int, w: Int) -> [Float] {
        let st = a.strides.map { $0.intValue }
        var out = [Float](repeating: 0, count: w)
        if a.dataType == .float32 {
            let p = a.dataPointer.bindMemory(to: Float.self, capacity: a.count)
            for x in 0..<w { out[x] = p[c * st[1] + x * st[2]] }
        } else {
            let p = a.dataPointer.assumingMemoryBound(to: UInt16.self)
            if st[2] == 1 {
                var sb = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: p + c * st[1]), height: 1, width: vImagePixelCount(w), rowBytes: w * 2)
                out.withUnsafeMutableBufferPointer { d in
                    var db = vImage_Buffer(data: d.baseAddress!, height: 1, width: vImagePixelCount(w), rowBytes: w * 4)
                    vImageConvert_Planar16FtoPlanarF(&sb, &db, 0)
                }
            } else {
                for x in 0..<w { out[x] = a[[0, c, x] as [NSNumber]].floatValue }
            }
        }
        return out
    }

    /// Runs one 7.8-second segment and returns the vocals (left, right).
    static func vocals(left: [Float], right: [Float], model: MLModel) throws -> ([Float], [Float]) {
        let spec = spectralInput(left, right)
        let specArr = try MLMultiArray(shape: [1, 4, NSNumber(value: numBins), NSNumber(value: numFrames)], dataType: .float32)
        let sp = specArr.dataPointer.bindMemory(to: Float.self, capacity: spec.count)
        let ss = specArr.strides.map { $0.intValue }
        for c in 0..<4 { for y in 0..<numBins { for x in 0..<numFrames {
            sp[c * ss[1] + y * ss[2] + x * ss[3]] = spec[c * numBins * numFrames + y * numFrames + x]
        } } }
        let wave = try MLMultiArray(shape: [1, 2, NSNumber(value: segmentLength)], dataType: .float32)
        let wp = wave.dataPointer.bindMemory(to: Float.self, capacity: 2 * segmentLength)
        let ws = wave.strides.map { $0.intValue }
        for x in 0..<segmentLength { wp[x * ws[2]] = left[x]; wp[ws[1] + x * ws[2]] = right[x] }

        let input = try MLDictionaryFeatureProvider(dictionary: ["spectral_magnitude": MLFeatureValue(multiArray: specArr),
                                                                 "audio_waveform": MLFeatureValue(multiArray: wave)])
        let out = try model.prediction(from: input)
        guard let freq = out.featureValue(for: "freq_output")?.multiArrayValue,
              let time = out.featureValue(for: "time_output")?.multiArrayValue else { throw Err.failed("Model gave no output.") }
        let i = vocalsIndex
        var fl = inverseSpec(channel4D(freq, 4 * i, h: numBins, w: numFrames), channel4D(freq, 4 * i + 1, h: numBins, w: numFrames))
        var fr = inverseSpec(channel4D(freq, 4 * i + 2, h: numBins, w: numFrames), channel4D(freq, 4 * i + 3, h: numBins, w: numFrames))
        var scale = Float(sqrt(Double(fftSize)))
        vDSP_vsmul(fl, 1, &scale, &fl, 1, vDSP_Length(fl.count))
        vDSP_vsmul(fr, 1, &scale, &fr, 1, vDSP_Length(fr.count))
        let tl = channel3D(time, 2 * i, w: segmentLength)
        let tr = channel3D(time, 2 * i + 1, w: segmentLength)
        var l = [Float](repeating: 0, count: segmentLength)
        var r = [Float](repeating: 0, count: segmentLength)
        // freq branch can overflow float16 into inf/nan; fall back to the time branch for those samples
        for k in 0..<segmentLength {
            let a = fl[k].isFinite ? fl[k] : 0, b = fr[k].isFinite ? fr[k] : 0
            l[k] = a + tl[k]; r[k] = b + tr[k]
        }
        return (l, r)
    }

    static func buildWeight() -> [Float] {
        let half = segmentLength / 2
        var w = [Float](repeating: 0, count: segmentLength)
        for i in 0..<half { w[i] = Float(i + 1) }
        for i in half..<segmentLength { w[i] = Float(segmentLength - i) }
        let m = w.max() ?? 1
        return w.map { $0 / m }
    }
}
