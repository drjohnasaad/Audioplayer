# Melodia for iOS: architecture

SwiftUI app (iOS 16.1+, Swift 5) built around a few `@MainActor` singletons that publish state to the views. There is no server; everything is stored on the device.

## Repository layout

```
Sources/                 the app target
  App.swift              @main entry, RootView (tab bar + mini player)
  Models.swift           Track, TranscriptSegment, LyricSync, LibrarySnapshot
  Library.swift          scanning, persistence, favorites, recents, sync edits
  Player.swift           AVAudioEngine playback, EQ/boost/3D, voice modes, remote commands
  Transcriber.swift      speech recognition queue, language detection, Auto-Sync
  Lyrics.swift           LRCLIB lookup + parsing, ShazamKit (SongID), Genius
  Translator.swift       Arabic translation: ML Kit on-device, MyMemory fallback
  Artwork.swift          cover pipeline, singer photos, drawn covers, ThemeStyle
  ThemeClassifier.swift  theme sorting and keyword extraction (NaturalLanguage)
  Separator.swift        AI karaoke: HTDemucs via Core ML + STFT/iSTFT (DemucsDSP)
  Spectrum.swift         FFT of the output for the live sound wave
  NowPlaying.swift       MiniPlayer, NowPlayingView, captions, sync bar, translate UI
  Views.swift            Library, Themes, Search, Settings, track rows/menus
  SoundView.swift        EQ, boost, 3D, karaoke controls
  Online.swift           Podcasts, YouTube web view, Spotify client, link downloader
  LiveActivity.swift     Live Activity (rolling lyrics) + widget data writer
  SleepTimer.swift       Sleep mode: timers, end of song, stillness detection, fade-out
  Info.plist             app Info.plist used by Xcode builds
  Assets.xcassets        app icon
Shared/
  ScribeActivity.swift   ActivityAttributes + App Group lyrics snapshot shared by app and widget
Widget/
  ScribeWidget.swift     Live Lyrics home widget + Lock Screen / Dynamic Island UI
Vendor/MLKit/            scripts for vendoring Google ML Kit (binaries not committed)
build-linux.sh           Linux cross-build of the IPA
package.py               Info.plists, icons and model for the Linux-built IPA
project.yml              XcodeGen project spec
.github/workflows/build.yml  CI: unsigned IPA on push to main
```

## File-by-file

