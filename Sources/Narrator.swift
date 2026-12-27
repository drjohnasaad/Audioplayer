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
    static var rate: Float { Float(UserDefaults.standard.object(forKey: rateKey) as? Double ?? 0.48) }
    static var pitch: Float { Float(UserDefaults.standard.object(forKey: pitchKey) as? Double ?? 1.0) }

    /// en-US voices, best quality first, then by name.
    static func usVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" }
            .sorted { (PdfAudio.quality($0), $1.name) > (PdfAudio.quality($1), $0.name) }
    }
    static func genderName(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.gender { case .male: return "Male"; case .female: return "Female"; default: return "Voice" }
    }
    /// The chosen voice, or the best installed en-US voice.
    static var voice: AVSpeechSynthesisVoice? {
        if !voiceID.isEmpty, let v = AVSpeechSynthesisVoice(identifier: voiceID) { return v }
        return usVoices().first ?? AVSpeechSynthesisVoice(language: "en-US")
    }
}

struct NarratorSettingsView: View {
    @AppStorage(Narrator.voiceKey) private var voiceID = ""
    @AppStorage(Narrator.rateKey) private var rate = 0.48
    @AppStorage(Narrator.pitchKey) private var pitch = 1.0
    @State private var synth = AVSpeechSynthesizer()
    @State private var speakingID: String?
    @State private var voices: [AVSpeechSynthesisVoice] = []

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

            Section {
                row(nil)
                ForEach(voices, id: \.identifier) { v in row(v) }
            } header: { Text("English (US) voices") } footer: {
                Text("More voices: iPhone Settings → Accessibility → Spoken Content → Voices → English (US). Enhanced and Premium voices sound far more natural, but iOS only lets you download them there; they appear here afterwards.")
            }
        }
        .navigationTitle("Narrator Voice")
        .onAppear { voices = Narrator.usVoices() }
        .onDisappear { synth.stopSpeaking(at: .immediate) }
    }

    @ViewBuilder func row(_ v: AVSpeechSynthesisVoice?) -> some View {
        let id = v?.identifier ?? ""
        HStack(spacing: 12) {
            Button { voiceID = id } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v?.name ?? "Best available").foregroundStyle(.primary)
                        Text(v.map { "\(Narrator.genderName($0)) · \(PdfAudio.qualityName($0))" } ?? (Narrator.usVoices().first.map { "\($0.name), \(PdfAudio.qualityName($0))" } ?? "System default"))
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
        let u = AVSpeechUtterance(string: Narrator.sample)
        u.voice = v ?? Narrator.voice
        u.rate = Float(rate)
        u.pitchMultiplier = Float(pitch)
        speakingID = key
        synth.speak(u)
    }
}
