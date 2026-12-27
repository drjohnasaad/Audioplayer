import SwiftUI

/// R. Kids Mode: only items a parent marked "Allow in Kids Mode", big tiles, no Online / Settings / delete.
/// A 4-digit PIN turns it on and off.
@MainActor
final class KidsMode: ObservableObject {
    static let shared = KidsMode()
    @Published private(set) var enabled: Bool = UserDefaults.standard.bool(forKey: "kidsMode")
    var hasPIN: Bool { (UserDefaults.standard.string(forKey: "kidsPIN") ?? "").count == 4 }

    func setPIN(_ pin: String) { UserDefaults.standard.set(pin, forKey: "kidsPIN") }
    func check(_ pin: String) -> Bool { pin == UserDefaults.standard.string(forKey: "kidsPIN") }

    func turnOn() {
        guard hasPIN else { return }
        enabled = true
        UserDefaults.standard.set(true, forKey: "kidsMode")
        if let c = Player.shared.current, Library.shared.track(c.id)?.kidsOK != true { Player.shared.pause() }
    }
    func turnOff(pin: String) -> Bool {
        guard check(pin) else { return false }
        enabled = false
        UserDefaults.standard.set(false, forKey: "kidsMode")
        return true
    }
    func toggleAllowed(_ id: String) {
        Library.shared.update(id) { $0.kidsOK = !($0.kidsOK ?? false) }
        Library.shared.save()
    }
}

struct KidsHomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var kids = KidsMode.shared
    @State private var askPIN = false
    @State private var pin = ""
    @State private var wrong = false

    var items: [Track] { library.tracks.filter { $0.kidsOK == true }.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending } }

    var body: some View {
        NavigationStack {
            ScrollView {
                if items.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "figure.and.child.holdinghands").font(.system(size: 56)).foregroundStyle(.secondary)
                        Text("Nothing here yet").font(.title2.bold())
                        Text("A grown-up can leave Kids Mode and long-press a song, then choose Allow in Kids Mode.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }.padding(40)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible())], spacing: 18) {
                    ForEach(items) { t in
                        Button { player.play(t, in: items) } label: {
                            GeometryReader { geo in
                                VStack(spacing: 8) {
                                    ArtworkView(track: t, size: geo.size.width, corner: 22)
                                        .overlay(alignment: .bottomTrailing) {
                                            if player.current?.id == t.id && player.isPlaying {
                                                Image(systemName: "speaker.wave.2.fill").font(.title2).padding(10)
                                                    .background(.black.opacity(0.55), in: Circle()).padding(8)
                                            }
                                        }
                                    Text(t.title).font(.system(size: 18, weight: .bold, design: .rounded)).lineLimit(2).multilineTextAlignment(.center)
                                }
                            }
                            .aspectRatio(0.78, contentMode: .fit)
                        }
                        .buttonStyle(PressScale())
                    }
                }
                .padding(18)
                Color.clear.frame(height: 100)
            }
            .navigationTitle("Kids")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { pin = ""; askPIN = true } label: { Image(systemName: "lock.fill") }
                }
            }
            .alert("Enter PIN to leave Kids Mode", isPresented: $askPIN) {
                SecureField("4-digit PIN", text: $pin).keyboardType(.numberPad)
                Button("Unlock") { if !kids.turnOff(pin: pin) { wrong = true } }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Wrong PIN", isPresented: $wrong) { Button("OK", role: .cancel) {} }
        }
    }
}

/// Settings row: set the PIN and turn Kids Mode on.
struct KidsModeSettings: View {
    @ObservedObject private var kids = KidsMode.shared
    @EnvironmentObject var library: Library
    @State private var newPIN = ""
    @State private var showSet = false
    var body: some View {
        Section {
            Button { if kids.hasPIN { kids.turnOn() } else { newPIN = ""; showSet = true } } label: {
                Label("Turn On Kids Mode", systemImage: "figure.and.child.holdinghands")
            }
            Button { newPIN = ""; showSet = true } label: { Label(kids.hasPIN ? "Change PIN" : "Set PIN", systemImage: "lock") }
            LabeledContent { Text("\(library.tracks.filter { $0.kidsOK == true }.count)") } label: { Label("Allowed items", systemImage: "checkmark.shield") }
        } header: { Label("Kids Mode", systemImage: "face.smiling") } footer: {
            Text("Shows only items you marked Allow in Kids Mode (long-press any song), with big tiles. Online, Settings and deleting are hidden. Your PIN is needed to leave.")
        }
        .alert("Set a 4-digit PIN", isPresented: $showSet) {
            SecureField("PIN", text: $newPIN).keyboardType(.numberPad)
            Button("Save") {
                let digits = newPIN.filter(\.isNumber)
                if digits.count == 4 { kids.setPIN(digits); kids.turnOn() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Saving turns Kids Mode on.") }
    }
}
