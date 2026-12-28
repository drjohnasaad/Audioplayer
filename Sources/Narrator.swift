import SwiftUI
import AVFoundation

/// Y. Narrator: the English (US) voice, speed and pitch used for every text-to-speech in Melodia
/// (today: PDF to audio). Saved in UserDefaults; Enhanced / Premium voices must be downloaded by the user in
/// iPhone Settings › Accessibility › Spoken Content › Voices › English (US).
enum Narrator {
    static let voiceKey = "pdfVoiceEN"       // shared with the PDF screen (older builds used the same key)
    static let rateKey = "pdfRate"
    static let pitchKey = "narratorPitch"
    static let sample = "Once upon a time, in a quiet little town, a story was waiting to be told. This is how your book will sound."

    static var voiceID: String { UserDefaults.standard.string(forKey: voiceKey) ?? "" }
    /// Default pace: a touch slower than Apple's default, which sounds more natural for long reading.
    static let defaultRate = Double(AVSpeechUtteranceDefaultSpeechRate) * 0.95
    static var rate: Float { Float(UserDefaults.standard.object(forKey: rateKey) as? Double ?? defaultRate) }
    static var pitch: Float { Float(UserDefaults.standard.object(forKey: pitchKey) as? Double ?? 1.0) }

    /// Novelty and legacy voices that sound robotic; listed only under "Show all".
    static let novelty: Set<String> = ["Albert", "Bad News", "Bells", "Boing", "Bubbles", "Cellos", "Good News", "Jester", "Organ",
                                       "Superstar", "Trinoids", "Whisper", "Wobble", "Zarvox", "Fred", "Junior", "Ralph", "Kathy",
                                       "Eddy", "Flo", "Grandma", "Grandpa", "Reed", "Rocko", "Sandy", "Shelley"]
    static func isNovelty(_ v: AVSpeechSynthesisVoice) -> Bool {
        novelty.contains(v.name) || v.identifier.contains("speech.synthesis.voice") || v.identifier.contains("eloquence")
    }
    static func isCompact(_ v: AVSpeechSynthesisVoice) -> Bool { v.quality == .default || v.identifier.contains(".compact.") }

    /// en-US voices: Premium, then Enhanced, then Default; by name inside each group.
    static func usVoices(includeAll: Bool = true) -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" && (includeAll || !isNovelty($0)) }
            .sorted { a, b in
                let qa = PdfAudio.quality(a) - (isNovelty(a) ? 10 : 0), qb = PdfAudio.quality(b) - (isNovelty(b) ? 10 : 0)
                return qa != qb ? qa > qb : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }
    /// Voices shown by default: every Premium/Enhanced voice, plus the best standard voice only when nothing better is installed.
    static func recommendedVoices() -> [AVSpeechSynthesisVoice] {
        let good = usVoices(includeAll: false).filter { !isCompact($0) }
        if !good.isEmpty { return good }
        return Array(usVoices(includeAll: false).prefix(1))
    }
    static var hasNaturalVoice: Bool { usVoices(includeAll: false).contains { PdfAudio.quality($0) >= 2 } }
    static func genderName(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.gender { case .male: return "Male"; case .female: return "Female"; default: return "Voice" }
    }
    /// Best installed en-US voice (never a novelty voice).
    static var bestVoice: AVSpeechSynthesisVoice? { usVoices(includeAll: false).first ?? AVSpeechSynthesisVoice(language: "en-US") }
    /// The chosen voice, or the best installed en-US voice. A saved choice that is a novelty/compact voice while a
    /// Premium/Enhanced one is installed is still honoured (the user picked it), but "Best available" upgrades automatically.
    static var voice: AVSpeechSynthesisVoice? {
        if !voiceID.isEmpty, let v = AVSpeechSynthesisVoice(identifier: voiceID) { return v }
        return bestVoice
    }

