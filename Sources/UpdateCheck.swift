import SwiftUI

/// Melodia community links.
enum Community {
    static let telegram = URL(string: "https://t.me/melodiaplayer")!
    /// WhatsApp Channel: empty until provided; nothing is shown while empty.
    static let whatsapp = ""
    /// "Buy me a coffee" tip (PayPal QR link). Opens in Safari or the PayPal app.
    static let coffee = URL(string: "https://www.paypal.com/qrcodes/p2pqrc/4RE9FRJ4HG8CC")!
    static let coffeeLine = "Melodia is free. If you enjoy it, a coffee keeps it going."
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
}

/// Dismissible "Join the community" card, shown once per installed version.
struct CommunityCard: View {
    @AppStorage("communityCardSeen") private var seen = ""
    @Environment(\.openURL) private var openURL
    var body: some View {
        if seen != Community.version {
            HStack(spacing: 12) {
                Image(systemName: "paperplane.fill").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Join the Melodia community").font(.subheadline.weight(.semibold))
                    Text("News, tips and feedback on Telegram").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { seen = Community.version } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }
                    .buttonStyle(.borderless).accessibilityLabel("Dismiss")
            }
            .padding(12)
            .contentShape(Rectangle())
            .onTapGesture { seen = Community.version; openURL(Community.telegram) }
            .overlay(alignment: .bottomTrailing) {
                Button { openURL(Community.coffee) } label: {
                    Text("☕ Buy me a coffee").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.borderless).padding(.trailing, 12).padding(.bottom, 8)
                .accessibilityLabel("Buy me a coffee")
                .accessibilityHint(Community.coffeeLine)
            }
            .padding(.bottom, 22)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .padding(.horizontal)
        }
    }
}

/// In-app update check against the public GitHub release (no sign-in). Release notes carry "ios: 3.0.2".
/// A sideloaded app can't install itself, so Update opens the download page.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    struct Release: Identifiable { let version: String; let notes: String; var id: String { version } }
    @Published var available: Release?
    @Published var manualMessage: String?
    static let page = URL(string: "https://drjohnasaad.github.io/Melodia/")!

    static func newer(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }, y = b.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
        for i in 0..<max(x.count, y.count) { let d = (i < x.count ? x[i] : 0) - (i < y.count ? y[i] : 0); if d != 0 { return d > 0 } }
        return false
    }

    func check(manual: Bool = false) {
        let d = UserDefaults.standard
        if !manual, OfflineMode.isOn { return }
        if manual, OfflineMode.isOn { manualMessage = "Offline mode is on. Turn it off to check for updates."; return }
        if !manual, Date().timeIntervalSince1970 - d.double(forKey: "updLast") < 86400 { return }
        Task {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/drjohnasaad/Melodia/releases/latest")!)
            req.timeoutInterval = 12; req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            guard let (data, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                if manual { manualMessage = "Couldn't reach GitHub. Check the connection." }
                return   // silent when offline
            }
            d.set(Date().timeIntervalSince1970, forKey: "updLast")
            let body = o["body"] as? String ?? ""
            let lines = body.components(separatedBy: "\n")
            let v = lines.compactMap { l -> String? in
                let t = l.trimmingCharacters(in: CharacterSet(charactersIn: " `\t\r"))
                guard t.lowercased().hasPrefix("ios:") else { return nil }
                return t.dropFirst(4).trimmingCharacters(in: .whitespaces)
            }.first
            let notes = lines.filter { l in let t = l.trimmingCharacters(in: CharacterSet(charactersIn: " `\t\r")).lowercased(); return !t.hasPrefix("ios:") && !t.hasPrefix("android:") }
                .joined(separator: "\n").replacingOccurrences(of: "#", with: "").replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if let v, Self.newer(v, Community.version), manual || d.string(forKey: "updSkip") != v {
                available = Release(version: v, notes: String(notes.prefix(1500)))
            } else if manual {
                manualMessage = "Melodia \(Community.version) is up to date."
            }
        }
    }
    func skip(_ r: Release) { UserDefaults.standard.set(r.version, forKey: "updSkip"); available = nil }
}

struct UpdatePrompt: ViewModifier {
    @ObservedObject private var up = UpdateChecker.shared
    @Environment(\.openURL) private var openURL
    func body(content: Content) -> some View {
        content
            .onAppear { up.check() }
            .alert("A new Melodia version is available", isPresented: Binding(get: { up.available != nil }, set: { if !$0 { up.available = nil } }), presenting: up.available) { r in
                Button("Update") { up.available = nil; openURL(UpdateChecker.page) }
                Button("Skip this version") { up.skip(r) }
                Button("Later", role: .cancel) { up.available = nil }
            } message: { r in
                Text("Melodia \(r.version) for iPhone (you have \(Community.version)).\n\n\(r.notes)\n\nUpdate opens the download page; install the new .ipa the same way you sideloaded Melodia. Your library stays.")
            }
            .alert(up.manualMessage ?? "", isPresented: Binding(get: { up.manualMessage != nil }, set: { if !$0 { up.manualMessage = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }
}

/// Settings › About & Community.
struct AboutCommunitySection: View {
    @Environment(\.openURL) private var openURL
    var body: some View {
        Section {
            Button { UpdateChecker.shared.check(manual: true) } label: { Label("Check for Updates", systemImage: "arrow.down.app") }
            Button { openURL(Community.telegram) } label: { Label("Join the Melodia Community", systemImage: "paperplane.fill") }
            Button { openURL(Community.coffee) } label: {
                HStack(spacing: 12) {
                    Text("☕").font(.title3).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Buy me a coffee").foregroundStyle(.white)
                        Text(Community.coffeeLine).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel("Buy me a coffee. \(Community.coffeeLine)")
            if !Community.whatsapp.isEmpty, let u = URL(string: Community.whatsapp) {
                Button { openURL(u) } label: { Label("Melodia on WhatsApp", systemImage: "megaphone.fill") }
            }
            LabeledContent { Text(Community.version) } label: { Label("Version", systemImage: "info.circle") }
        } header: { Label("About & Community", systemImage: "person.3.fill") } footer: {
            Text("Melodia checks GitHub for a new version once a day. Telegram: t.me/melodiaplayer. Tips go through PayPal and are optional.")
        }
    }
}
