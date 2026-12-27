# AudioScribe for Android: architecture

Single-activity Jetpack Compose app. State lives in Kotlin `object` singletons exposing `StateFlow`s that the composables collect. Networking uses plain `HttpURLConnection` on `Dispatchers.IO`; persistence is JSON files and `SharedPreferences` in app storage. There is no server.

## Layout

```
android/
  settings.gradle.kts, build.gradle.kts, gradle.properties, gradlew, gradle/wrapper/
  app/build.gradle.kts                 app module: SDK levels, signing, ABI filter, dependencies
  app/src/main/AndroidManifest.xml     permissions, MainActivity, PlaybackService
  app/src/main/res/                    launcher icon (adaptive), theme
  app/src/main/java/com/audioscribe/app/
    MainActivity.kt   Models.kt   Library.kt   History.kt   Playback.kt   TitleCleaner.kt
    Artwork.kt   Lyrics.kt   Online.kt   SoundFx.kt   Screens.kt   NowPlaying.kt   Components.kt
```

## File-by-file

| File | Responsibility |
|---|---|
| **MainActivity.kt** | Dark black/gray/white Material 3 colour scheme; `Tab` enum (Library, Search, Online, Settings); `MainActivity` initialises `Prefs`, `Dirs`, `Library`, `History`, connects `Playback` on start, keeps the screen on while resumed and saves the position on pause; `AppRoot` requests audio + notification permissions, scans, restores the last song, hosts the scaffold (mini player + bottom bar), screen switching, Back handling, and slide-up Now Playing / Sound overlays. |
| **Models.kt** | `Track` (id `ms:<mediaId>`, `dl:<file>` or `ep:<md5(url)>`, URI, metadata, `key` = md5 of artist/title/duration used for caches); `Util` (md5, URL encoding, time format, Arabic detection, normalisation, similarity); `Http` (GET text/bytes with a User-Agent); `Prefs` (SharedPreferences: MyMemory email, translation toggle, wave toggle, favorites, generic keys); `Dirs` (`files/art`, `files/lyrics`, external `Music/AudioScribe`). |
| **Library.kt** | Library state: MediaStore scan (≥ 15 s, skipping the app's own folder), downloads scan with `.index.json` metadata + `MediaMetadataRetriever` tags, favorites, lyrics index for "Lyrics found" and search, `search()`, `albums()`, theme classification by keywords. |
| **TitleCleaner.kt** | Regex clean-up of video-style titles and "Artist - Title" splitting. |
| **History.kt** | `history.json`: per-song last-played time and saved position, and the last song. `touch`, `savePosition`, `finished`, `resumePosition` (> 10 s and > 10 s before end), `recent`, `clear`; keeps at most ~600 entries. |
| **Playback.kt** | `Playback` object: one `ExoPlayer` (media audio attributes, audio focus, pause on noisy, 15 s / 30 s seek increments), listener that syncs `current`/`isPlaying`/`shuffle`/`repeatOne`/`duration`, clears resume points on completion, applies resume on queue transitions, attaches `SoundFx` to the audio session; saves position every 4 s; `restore`, `play` (builds `MediaItem`s with artwork URIs, fetches art then refreshes metadata), transport helpers. `PlaybackService` is a Media3 `MediaSessionService` providing the notification, lock-screen controls and background playback. |
| **Artwork.kt** | Cover pipeline with a 3-permit semaphore: embedded → saved art URL → iTunes → Deezer (strict thresholds) → generated PNG; cached as `files/art/<key>.jpg` / `gen_<key>.png`. `singerPhoto()` from Deezer artist search. |
| **Lyrics.kt** | `Lyrics`: LRCLIB multi-search, candidate scoring (direct + Arabic/Latin consonant-skeleton matching with Levenshtein ratio, duration rules), parsers for lyricsfile (word timing), LRC and plain lyrics, cache `files/lyrics/<key>.json` and 3-day miss marker `<key>.none`. `Translator`: ML Kit Language ID + Translate (model download, line-by-line with memo) with MyMemory fallback; cache `files/lyrics/<key>_ar.json`. |
| **Online.kt** | `Podcasts`: iTunes podcast search, RSS parsing with `XmlPullParser` (≤ 100 episodes), `asTrack` for streaming. `Downloader`: refuses YouTube/Spotify, normalises Dropbox/Drive links, follows redirects, rejects HTML, writes `.part` then renames, records metadata, rescans. |
| **SoundFx.kt** | `android.media.audiofx` `Equalizer`, `BassBoost`, `Virtualizer`, `LoudnessEnhancer` on the player's session; settings persisted in `Prefs` and re-applied when the session changes. |
| **Screens.kt** | `HomeScreen`, `AlbumScreen`, `SearchScreen`, `OnlineScreen` (podcasts, episodes, link download, download list), `SettingsScreen`, `RecentScreen`. |
| **NowPlaying.kt** | `NowPlayingScreen` (cover colour via Palette, lyrics/translation state, mic permission prompt, controls), `LyricsPanel` + `KaraokeList` (word highlighting, auto-scroll, tap-to-seek), `SoundWave` (`Visualizer` waveform), `SoundScreen`. |
| **Components.kt** | `Cover` (async artwork with resume bar), `TrackRow`, `SectionTitle`, `MiniPlayer`, `RoundIcon`. |

## Data flow

```
MediaStore ──┐
Downloads dir ┴─► Library.scan ─► Library.tracks (StateFlow) ─► Home / Search / Albums
                                     │
                                     └─► loadLyricsIndex (cached lyrics → "Lyrics found", search)

Tap a track ─► Playback.play ─► ExoPlayer ◄─► PlaybackService (MediaSession: notification, lock screen)
                   │                │
                   │                ├─► audio session id ─► SoundFx (EQ, bass, virtualizer, loudness)
                   │                │                    └► Visualizer ─► SoundWave
                   │                └─► positions ─► History (history.json) ─► resume / recently played
                   └─► Artwork.get ─► embedded → iTunes → Deezer → generated ─► files/art

Open Now Playing ─► Lyrics.find ─► cache? ─► LRCLIB search + scoring ─► files/lyrics/<key>.json
                                                    │
                     tap word ◄── KaraokeList ◄─────┘
Arabic chip ─► Translator ─► ML Kit (Language ID, model download once, translate) ─► <key>_ar.json
                                └─► MyMemory fallback

Online ─► Podcasts.search (iTunes) ─► RSS ─► stream (Playback) or Downloader ─► Music/AudioScribe ─► Library.scan
```

## On-device storage

| What | Where |
|---|---|
| Covers | `files/art/` |
| Lyrics and translations | `files/lyrics/` |
| History and resume points | `files/history.json` |
| Favorites, recent list, settings, EQ levels, MyMemory email | SharedPreferences `audioscribe` |
| Downloaded audio + `.index.json` | `Android/data/com.audioscribe.app/files/Music/AudioScribe/` |
| ML Kit translation / language models | managed by ML Kit (Google Play services or bundled runtime) |

Uninstalling the app removes all of it.