    /// One utterance per sentence, natural pace, short pause between sentences.
    static func utterances(_ text: String, voice: AVSpeechSynthesisVoice?, rate: Float = Narrator.rate, pitch: Float = Narrator.pitch) -> [AVSpeechUtterance] {
        PdfAudio.sentences(text).map { s in
            let u = AVSpeechUtterance(string: s)
            u.voice = voice; u.rate = rate; u.pitchMultiplier = pitch
            u.postUtteranceDelay = 0.15
            return u
        }
    }
}

struct NarratorSettingsView: View {
    @AppStorage(Narrator.voiceKey) private var voiceID = ""
    @AppStorage(Narrator.rateKey) private var rate = Narrator.defaultRate
    @AppStorage(Narrator.pitchKey) private var pitch = 1.0
    @State private var synth = AVSpeechSynthesizer()
    @State private var speakingID: String?
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var showAll = false
    @State private var natural = true
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading) {
                    Text("Speed: " + String(format: "%.2f", rate / 0.5) + "×")
                    Slider(value: $rate, in: 0.3...0.62, step: 0.01).accessibilityLabel("Narrator speed")
                }
                VStack(alignment: .leading) {
                    Text("Pitch: " + String(format: "%.2f", pitch))
                    Slider(value: $pitch, in: 0.75...1.4, step: 0.05).accessibilityLabel("Narrator pitch")
                }
                Button { preview(nil) } label: { Label("Preview Chosen Voice", systemImage: "play.circle") }
            } header: { Text("Speed & pitch") }

            if !natural {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Get a natural-sounding voice", systemImage: "sparkles").font(.headline)
                        Text("Only basic voices are installed, which is why reading sounds robotic. Download a free Premium voice: Settings → Accessibility → Spoken Content → Voices → English → United States → Ava, Zoe or Evan (Premium). It appears here afterwards and Melodia picks it automatically.")
                            .font(.footnote)
                        Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
                            Label("Open Settings", systemImage: "gear")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }
            Section {
                row(nil)
                ForEach(voices, id: \.identifier) { v in row(v) }
                Toggle("Show all voices", isOn: $showAll)
            } header: { Text("English (US) voices") } footer: {
                Text("Best quality first: Premium, then Enhanced, then Default. Novelty and compact voices are hidden unless you turn on Show all. More voices: Settings → Accessibility → Spoken Content → Voices → English → United States.")
            }
        }
        .navigationTitle("Narrator Voice")
        .onAppear { reload() }
        .onChange(of: showAll) { _ in reload() }
        .onChange(of: phase) { p in if p == .active { reload() } }   // back from Settings with a new voice
        .onDisappear { synth.stopSpeaking(at: .immediate) }
    }

    func reload() {
        voices = showAll ? Narrator.usVoices(includeAll: true) : Narrator.recommendedVoices()
        natural = Narrator.hasNaturalVoice
        // a saved voice that is no longer installed falls back to "Best available"
        if !voiceID.isEmpty && AVSpeechSynthesisVoice(identifier: voiceID) == nil { voiceID = "" }
    }

    @ViewBuilder func row(_ v: AVSpeechSynthesisVoice?) -> some View {
        let id = v?.identifier ?? ""
        HStack(spacing: 12) {
            Button { voiceID = id } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v?.name ?? "Best available").foregroundStyle(.primary)
                        Text(v.map { "\(Narrator.genderName($0)) · \(PdfAudio.qualityName($0))" } ?? (Narrator.bestVoice.map { "\($0.name), \(PdfAudio.qualityName($0))" } ?? "System default"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if voiceID == id { Image(systemName: "checkmark").foregroundStyle(.white).accessibilityHidden(true) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(voiceID == id ? .isSelected : [])
            Button { preview(v) } label: {
                Image(systemName: speakingID == (v?.identifier ?? "best") ? "stop.circle" : "play.circle").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Preview \(v?.name ?? "best available voice")")
        }
    }

    func preview(_ v: AVSpeechSynthesisVoice?) {
        let key = v?.identifier ?? "best"
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate); if speakingID == key { speakingID = nil; return } }
        speakingID = key
        for u in Narrator.utterances(Narrator.sample, voice: v ?? Narrator.voice, rate: Float(rate), pitch: Float(pitch)) { synth.speak(u) }
    }
}
