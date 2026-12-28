import SwiftUI
import UserNotifications

@main
struct MelodiaApp: App {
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
                .task {
                    OfflineMode.install()
                    UIApplication.shared.isIdleTimerDisabled = true
                    UNUserNotificationCenter.current().delegate = NotificationHandler.shared
                    await library.scan(); player.restoreLast(); LiveActivityManager.shared.start(); CarAutoPlay.shared.start()
                    AlarmManager.shared.start()
                    MoodAnalyzer.shared.analyzeAll()
                }
                .onOpenURL { url in
                    if url.isFileURL {
                        let ext = url.pathExtension.lowercased()
                        if SharePackage.importExtensions.contains(ext) {
                            Task { _ = await SharePackage.importPackage(url) }
                        } else if ext == "pdf" {
                            if let c = PdfAudio.localCopy(url) { SheetRouter.shared.show(.pdf(c)) }
                        } else { library.importFiles([url]) }
                    } else { _ = AppActions.handle(url) }
                }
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
    @ObservedObject private var kids = KidsMode.shared
    @ObservedObject private var router = SheetRouter.shared
    @State private var showNowPlaying = false

    var body: some View {
        Group {
            if kids.enabled {
                KidsHomeView()
            } else {
                tabs
            }
        }
        .overlay(alignment: .bottom) {
            if player.current != nil {
                MiniPlayer().onTapGesture { showNowPlaying = true }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens Now Playing")
                    .padding(.bottom, kids.enabled ? 8 : 49)
            }
        }
        .modifier(RoutedSheets(inNowPlaying: false))
        .modifier(UpdatePrompt())
        .modifier(OfflineSuggestion())
        .sheet(isPresented: $showNowPlaying) { NowPlayingView() }
        .onChange(of: showNowPlaying) { router.nowPlayingOpen = $0 }
        .onChange(of: router.nowPlayingRequested) { if $0 { showNowPlaying = true; router.nowPlayingRequested = false } }
    }

    var tabs: some View {
        TabView(selection: $router.tab) {
            LibraryView().tabItem { Label("Library", systemImage: "square.stack.fill") }.tag(0)
            ThemesView().tabItem { Label("Themes", systemImage: "sparkles.rectangle.stack.fill") }.tag(1)
            OnlineView().tabItem { Label("Online", systemImage: "globe") }.tag(2)
            SearchView().tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(3)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(4)
        }
        .onChange(of: router.freeMusicRequested) { _ in if showNowPlaying { showNowPlaying = false } }
    }
}
