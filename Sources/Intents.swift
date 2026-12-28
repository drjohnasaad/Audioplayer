import Foundation
import AppIntents
import UserNotifications
import UIKit
import SwiftUI

/// I. Siri & Shortcuts. The App Intents below are compiled into the app; URL actions
/// (melodia://… or audioscribe://…, e.g. melodia://play-favorites, melodia://sleep?minutes=30, melodia://play?q=…)
/// do the same work and can be used from the Shortcuts "Open URL" action. See docs/SHORTCUTS.md.
@MainActor
enum AppActions {
    static let schemes: Set<String> = ["audioscribe", "melodia"]

    static func handle(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return false }
        let host = url.host ?? ""
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ names: String...) -> String? { items.first { names.contains($0.name) }?.value }
        switch host {
        case "play-favorites": playFavorites()
        case "car": CarAutoPlay.shared.playChosen()
        case "sleep":
            if let m = q("minutes", "m").flatMap(Int.init), m > 0 { startSleepTimer(minutes: m) }
            else if q("mode") == "end" { startSleepTimer(minutes: -1) }
            else { startSleep() }
        case "sleep-off": SleepTimer.shared.cancel()
        case "play": if let s = q("q", "song") { _ = playSong(named: s) } else { resume() }
        case "playlist": if let n = q("name", "q") { _ = playPlaylist(named: n) }
        case "mood": if let m = q("mood", "q") { playMood(m) }
        case "pause": Player.shared.pause()
        case "toggle": Player.shared.toggle()
        case "next": Player.shared.next()
        case "previous", "prev": Player.shared.previous()
        case "shuffle": shuffleAll()
        case "speed": if let r = q("rate", "x").flatMap(Double.init) { Player.shared.setRate(Float(r)) }
        case "translate": _ = translateCurrent()
        case "voice-note": startVoiceNote()
        case "free-music": openFreeMusic()
        case "pdf": SheetRouter.shared.show(.pdf(nil))
        case "sing": openNowPlaying(); SheetRouter.shared.show(.sing)
        case "learn": openNowPlaying(); SheetRouter.shared.show(.learn)
        case "now-playing": openNowPlaying()
        default: return false
        }
        return true
    }

    static var pool: [Track] { KidsMode.shared.enabled ? Library.shared.tracks.filter { $0.kidsOK == true } : Library.shared.tracks }

    static func resume() {
        if Player.shared.current == nil { if !playFavorites() { shuffleAll() } } else { Player.shared.resume() }
    }

    @discardableResult static func playFavorites() -> Bool {
        let favs = Library.shared.favorites
        guard let f = favs.randomElement() else { return false }
        Player.shared.shuffle = true
        Player.shared.play(f, in: favs)
        return true
    }

    static func shuffleAll() {
        let all = pool
        guard let f = all.randomElement() else { return }
        Player.shared.shuffle = true
        Player.shared.play(f, in: all)
    }

    static func startSleep() {
        if Player.shared.current == nil { resume() } else if !Player.shared.isPlaying { Player.shared.resume() }
        SleepTimer.shared.set(.whenAsleep)
    }

    /// minutes > 0: stop after that many minutes; -1: stop at the end of the song.
    static func startSleepTimer(minutes: Int) {
        if Player.shared.current == nil { resume() } else if !Player.shared.isPlaying { Player.shared.resume() }
        SleepTimer.shared.set(minutes < 0 ? .endOfSong : .minutes(minutes))
    }

    @discardableResult static func playSong(named name: String) -> String? {
        let q = name.lowercased().trimmingCharacters(in: .whitespaces)
        let all = pool
        let scored = all.map { t -> (Track, Double) in
            let title = Artwork.similarity(q, t.title)
            let both = Artwork.similarity(q, t.title + " " + t.artist)
            let contains = t.title.lowercased().contains(q) ? 0.3 : 0
            return (t, max(title, both) + contains)
        }.max { $0.1 < $1.1 }
        guard let (t, s) = scored, s >= 0.4 else { return nil }
        Player.shared.play(t, in: all)
        return t.title
    }

    static func playlistTracks(_ name: String) -> [Track]? {
        let l = Library.shared
        switch name.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "") {
        case "favorites", "favourites", "fav": return l.favorites
        case "mostplayed", "most": return l.mostPlayed
        case "recentlyadded", "new": return l.recentlyAdded
        case "notplayedin30days", "notplayedlately", "old": return l.notPlayedLately
        case "recentlyplayed", "recent": return l.recentlyPlayed
        case "voicenotes": return l.tracks.filter { $0.theme == "Voice Notes" || $0.location.contains("/Voice Notes/") }
        case "pdfaudiobooks", "audiobooks", "pdf": return l.tracks.filter { $0.theme == "PDF Audiobooks" }
        case "all", "songs", "library": return l.tracks
        default:
            if let m = MoodAnalyzer.moods.first(where: { name.lowercased().hasPrefix($0.lowercased()) }) { return l.tracks(mood: m) }
            if let th = l.themes.first(where: { $0.lowercased() == name.lowercased() }) { return l.tracks(inTheme: th) }
            return nil
        }
    }

    @discardableResult static func playPlaylist(named name: String, shuffle: Bool = true) -> Bool {
        var list = playlistTracks(name) ?? []
        if KidsMode.shared.enabled { list = list.filter { $0.kidsOK == true } }
        guard let f = shuffle ? list.randomElement() : list.first else { return false }
        Player.shared.shuffle = shuffle
        Player.shared.play(f, in: list)
        return true
    }

    static func playMood(_ mood: String) {
        let list = Library.shared.tracks.filter { $0.mood?.lowercased() == mood.lowercased() }
        guard let f = list.randomElement() else { return }
        Player.shared.shuffle = true
        Player.shared.play(f, in: list)
    }

    /// Translates the lyrics of what's playing (Arabic songs to English, others to Arabic) and shows them.
    @discardableResult static func translateCurrent() -> Bool {
        guard let t = Player.shared.current, !t.transcript.isEmpty else { return false }
        if t.isRTL { Translator.shared.translateToEnglish(t.id) } else { Translator.shared.translate(t.id) }
        UserDefaults.standard.set(true, forKey: "showTranslation")
        openNowPlaying()
        return true
    }

    static func startVoiceNote() {
        SheetRouter.shared.show(.voiceNotes)
        if !VoiceRecorder.shared.recording { Task { await VoiceRecorder.shared.start() } }
    }

    static func openFreeMusic() {
        SheetRouter.shared.nowPlayingRequested = false
        SheetRouter.shared.tab = 2
        SheetRouter.shared.freeMusicRequested += 1
    }

    static func openNowPlaying() {
        if Player.shared.current != nil { SheetRouter.shared.nowPlayingRequested = true }
    }
}

