import SwiftUI

@main
struct AudioScribeApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    @StateObject private var transcriber = Transcriber.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(transcriber)
                .tint(.white)
                .preferredColorScheme(.dark)
                .task { UIApplication.shared.isIdleTimerDisabled = true; await library.scan(); player.restoreLast(); LiveActivityManager.shared.start() }
                .onOpenURL { url in if url.isFileURL { library.importFiles([url]) } }
                .onChange(of: phase) { newPhase in
                    // Screen stays on while the app is in front; the phone sleeps normally once it's in the background.
                    UIApplication.shared.isIdleTimerDisabled = (newPhase == .active)
                    if newPhase != .active { player.savePosition(force: true); library.save() }
                    if newPhase == .active { Task { await library.scan() } }
                }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var player: Player
    @State private var showNowPlaying = false

    var body: some View {
        TabView {
            LibraryView().tabItem { Label("Library", systemImage: "square.stack.fill") }
            ThemesView().tabItem { Label("Themes", systemImage: "sparkles.rectangle.stack.fill") }
            OnlineView().tabItem { Label("Online", systemImage: "globe") }
            SearchView().tabItem { Label("Search", systemImage: "magnifyingglass") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .overlay(alignment: .bottom) {
            if player.current != nil {
                MiniPlayer().onTapGesture { showNowPlaying = true }
                    .padding(.bottom, 49)
            }
        }
        .sheet(isPresented: $showNowPlaying) { NowPlayingView() }
    }
}
