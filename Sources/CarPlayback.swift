import SwiftUI
import AVFoundation
import AppIntents

/// F. Auto-play in the car. Watches audio route changes: when CarPlay audio (`.carAudio`) or a Bluetooth device the
/// user marked as "My car" becomes the output, Melodia starts the chosen source, if the app is running or suspended
/// in the background. iOS never launches an app on car connect by itself, so the "Play in Car" App Intent plus a
/// Shortcuts Personal Automation ("When CarPlay connects → Melodia: Play in Car") covers the case where Melodia isn't running.
/// No CarPlay app UI (that needs Apple's CarPlay audio entitlement); the car shows Melodia in its Now Playing screen.
@MainActor
final class CarAutoPlay: ObservableObject {
    static let shared = CarAutoPlay()

    enum Source: String, CaseIterable, Identifiable {
        case resumeLast, favorites, playlist, radio
        var id: String { rawValue }
        var label: String {
            switch self { case .resumeLast: return "Resume last"; case .favorites: return "Favorites"; case .playlist: return "A playlist"; case .radio: return "A radio station" }
        }
    }
    struct Car: Codable, Hashable, Identifiable { var uid: String; var name: String; var id: String { uid } }

    private static let d = UserDefaults.standard
    @Published var enabled = d.bool(forKey: "carAutoPlay") { didSet { Self.d.set(enabled, forKey: "carAutoPlay") } }
    @Published var sourceRaw = d.string(forKey: "carSource") ?? Source.resumeLast.rawValue { didSet { Self.d.set(sourceRaw, forKey: "carSource") } }
    @Published var playlist = d.string(forKey: "carPlaylist") ?? "Favorites" { didSet { Self.d.set(playlist, forKey: "carPlaylist") } }
    @Published var stationID = d.string(forKey: "carStationID") ?? "" { didSet { Self.d.set(stationID, forKey: "carStationID") } }
    @Published private(set) var cars: [Car] = []
    private var lastTrigger = Date.distantPast
    private var observer: NSObjectProtocol?

    var source: Source { get { Source(rawValue: sourceRaw) ?? .resumeLast } set { sourceRaw = newValue.rawValue } }
    static let playlists = ["Favorites", "Most Played", "Recently Added", "Recently Played", "PDF Audiobooks", "All"]

    init() {
        if let d = UserDefaults.standard.data(forKey: "myCars"), let c = try? JSONDecoder().decode([Car].self, from: d) { cars = c }
    }

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            Task { @MainActor in CarAutoPlay.shared.routeChanged(reason) }
        }
    }

    /// Bluetooth / CarPlay outputs on the current route, for the "Mark as My car" list.
    var currentCarCandidates: [AVAudioSessionPortDescription] {
        AVAudioSession.sharedInstance().currentRoute.outputs.filter { [.carAudio, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
    }

    func isCarRoute() -> Bool {
        AVAudioSession.sharedInstance().currentRoute.outputs.contains { o in
            o.portType == .carAudio || ([.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains(o.portType) && cars.contains { $0.uid == o.uid })
        }
    }

    func markCar(_ p: AVAudioSessionPortDescription) {
        guard !cars.contains(where: { $0.uid == p.uid }) else { return }
        cars.append(Car(uid: p.uid, name: p.portName)); persist()
    }
    func removeCar(_ c: Car) { cars.removeAll { $0 == c }; persist() }
    private func persist() { if let d = try? JSONEncoder().encode(cars) { UserDefaults.standard.set(d, forKey: "myCars") } }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        guard enabled, reason == .newDeviceAvailable || reason == .override || reason == .categoryChange || reason == .routeConfigurationChange else { return }
        guard isCarRoute(), !Player.shared.isPlaying, Date().timeIntervalSince(lastTrigger) > 20 else { return }
        lastTrigger = Date()
        // give the car's head unit a moment to finish connecting
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if !Player.shared.isPlaying { self.playChosen() }
        }
    }

    /// Starts whatever the user picked. Also used by the "Play in Car" intent.
    @discardableResult func playChosen() -> Bool {
        switch source {
        case .resumeLast:
            if Player.shared.current == nil { Player.shared.restoreLast() }
            if Player.shared.current == nil { return AppActions.playFavorites() }
            Player.shared.resume(); return true
        case .favorites:
            if AppActions.playFavorites() { return true }
            AppActions.shuffleAll(); return Player.shared.current != nil
        case .playlist:
            return AppActions.playPlaylist(named: playlist, shuffle: true)
        case .radio:
            guard let st = RadioFavorites.shared.stations.first(where: { $0.id == stationID }) ?? RadioFavorites.shared.stations.first else { return false }
            Player.shared.playStream([st], startAt: 0); FreeMusic.countClick(st); return true
        }
    }
}

