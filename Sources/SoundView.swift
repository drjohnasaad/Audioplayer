import SwiftUI

/// Equalizer, volume boost, 3D sound and karaoke controls.
struct SoundView: View {
    @EnvironmentObject var player: Player
    @ObservedObject private var sep = Separator.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let t = player.current {
                    Section {
                        Picker(selection: Binding(get: { player.voiceMode }, set: { player.setVoiceMode($0) })) {
                            ForEach(VoiceMode.allCases) { m in Label(m.title, systemImage: m.icon).tag(m) }
                        } label: { Label("Voice", systemImage: "music.mic") }
                        .pickerStyle(.inline)
                        if sep.isReady(t.id) {
                            Label("AI karaoke ready for this song", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                            Button(role: .destructive) { sep.remove(t.id); player.setVoiceMode(.original) } label: {
                                Label("Delete Separated Tracks", systemImage: "trash")
                            }
                        } else if let p = sep.progress[t.id] {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(sep.status.isEmpty ? "Separating with AI…" : sep.status, systemImage: "brain.head.profile")
                                ProgressView(value: p)
                                Text("Quick karaoke plays until the AI tracks are ready.").font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Button { sep.separate(t.id) } label: {
                                Label("Make AI Karaoke for This Song", systemImage: "wand.and.stars")
                            }
                        }
                        if let e = sep.lastError { Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
                    } header: { Label("Karaoke", systemImage: "music.mic") } footer: {
                        Text("AI karaoke uses Meta's Demucs model on your iPhone to split the voice from the music. It takes a few minutes per song once, then it's saved. Before that, Karaoke uses a quick filter that removes centre-mixed vocals.")
                    }
                }

                Section {
                    Toggle(isOn: $player.eqEnabled) { Label("Equalizer", systemImage: "slider.vertical.3") }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Player.presets, id: \.0) { p in
                                Button { player.bandGains = p.2; player.eqEnabled = true } label: {
                                    VStack(spacing: 4) {
                                        Image(systemName: p.1).font(.title3)
                                            .frame(width: 46, height: 46)
                                            .background(player.bandGains == p.2 ? Color.accentColor : Color.secondary.opacity(0.15), in: Circle())
                                            .foregroundStyle(player.bandGains == p.2 ? .black : .primary)
                                        Text(p.0).font(.caption2).lineLimit(1).frame(width: 70)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    EQBands(gains: $player.bandGains)
                        .frame(height: 210)
                        .opacity(player.eqEnabled ? 1 : 0.4)
                        .disabled(!player.eqEnabled)
                } header: { Label("Equalizer", systemImage: "slider.vertical.3") }

                Section {
                    VStack(alignment: .leading) {
                        HStack {
                            Label("Volume Boost", systemImage: "speaker.plus.fill")
                            Spacer()
                            Text(player.boostDB == 0 ? "Off" : "+\(Int(player.boostDB)) dB").foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $player.boostDB, in: 0...12, step: 1) {
                            Text("Boost")
                        } minimumValueLabel: { Image(systemName: "speaker.fill") } maximumValueLabel: { Image(systemName: "speaker.wave.3.fill") }
                    }
                } header: { Label("Gain", systemImage: "dial.high.fill") } footer: {
                    Text("A built-in limiter keeps loud parts from crackling. Go easy on small speakers.")
                }

                Section {
                    Toggle(isOn: $player.spatial3D) { Label("3D Sound", systemImage: "airpodspro") }
                    if player.spatial3D {
                        VStack(alignment: .leading) {
                            Label("Stage Width", systemImage: "arrow.left.and.right")
                            Slider(value: $player.spatialWidth, in: 0...1)
                        }
                        VStack(alignment: .leading) {
                            Label("Room", systemImage: "building.columns")
                            Slider(value: $player.roomAmount, in: 0...1)
                        }
                    }
                } header: { Label("Space", systemImage: "cube.transparent") } footer: {
                    Text("3D Sound places the music around you with head-related audio. Best with headphones or AirPods.")
                }
            }
            .navigationTitle("Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Label("Done", systemImage: "checkmark") } }
                ToolbarItem(placement: .cancellationAction) {
                    Button { player.bandGains = Array(repeating: 0, count: 10); player.boostDB = 0 } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                }
            }
        }
    }
}

struct EQBands: View {
    @Binding var gains: [Float]
    let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(0..<10, id: \.self) { i in
                VStack(spacing: 4) {
                    Text(String(format: "%+.0f", gains[i])).font(.system(size: 9).monospacedDigit()).foregroundStyle(.secondary)
                    GeometryReader { geo in
                        let h = geo.size.height
                        let y = CGFloat((12 - gains[i]) / 24) * h
                        ZStack(alignment: .top) {
                            Capsule().fill(Color.secondary.opacity(0.2)).frame(width: 4)
                            Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 12, height: 1).offset(y: h / 2)
                            Circle().fill(Color.accentColor).frame(width: 20, height: 20).offset(y: y - 10)
                                .shadow(radius: 2)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                            let v = 12 - Float(g.location.y / h) * 24
                            gains[i] = (max(-12, min(12, v)) * 2).rounded() / 2
                        })
                    }
                    Text(labels[i]).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}
