# Changelog (Melodia for Android)

All versions were built on 26–27 December 2026 on a Linux host and have not been tested on real devices. The iOS app's history is in [../CHANGELOG.md](../CHANGELOG.md).


## 1.3.1 (versionCode 6) (Dec 27, 2026)
- **☕ Buy me a coffee**: Settings row under "Join the Melodia Community" and a small coffee chip in the one-time community card; both open the PayPal tip link (ACTION_VIEW, so the PayPal app or the browser handles it). White on dark.
- **Bottom bar**: all six tabs stay visible on 360 dp phones: short labels ("Free", "Radio"), TalkBack still reads "Free Music"; the label size no longer grows with the system font size (min 8.5 sp), so labels don't crowd each other. The tabs were never behind a flag or first-run setting.
- **Radio shelves**: a failing shelf loader now shows an empty shelf instead of being able to end the screen's loading with an exception.
- HTTP User-Agent carries the real version.

## 1.3 (versionCode 5) (Dec 27, 2026)
- **Free Music tab**: Spotify-style gallery (shelves of square cover tiles: Popular on the Archive, Creative Commons moods, Audiobooks, Jazz 78s, Hymns & Worship, Classical, Arabic, Live Concerts), search across Internet Archive, ccMixter and LibriVox, album/book/playlist screen with big header art, Play / Shuffle, per-track save to library. Same catalogs as the iPhone, no API keys.
- **Radio tab**: Radio Browser with server discovery (`all.api.radio-browser.info/json/servers`, falls back to the round-robin name), shelves (Favorites, Featured Egypt, Egypt (Arabic), USA, Quran, News, Coptic/Christian), region + genre chips, search, favorites persisted, station logos (whole and centered) or a colored initials tile, click reporting. Only `lastcheckok=1` and MP3/AAC/HLS streams; zeno.fm token URLs replaced by the station URL. HLS via `media3-exoplayer-hls`. Live streams show LIVE instead of a seek bar, keep no resume point and skip the lyrics lookup.
- **Album art everywhere**: catalog cover URLs (Coil cache in lists, file cache for the player); covers reach the notification, lock screen and Android Auto through a read-only `ArtProvider` (content://). Free Music and radio never borrow a cover from a name search; a placeholder only when the catalog has none. Downloads keep their cover in `Melodia/.covers`.
- **Downloads**: progress ring with percent (Content-Length) or spinner + MB, tap to cancel, checkmark, error with Retry; continues when you leave the screen.
- **Android Auto** (`MediaLibraryService`, `automotive_app_desc.xml`, `com.google.android.gms.car.application`): browse tree, artwork, search, voice play-from-search, playback resumption. **Car auto-play** (Settings › Car). Not tested in a car.
- **Swipe gestures** on song rows (right favorite, left delete with Undo; Favorites list removes the favorite only). New Favorites list (Home › Favorites › See all).
- **Translation**: now both ways (Arabic lyrics → English, others → Arabic), ML Kit model download over any network with a visible status, MyMemory fallback with correct language pairs and HTML-entity decoding, Franco-Arabic line under Arabic lyrics (Settings switch). JVM unit tests make real MyMemory requests.
- **In-app update check** (GitHub latest release, `android: x.y` line in the notes), download with percent, installer via FileProvider; Later / Skip this version.
- **Community**: Settings › Join the Melodia Community (Telegram t.me/melodiaplayer) and a one-time card on Home.
- Bottom bar: Library, Search, Free Music, Radio, Podcasts, Settings.

## 1.2.1 (versionCode 4) (Dec 27, 2026)
- Removed the last visible "AudioScribe" text: the volume-boost note, the theme name, the Gradle project name and the network User-Agent now say Melodia.
- Downloads now go to `Android/data/com.audioscribe.app/files/Music/Melodia`; the old `…/Music/AudioScribe` folder is renamed once on first use, so nothing is lost.
- The package name `com.audioscribe.app` is unchanged so it installs over 1.2 (same signing key).

## 1.2 (versionCode 3) — Melodia (Dec 27, 2026)
- Renamed to **Melodia**: app label and the colorful M-wave launcher icon (legacy mipmaps + adaptive icon on a dark-navy background). The package name `com.audioscribe.app` is unchanged, so it installs over 1.1 when signed with the same key.
- No feature changes.

## 1.1 (versionCode 2)
- **On-device Arabic translation with Google ML Kit**: free, unlimited, works offline after a one-time ~30 MB model download. The source language is detected with ML Kit Language ID; status ("Downloading…", "Translating…") is shown in the player.
- MyMemory kept only as a fallback when ML Kit fails.
- APK limited to `arm64-v8a` and `armeabi-v7a` to keep ML Kit's native libraries small.

## 1.0
_The repository's git history starts at 1.1, so this list is reconstructed and may not split exactly between 1.0 and 1.1._

First Android port of the iOS app (Kotlin, Jetpack Compose, Material 3; Android 8.0+):
- Library from MediaStore plus in-app downloads; title clean-up and "Artist - Title" splitting.
- Spotify-style Home: greeting, theme chips, quick tiles, Recently played, Favorites, Songs, Albums, Lyrics found.
- Media3 ExoPlayer with background playback, notification and lock-screen controls; shuffle, repeat-one, skip buttons for long audio; resume positions and restore of the last song.
- Karaoke-style synced lyrics from LRCLIB with tap-to-seek, Arabic/Latin name matching, plain-lyrics fallback, caching.
- Arabic translation via MyMemory (free daily limit; optional email).
- Artwork: embedded → iTunes → Deezer (strict match) → generated cover; faint Deezer singer photo behind lyrics.
- Sound: device equalizer presets/bands, bass boost, 3D virtualizer, volume boost up to +12 dB; live sound wave.
- Podcasts (search, stream, download) and download from link (direct, Dropbox, Google Drive; refuses YouTube/Spotify).
- Search across titles, artists, albums and found lyrics; keep screen on in the foreground.
- Not included: AI speech transcription, AI karaoke, widgets.