@available(iOS 16.0, *)
struct PlayInCarIntent: AudioStartingIntent {
    static var title: LocalizedStringResource = "Play in Car"
    static var description = IntentDescription("Starts what you chose in Melodia › Settings › Auto-play in the Car (resume last, favorites, a playlist or a radio station). Use it in a Shortcuts automation: When CarPlay connects → Play in Car.")
    static var openAppWhenRun: Bool = false
    @MainActor func perform() async throws -> some IntentResult {
        if Library.shared.tracks.isEmpty { await Library.shared.scan() }
        _ = CarAutoPlay.shared.playChosen()
        return .result()
    }
}

struct CarSettingsView: View {
    @ObservedObject private var car = CarAutoPlay.shared
    @ObservedObject private var radio = RadioFavorites.shared
    @State private var showHelp = false
    @State private var candidates: [AVAudioSessionPortDescription] = []

    var body: some View {
        List {
            Section {
                Toggle("Auto-play in the car", isOn: $car.enabled)
                Picker("Play", selection: $car.sourceRaw) { ForEach(CarAutoPlay.Source.allCases) { Text($0.label).tag($0.rawValue) } }
                if car.source == .playlist {
                    Picker("Playlist", selection: $car.playlist) { ForEach(CarAutoPlay.playlists, id: \.self) { Text($0).tag($0) } }
                }
                if car.source == .radio {
                    if radio.stations.isEmpty { Text("Add a station to your radio favorites first (Free Music › Radio, tap the star).").font(.footnote).foregroundStyle(.secondary) }
                    else {
                        Picker("Station", selection: $car.stationID) {
                            ForEach(radio.stations, id: \.id) { Text($0.title).tag($0.id) }
                        }
                    }
                }
            } footer: { Text("Starts when CarPlay audio or a Bluetooth device you mark as your car connects, while Melodia is open or in the background. iOS doesn't let apps launch themselves on connect; for that, add the Shortcuts automation below.") }

            Section {
                ForEach(car.cars) { c in Label(c.name, systemImage: "car.fill") }
                    .onDelete { idx in idx.map { car.cars[$0] }.forEach(car.removeCar) }
                ForEach(candidates.filter { p in !car.cars.contains { $0.uid == p.uid } && p.portType != .carAudio }, id: \.uid) { p in
                    Button { car.markCar(p); candidates = car.currentCarCandidates } label: { Label("Mark \"\(p.portName)\" as My car", systemImage: "plus.circle") }
                }
                if candidates.isEmpty { Text("Connect to your car's Bluetooth, then come back here to mark it.").font(.footnote).foregroundStyle(.secondary) }
            } header: { Text("My car (Bluetooth)") } footer: { Text("CarPlay is detected automatically. Plain Bluetooth car stereos look like headphones to iOS, so mark yours here.") }

            Section {
                Button { showHelp = true } label: { Label("Start automatically when CarPlay connects", systemImage: "questionmark.circle") }
            }
        }
        .navigationTitle("Auto-play in the Car")
        .onAppear { candidates = car.currentCarCandidates }
        .sheet(isPresented: $showHelp) { CarAutomationHelp() }
    }
}

struct CarAutomationHelp: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("1. Open the Shortcuts app › Automation › + (New Automation).")
                    Text("2. Choose CarPlay › Connects (or Bluetooth › your car › Is Connected).")
                    Text("3. Choose Run Immediately (turn off Notify When Run if you like) › Next.")
                    Text("4. Add the action Melodia › Play in Car › Done.")
                } header: { Text("Shortcuts Personal Automation") } footer: {
                    Text("Play in Car uses what you chose on the previous screen. It runs without opening Melodia. Car controls (play, pause, next, previous) and the car's Now Playing screen work through iOS's media controls; Melodia has no full CarPlay app because that needs an Apple entitlement.")
                }
            }
            .navigationTitle("Play when CarPlay connects").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