// MARK: - App Intents

@available(iOS 16.0, *)
struct PlayIntent: AppIntent {
    static var title: LocalizedStringResource = "Play"
    static var description = IntentDescription("Resumes playback in Melodia (or shuffles your favorites if nothing is loaded).")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { AppActions.resume(); return .result() }
}

@available(iOS 16.0, *)
struct PauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause"
    static var description = IntentDescription("Pauses Melodia.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { Player.shared.pause(); return .result() }
}

@available(iOS 16.0, *)
struct TogglePlayPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause"
    static var description = IntentDescription("Plays if paused, pauses if playing.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult {
        if Player.shared.current == nil { AppActions.resume() } else { Player.shared.toggle() }
        return .result()
    }
}

@available(iOS 16.0, *)
struct NextTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Track"
    static var description = IntentDescription("Skips to the next song in Melodia.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { Player.shared.next(); return .result() }
}

@available(iOS 16.0, *)
struct PreviousTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous Track"
    static var description = IntentDescription("Goes back to the previous song (or the start of this one).")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { Player.shared.previous(); return .result() }
}

@available(iOS 16.0, *)
struct PlayFavoritesIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Favorites"
    static var description = IntentDescription("Shuffles your Melodia favorites.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult {
        AppActions.playFavorites()
        return .result()
    }
}

@available(iOS 16.0, *)
struct ShuffleAllIntent: AppIntent {
    static var title: LocalizedStringResource = "Shuffle All"
    static var description = IntentDescription("Shuffles your whole Melodia library.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { AppActions.shuffleAll(); return .result() }
}

@available(iOS 16.0, *)
struct PlaySongIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Song"
    static var description = IntentDescription("Plays a song from your Melodia library by name.")
    static var openAppWhenRun: Bool = true
    @Parameter(title: "Song") var song: String
    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$song) in Melodia") }
    @MainActor func perform() async throws -> some IntentResult {
        _ = AppActions.playSong(named: song)
        return .result()
    }
}

@available(iOS 16.0, *)
enum SmartPlaylistChoice: String, AppEnum {
    case favorites, mostPlayed, recentlyAdded, notPlayedLately, recentlyPlayed, voiceNotes, pdfAudiobooks, all
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Playlist"
    static var caseDisplayRepresentations: [SmartPlaylistChoice: DisplayRepresentation] = [
        .favorites: "Favorites", .mostPlayed: "Most Played", .recentlyAdded: "Recently Added",
        .notPlayedLately: "Not Played in 30 Days", .recentlyPlayed: "Recently Played", .voiceNotes: "Voice Notes",
        .pdfAudiobooks: "PDF Audiobooks", .all: "All Songs"
    ]
}