### `App.swift`
`MelodiaApp` creates `Library.shared`, `Player.shared` and `Transcriber.shared` as environment objects, forces dark mode, and on launch: keeps the screen awake, scans the library, restores the last track, and starts the Live Lyrics manager. On scene-phase changes it toggles `isIdleTimerDisabled`, saves the playback position and library when leaving the foreground, and rescans when returning. `onOpenURL` imports file URLs opened in the app (the widget's audioscribe:// link just opens it). `RootView` is a 5-tab `TabView` (Library, Themes, Online, Search, Settings) with the `MiniPlayer` overlaid; tapping it presents `NowPlayingView` as a sheet.

### `Models.swift`
- `Track`: one audio item. Identity (`id`: `music-<persistentID>` or `file-<rootKey|docs>-<relative path>`), source (`musicLibrary`/`files`), metadata, location, and everything computed for it: transcript lines and per-word timing (`transcript`, `words`), transcription state/progress (`transcriptState`, `doneChunks`, `transcriptVersion`), language, `captionSource` (`lyrics`/`speech`), `noLyrics`, keywords, theme, artwork file/source/tries, `favorite`, `lastPlayedAt`, `resumeAt`, `syncAnchors` + `lyricsOffset`, `translation` (one Arabic line per transcript line). `isSongLike` = 45 s–15 min and not a talk/voice note.
- `LyricSync`: maps lyric time ↔ audio time from anchor pairs (piecewise linear) plus a global offset.
- `LibrarySnapshot`: what is written to disk (tracks + folder bookmarks).

### `Library.swift`
Owns `tracks`. Persists them as JSON at `Application Support/library.json` (debounced saves every 2 s during live updates). `scan()` gathers Music-library items (`MPMediaQuery`, skipping protected/cloud items), the app's Documents folder and bookmarked folders (reading tags with `AVURLAsset`), cleans titles (`tidyTitle`), splits "Artist - Title", and merges with existing tracks so transcripts, artwork, sync and history survive rescans. New tracks are classified, then `Artwork.fillMissing()` and `Transcriber.enqueueAll()` run. Also: favorites, recently played, albums, themes, `anchorLine`/`nudgeLyrics`/`setLyricsOffset`/`resetSync`, `importFiles`, `addFolder`, and `resolveURL` (handles security-scoped folder access).

### `Player.swift`
- Graph: `StereoReader` → left/right `AVAudioPlayerNode`s → stereo mixer (or `AVAudioEnvironmentNode` for 3D, HRTFHQ + reverb) → 10-band `AVAudioUnitEQ` (gain = boost) → Apple peak limiter → main mixer. `Spectrum` taps the main mixer.
- Reads in 0.5 s blocks, scheduling 4 ahead; a 0.1 s timer updates `time` and saves the position every 5 s.
- `VoiceMode` (original / karaoke / vocals): uses AI stems from `Separator` when present, otherwise `StereoReader`'s mid/side filters.
- `cachedReadable`: Music-library (`ipod-library://`) items are exported once to `Caches/exports/<id>.m4a` so `AVAudioFile` can read them.
- Queue, shuffle, repeat-one, previous/next, ±skip, resume (`resumeAt`), `restoreLast()` (last id in `UserDefaults`), Now Playing info and `MPRemoteCommandCenter` handlers, interruption and route-change handling. EQ gains, boost, 3D and room settings persist in `UserDefaults`. EQ presets are defined here.

### `Transcriber.swift`
Queue-based transcription with `SFSpeechRecognizer`.
- For song-like tracks it first asks `Lyrics.find`; a match ends transcription (`captionSource = "lyrics"`).
- Otherwise: choose language (track setting → global setting → Arabic script in names → sampled scoring across candidate locales), pick a recognizer (server when Fast Mode and online, else on-device), split into 45 s chunks with 2.5 s padding, order them from the playhead, recognise 2 in parallel with retries, and merge words into the track as each chunk finishes (`mergeIntoLines` groups words into lines). Prefers the AI vocals stem when present.
- After speech transcription of a song: `Lyrics.findByHeardWords` (Genius) in the background.
- `lyricsSweep()` retries lyrics for speech-captioned songs once; `enqueueAll()` redoes transcripts from old engine versions.
- `autoSyncOffset` recognises ~40 s around the playhead and finds the dominant time shift between heard words and lyric words.
- Monitors connectivity with `NWPathMonitor`.

### `Lyrics.swift`
- `Lyrics`: builds guesses (via `Artwork.guesses`), queries `lrclib.net/api/search` three ways, scores candidates (title/artist similarity incl. Arabic↔Latin consonant skeletons and Levenshtein ratio, duration agreement, synced bonus), and parses `lyricsfile` (YAML with word timing), LRC, or paces plain lyrics. Returns words + lines + an Arabic flag.
- `SongID`: three ShazamKit signatures from the file, matched with `SHSession` (15 s timeout each).
- `Genius`: `api.genius.com/search` with the user's bearer token.

### `Translator.swift`
Translates a track's lines into Arabic. First Google ML Kit (`MLKitTranslate.Translator`, downloads the needed model once, translates line by line with memoisation, publishing partial results); on failure, MyMemory in ~450-character batches with retries and line-by-line fallback. Results are saved to `Track.translation`. Publishes `working`, `status` and `error` for the UI.

### `Artwork.swift`
Up to 4 concurrent lookups. Order: embedded art (Music library artwork, common/ID3/iTunes metadata) → sibling cover image → iTunes Search + Deezer (strict accept: title ≥ 0.6 and artist ≥ 0.5 token similarity; title-only guesses need ≥ 0.75) → drawn cover. Images are stored as JPEGs in `Application Support/artwork/`. Also average-colour extraction (Core Image) for the Now Playing gradient, Deezer singer photos (`artist-*.jpg`), title cleaning/guessing helpers shared with `Lyrics`, `ArtworkView`, and `ThemeStyle` (theme colours and SF Symbols).

### `ThemeClassifier.swift`
Keyword scoring (English + Arabic seeds) over metadata (×3) and transcript, plus `NLEmbedding` similarity between transcript keywords and theme seeds; fallbacks by words-per-minute. `keywords(from:)` extracts frequent nouns with `NLTagger`.

### `Separator.swift`
AI karaoke queue. Compiles the bundled `HTDemucs_SourceSeparation_F32.mlpackage` once to `Application Support/stems/Demucs.mlmodelc`, runs on the CPU. `DemucsDSP` resamples to 44.1 kHz stereo, processes 343,980-sample segments with 25% overlap and a triangular cross-fade, computes the 4096-point STFT input (vDSP), runs the model (`spectral_magnitude` + `audio_waveform` → `freq_output` + `time_output`), takes the vocals source, inverts the spectrogram branch and adds the time branch. Vocals and music (original − vocals) are written as 256 kbps AAC to `Application Support/stems/<sha256(id)>/vocals.m4a|music.m4a`. Notifies `Player` and triggers re-transcription from the vocals.

### `Spectrum.swift`
1024-point FFT on a tap of the main mixer, 28 log-spaced bands, smoothed and published at ~30 fps for `SoundWave`.

### `NowPlaying.swift`
`MiniPlayer`; `NowPlayingView` (artwork or captions, title/heart/menu, scrubber with sound wave, transport, volume, bottom row, cover-colour gradient); `Scrubber`; `FlowLayout` (wrapping word layout, RTL aware); `TranscriptView` (lines from words, auto-scroll, singer-photo background, state placeholders); `LyricLineView`/`WordView` (highlighting, tap-to-seek, anchor context menu); `TranslateButton`; `LyricsTextSheet` (selectable text for iOS Translate); `SyncBar` (ruler, ±0.1 s, Auto-Sync, reset); AirPlay and system-volume wrappers.

### `Views.swift`
Track row/badge/list/menu, `LibraryView` (home header, links, theme shelves, recently added, import/folder/link/rescan menu), `AlbumsGrid`, `ThemesView`, `SearchView` (metadata + transcript search, seek to line), `SettingsView`, `HomeHeader`.

### `SoundView.swift`
Voice mode picker, AI karaoke status/actions, EQ presets and draggable bands (`EQBands`), boost slider, 3D toggles.

### `Online.swift`
`OnlineView` (segmented Podcasts / YouTube / Spotify). `YouTubeWebStore` (one persistent `WKWebView` on `m.youtube.com`, default website data store). `SpotifyClient` (Authorization Code + PKCE via `ASWebAuthenticationSession`, refresh token in `UserDefaults`, playlists / liked songs via Web API, opens `spotify:` URIs). Podcasts: iTunes search, `RSSParser`, `Downloads` (to `Documents/Podcasts/<show>/`, with `cover.jpg`). `LinkDownloader` (normalises Dropbox/Drive links, rejects YouTube/Spotify, saves to `Documents/Downloads/`).

### `LiveActivity.swift`, `Shared/ScribeActivity.swift`, `Widget/ScribeWidget.swift`
`LiveActivityManager` watches the player and pushes the current and next lyric line (mapped through the song's sync settings) to a Live Activity on the Lock Screen and Dynamic Island, at most when the words change or every ~10 s. It also writes the whole song's timed lines to the App Group (`SharedLyrics`), and the Live Lyrics widget builds a timeline with one entry per line so it rolls on its own. `Settings › Live Lyrics` turns the Live Activity off.

## Data flow

```
          ┌──────────── scan (launch / foreground / refresh) ────────────┐
Music app ─┤ MPMediaQuery                                                │
Documents ─┤ FileManager + AVURLAsset tags ──► Library.tracks ──► library.json
Bookmarks ─┘                                     │    ▲
                                                 │    │ updates (debounced save)
             ┌───────────────────────────────────┼────┴──────────────────────────────┐
             ▼                                   ▼                                   ▼
      Artwork.fillMissing               Transcriber.enqueueAll                 ThemeClassifier
  embedded → cover.jpg →                 song-like? ─► Lyrics.find (LRCLIB)
  iTunes/Deezer → drawn                         │      └─► SongID (ShazamKit) → LRCLIB
  → artwork/*.jpg                               │ no match
                                                ▼
                                     SFSpeechRecognizer chunks (server or on-device)
                                                │
                                                └─► Lyrics.findByHeardWords (Genius → LRCLIB)

User taps a track ─► Player.play ─► Transcriber.prioritize (chunk under playhead first)
                        │
                        ├─ file / exported m4a / AI stem ─► StereoReader ─► AVAudioEngine graph ─► speaker
                        ├─ time ─► TranscriptView (LyricSync maps time ↔ lyric time) ─► tap word ─► Player.seek
                        └─ position ─► Track.resumeAt, lastPlayedAt

Translate ─► Translator: ML Kit (model download once) ─► Track.translation   (fallback: MyMemory)
Make AI Karaoke ─► Separator (HTDemucs, Core ML, CPU) ─► stems/… ─► Player voice modes + re-transcribe
Sync bar / anchors ─► Library (syncAnchors, lyricsOffset) ─► LyricSync
```

## On-device storage

| What | Where |
|---|---|
| Library, transcripts, translations, sync fixes, favorites, history, resume points | `Application Support/library.json` |
| Covers and singer photos | `Application Support/artwork/` |
| AI karaoke stems and compiled model | `Application Support/stems/` |
| Exported Music-library audio | `Caches/exports/` |
| Imported, downloaded and podcast audio | `Documents/` (visible in Files) |
| ML Kit translation models | managed by ML Kit |
| Settings, EQ, Genius token, MyMemory email, Spotify Client ID + refresh token, last track id, downloaded-episode ids | `UserDefaults` |
| YouTube sign-in cookies | WKWebView default website data store |

## Files added in 3.0 (Melodia)

| File | What it holds |
|---|---|
| `PdfAudio.swift` | PDF to audio: PDFKit text + Vision OCR, cleaning, sentence splitting, `AVSpeechSynthesizer.write` into an AAC file with timed captions and chapters; `PdfAudioSheet` / `PdfRouteSheet` UI. |
| `Narrator.swift` | English (US) narrator voice, speed and pitch (UserDefaults) and `NarratorSettingsView`. |
| `VideoMode.swift` | Imported videos: `VideoMode` (AVPlayer for Video mode, AirPlay, end/time observers), `VideoScreen` / `SystemVideoPlayer` (AVPlayerViewController with PiP, detaches in the background), route picker, Photos video picker. Audio only mode uses the normal engine through `Player.cachedReadable`, which exports a video's sound to .m4a when needed. |
| `Intents.swift` | `AppActions` (shared by App Intents and `melodia://` / `audioscribe://` URLs), 19 App Intents, the App Shortcuts provider and the Siri & Shortcuts help screen. |
| `RadioSections.swift` | Curated radio (3.0.1): Egypt (Arabic) / USA sections from Radio Browser (mirrors, playable-codec filter, popularity order), genre chips, Featured Egypt resolved by name at runtime, `RadioFavorites`. |
| `VideosView.swift` | Library › Videos grid (3.0.1): `VideoThumbs` (AVAssetImageGenerator cache), sort, search, delete, play → Now Playing. |
| `CarPlayback.swift` | Auto-play in the car (3.0.1): `CarAutoPlay` (route-change watcher, My-car Bluetooth list, chosen source), `PlayInCarIntent`, settings and automation help. |
| `Features.swift` | Bookmarks, smart playlists, moods, search inside audio, Learn, speed picker and `SheetRouter` (feature sheets, tab switching and Now Playing requests from Shortcuts). |
| `Alarm.swift`, `Cleanup.swift`, `FreeMusic.swift`, `KidsMode.swift`, `Mood.swift`, `SharePackage.swift`, `SingAlong.swift`, `SongInfo.swift`, `TalkTools.swift`, `LyricTools.swift`, `Franco.swift`, `VoiceNotes.swift`, `Zip.swift` | The other 3.0 features (see [FEATURES.md](FEATURES.md)). |
