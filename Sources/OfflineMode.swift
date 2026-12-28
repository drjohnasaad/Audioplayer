import SwiftUI
import UIKit

// MARK: - Offline mode (battery saver)
//
// When on, Melodia makes no network calls: a URL protocol registered for the whole app fails every http(s) request made
// through URLSession.shared (lyrics, artwork, radio, podcasts, Free Music, update check, MyMemory, Genius), speech
// recognition stays on the device, the Online tab shows a banner instead of loading, visualizers stop, and lookups that
// would mark a track "no artwork/lyrics found" are skipped, so nothing is lost when Offline mode is turned off again.

@MainActor
final class OfflineMode: ObservableObject {
    static let shared = OfflineMode()
    private static let key = "offlineMode"
    /// Read from any thread (the URL protocol asks off the main thread).
    nonisolated static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: key) {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.key)
            if !enabled {
                // Back online: catch up on what was skipped.
                Artwork.shared.fillMissing()
            }
        }
    }

    static func install() {
        URLProtocol.registerClass(OfflineBlocker.self)
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    /// One-time suggestion when the battery is under 20% and not charging.
    @Published var suggest = false
    func checkBattery() {
        let d = UIDevice.current
        guard !enabled, !UserDefaults.standard.bool(forKey: "offlineSuggested"), d.batteryLevel >= 0, d.batteryLevel < 0.2,
              d.batteryState == .unplugged else { return }
        UserDefaults.standard.set(true, forKey: "offlineSuggested")
        suggest = true
    }
}

final class OfflineBlocker: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        guard OfflineMode.isOn, let s = request.url?.scheme?.lowercased() else { return false }
        return s == "http" || s == "https"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

/// Small "Offline" pill: shows the state and turns it off or on.
struct OfflineQuickToggle: View {
    @ObservedObject private var offline = OfflineMode.shared
    var body: some View {
        Button { withAnimation { offline.enabled.toggle() } } label: {
            Label(offline.enabled ? "Offline" : "Online", systemImage: offline.enabled ? "airplane" : "wifi")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(offline.enabled ? Color.black : Color.white)
                .background(Capsule().fill(offline.enabled ? Color.white : Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Offline mode")
        .accessibilityValue(offline.enabled ? "On" : "Off")
    }
}

/// Shown instead of online content while Offline mode is on.
struct OfflineBanner: View {
    @ObservedObject private var offline = OfflineMode.shared
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "airplane").font(.system(size: 40, weight: .semibold))
            Text("Offline mode is on").font(.title3.bold())
            Text("Melodia isn't using the internet to save battery. Your Library and Downloads still play.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Go Online") { withAnimation { offline.enabled = false } }
                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct OfflineSettingsSection: View {
    @ObservedObject private var offline = OfflineMode.shared
    @AppStorage("showIslamicContent") private var showIslamic = false
    var body: some View {
        Section {
            Toggle(isOn: $showIslamic) { Label("Show Islamic content", systemImage: "eye") }
        } header: { Text("Content") } footer: {
            Text("Off: Quran and Islamic stations and items are hidden from Radio, Featured Egypt, Free Music and search. Changes apply the next time a list loads.")
        }
        Section {
            Toggle(isOn: $offline.enabled) { Label("Offline Mode (battery saver)", systemImage: "airplane") }
        } footer: {
            Text("No internet at all: no lyrics, artwork, radio, podcasts, Free Music or update checks, and speech is recognised on the iPhone. Only your Library and Downloads show. Visualizers stop to save battery. Saved lyrics still show.")
        }
    }
}

/// Asks once when the battery is low.
struct OfflineSuggestion: ViewModifier {
    @ObservedObject private var offline = OfflineMode.shared
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        content
            .onAppear { offline.checkBattery() }
            .onChange(of: phase) { if $0 == .active { offline.checkBattery() } }
            .alert("Battery is low", isPresented: $offline.suggest) {
                Button("Turn On Offline Mode") { offline.enabled = true }
                Button("Not Now", role: .cancel) {}
            } message: { Text("Offline mode stops all internet use and visualizers so your battery lasts longer. You can turn it off in Library or Settings.") }
    }
}