@available(iOS 16.0, *)
struct PlayPlaylistIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Playlist"
    static var description = IntentDescription("Plays one of Melodia's smart playlists.")
    static var openAppWhenRun: Bool = true
    @Parameter(title: "Playlist", default: .favorites) var playlist: SmartPlaylistChoice
    @Parameter(title: "Shuffle", default: true) var shuffle: Bool
    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$playlist) in Melodia") { \.$shuffle } }
    @MainActor func perform() async throws -> some IntentResult {
        _ = AppActions.playPlaylist(named: playlist.rawValue, shuffle: shuffle)
        return .result()
    }
}

@available(iOS 16.0, *)
struct PlayMoodIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Mood Mix"
    static var description = IntentDescription("Plays a mood mix: Calm, Upbeat, Energetic or Worship.")
    static var openAppWhenRun: Bool = true
    @Parameter(title: "Mood", default: "Calm") var mood: String
    static var parameterSummary: some ParameterSummary { Summary("Play the \(\.$mood) mix in Melodia") }
    @MainActor func perform() async throws -> some IntentResult { AppActions.playMood(mood); return .result() }
}

@available(iOS 16.0, *)
struct StartSleepModeIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Sleep Mode"
    static var description = IntentDescription("Plays and fades out when you fall asleep (phone still for 15 minutes).")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult {
        AppActions.startSleep()
        return .result()
    }
}

@available(iOS 16.0, *)
struct StartSleepTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Sleep Timer"
    static var description = IntentDescription("Stops playback after a number of minutes, with a gentle fade.")
    static var openAppWhenRun: Bool = true
    @Parameter(title: "Minutes", default: 30, inclusiveRange: (1, 600)) var minutes: Int
    static var parameterSummary: some ParameterSummary { Summary("Sleep timer for \(\.$minutes) minutes") }
    @MainActor func perform() async throws -> some IntentResult { AppActions.startSleepTimer(minutes: minutes); return .result() }
}

@available(iOS 16.0, *)
struct StopSleepTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Off Sleep Timer"
    static var description = IntentDescription("Cancels the sleep timer or sleep mode.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { SleepTimer.shared.cancel(); return .result() }
}

@available(iOS 16.0, *)
struct SetSpeedIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Playback Speed"
    static var description = IntentDescription("Sets the playback speed (0.5× to 2×); pitch is kept.")
    static var openAppWhenRun: Bool = true
    @Parameter(title: "Speed", default: 1.0, inclusiveRange: (0.5, 2.0)) var speed: Double
    static var parameterSummary: some ParameterSummary { Summary("Set speed to \(\.$speed)×") }
    @MainActor func perform() async throws -> some IntentResult { Player.shared.setRate(Float(speed)); return .result() }
}

@available(iOS 16.0, *)
struct TranslateLyricsIntent: AppIntent {
    static var title: LocalizedStringResource = "Translate Current Lyrics"
    static var description = IntentDescription("Translates the lyrics of what's playing (Arabic ⇄ English) and shows them under the lyrics.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { _ = AppActions.translateCurrent(); return .result() }
}

@available(iOS 16.0, *)
struct StartVoiceNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Voice Note"
    static var description = IntentDescription("Opens the Voice Notes studio and starts recording.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { AppActions.startVoiceNote(); return .result() }
}

@available(iOS 16.0, *)
struct OpenFreeMusicIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Free Music"
    static var description = IntentDescription("Opens Free Music (Internet Archive, ccMixter, Radio Browser, LibriVox).")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { AppActions.openFreeMusic(); return .result() }
}

@available(iOS 16.0, *)
struct MakeAudioFromPDFIntent: AppIntent {
    static var title: LocalizedStringResource = "Make Audio from PDF"
    static var description = IntentDescription("Opens Melodia's PDF reader so you can pick a PDF to turn into an audiobook.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult { SheetRouter.shared.show(.pdf(nil)); return .result() }
}

@available(iOS 16.0, *)
struct StartSingAlongIntent: AppIntent {
    static var title: LocalizedStringResource = "Sing Along"
    static var description = IntentDescription("Opens Sing Along for the song that's playing.")
    static var openAppWhenRun: Bool = true
    @MainActor func perform() async throws -> some IntentResult {
        AppActions.openNowPlaying(); SheetRouter.shared.show(.sing); return .result()
    }
}

/// iOS allows at most 10 App Shortcuts with Siri phrases; every intent above is still available as an action
/// in the Shortcuts app.
@available(iOS 16.0, *)
struct MelodiaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TogglePlayPauseIntent(), phrases: ["Play or pause \(.applicationName)", "Pause \(.applicationName)"])
        AppShortcut(intent: NextTrackIntent(), phrases: ["Next song in \(.applicationName)", "Skip in \(.applicationName)"])
        AppShortcut(intent: PlayFavoritesIntent(), phrases: ["Play favorites in \(.applicationName)", "Play my \(.applicationName) favorites"])
        AppShortcut(intent: PlayPlaylistIntent(), phrases: ["Play a playlist in \(.applicationName)", "Play \(\.$playlist) in \(.applicationName)"])
        AppShortcut(intent: StartSleepModeIntent(), phrases: ["Start sleep mode in \(.applicationName)", "\(.applicationName) sleep mode"])
        AppShortcut(intent: StartSleepTimerIntent(), phrases: ["Start a sleep timer in \(.applicationName)"])
        AppShortcut(intent: TranslateLyricsIntent(), phrases: ["Translate the lyrics in \(.applicationName)"])
        AppShortcut(intent: StartVoiceNoteIntent(), phrases: ["Start a voice note in \(.applicationName)", "Record a voice note in \(.applicationName)"])
        AppShortcut(intent: OpenFreeMusicIntent(), phrases: ["Open free music in \(.applicationName)"])
        AppShortcut(intent: PlaySongIntent(), phrases: ["Play a song in \(.applicationName)"])
    }
}

/// Alarm notification taps and foreground presentation.
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.notification.request.identifier == "alarm" {
            Task { @MainActor in if !Player.shared.isPlaying { AlarmManager.shared.ring() } }
        }
        completionHandler()
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // the app is open: the in-app alarm plays the full song, so just show the banner quietly
        completionHandler([.banner, .list])
    }
}

struct ShortcutsHelpView: View {
    var body: some View {
        List {
            Section {
                ForEach(["“Play or pause Melodia”", "“Next song in Melodia”", "“Play favorites in Melodia”", "“Play a playlist in Melodia”",
                         "“Start sleep mode in Melodia”", "“Start a sleep timer in Melodia”", "“Translate the lyrics in Melodia”",
                         "“Start a voice note in Melodia”", "“Open free music in Melodia”", "“Play a song in Melodia”"], id: \.self) { Text($0) }
            } header: { Text("Siri phrases") } footer: {
                Text("These App Shortcuts are built into the app, and the Shortcuts app also lists more Melodia actions (Previous Track, Shuffle All, Play Mood Mix, Set Playback Speed, Turn Off Sleep Timer, Make Audio from PDF, Sing Along). iOS indexes them after Melodia has been opened at least once; builds made without Xcode may not be indexed at all. The links below always work.")
            }
            Section {
                Group {
                link("melodia://toggle", "Play / pause")
                link("melodia://next", "Next song")
                link("melodia://previous", "Previous song")
                link("melodia://play-favorites", "Shuffle favorites")
                link("melodia://shuffle", "Shuffle everything")
                link("melodia://playlist?name=Most Played", "Play a smart playlist (Favorites, Most Played, Recently Added, Voice Notes, PDF Audiobooks…)")
                link("melodia://play?q=song name", "Play a song by name")
                link("melodia://mood?mood=Calm", "Play a mood mix (Calm, Upbeat, Energetic, Worship)")
                }
                Group {
                link("melodia://sleep", "Sleep mode (fades out when you fall asleep)")
                link("melodia://sleep?minutes=30", "Sleep timer for 30 minutes")
                link("melodia://sleep-off", "Turn off the sleep timer")
                link("melodia://speed?rate=1.25", "Playback speed")
                link("melodia://translate", "Translate the current lyrics")
                link("melodia://voice-note", "Start a voice note")
                link("melodia://free-music", "Open Free Music")
                link("melodia://pdf", "Make audio from a PDF")
                link("melodia://sing", "Sing Along")
                }
            } header: { Text("Shortcuts “Open URL” actions") } footer: {
                Text("In the Shortcuts app: New Shortcut › Add Action › Open URL, paste one of these, then name the shortcut (Siri can run it by that name). Links from older versions of the app still work. Long-press to copy.")
            }
        }
        .navigationTitle("Siri & Shortcuts")
    }
    func link(_ url: String, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(url).font(.callout.monospaced())
            Text(what).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .contextMenu { Button { UIPasteboard.general.string = url.replacingOccurrences(of: " ", with: "%20") } label: { Label("Copy", systemImage: "doc.on.doc") } }
    }
}
