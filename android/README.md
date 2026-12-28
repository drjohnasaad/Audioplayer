<p align="center"><img src="../docs/images/melodia-icon.png" alt="Melodia icon" width="140"></p>

# Melodia for Android

> **Android 1.3.1** (`Melodia-android.apk`): "Buy me a coffee" tip link and bottom-bar labels that fit narrow phones. 1.3 added Free Music and Radio galleries, Android Auto, in-app updates. The package name `com.audioscribe.app` and the signing key are unchanged, so it installs over 1.1 / 1.2 / 1.2.1 / 1.3 in place.
>
> Join the community on Telegram: **[t.me/melodiaplayer](https://t.me/melodiaplayer)** (news, tips, feedback).

A Spotify-style music and podcast player for Android with **karaoke-style, time-synced lyrics** you can tap to seek, on-device **Arabic translation** of lyrics, automatic album art, theme grouping, podcasts, an equalizer and a volume boost. It is the Android port of the iOS app.

This folder is **`Audioplayer/android`** in the repository [`github.com/drjohnasaad/Melodia`](https://github.com/drjohnasaad/Melodia). The iOS app is at the repository root ([../README.md](../README.md)).

- Kotlin + Jetpack Compose (Material 3), package `com.audioscribe.app`
- **Android 8.0 (API 26) or newer**; targets API 34
- Version 1.3.1 (versionCode 6)
- License: [MIT](LICENSE)

> **Status:** the APK was built on a Linux host and has had **little or no testing on real devices**. Expect rough edges.

## Screenshots

_Screenshots coming soon._ (Add images to `docs/screenshots/` and link them here: Home, Now Playing with lyrics, Sound, Online.)

## Features

| Feature | What it does |
|---|---|
| **Library** | Lists the audio on your phone (MediaStore, tracks of 15 s or longer) plus files downloaded inside the app. Cleans titles like `Artist - Title (Official Video) [id]`. |
| **Home** | Greeting, theme filter chips, six quick tiles, Recently played, Favorites, Songs, Albums, Lyrics found, and All songs. |
| **Themes** | Sorts items into Faith & Worship, Arabic Music, Kids & Family, Talks & Podcasts, Learning, Health & Medicine, Pop & Hits, Rock & Alternative, Hip-Hop & R&B, Chill & Instrumental, Voice Notes, from titles, artists, albums and file paths. |
| **Player** | Media3 ExoPlayer with background playback, notification and lock-screen controls, shuffle, repeat-one, seek bar; −15 s / +30 s buttons for audio longer than 10 minutes. Background colour follows the cover. |
| **Synced lyrics (LRCLIB)** | Karaoke-style lyrics with word highlighting and tap-to-seek, from [LRCLIB](https://lrclib.net). Matches Arabic and Latin spellings of names. Cached per song. |
| **Free Music** (1.3) | Spotify-style gallery: shelves of large square covers from free, legal catalogs (Internet Archive, ccMixter, LibriVox; no keys). Search all three, open an album/book/playlist screen with big header art, stream, and save to your library with a progress ring (percent, tap to cancel, checkmark, Retry). The catalog cover is saved as the song's artwork. |
| **Radio** (1.3) | Radio Browser directory (a server is discovered via `all.api.radio-browser.info`; no hard-coded streams): shelves for Favorites, Featured Egypt, Egypt (Arabic), USA, Quran, News, Coptic/Christian; most played first, broken stations hidden, MP3/AAC/HLS only; genre chips, search, favorites (tap the heart or hold a tile), station logos or a colored initials tile. Plays in the background with notification, lock screen and car controls. |
| **Android Auto** (1.3) | Media app for the car: Recently played, Favorites, Albums & playlists, Songs, Free Music downloads, Radio favorites and Egypt/USA top stations, with artwork, search and "Hey Google, play … on Melodia". See [Android Auto](#android-auto). |
| **Car auto-play** (1.3) | Settings › Car: resume last song, favorites, an album or a radio station when Android Auto starts or a Bluetooth device you mark as your car connects. |
| **Swipe on songs** (1.3) | Swipe right to favorite / unfavorite, left to delete (with Undo; device songs go through Android's own delete confirmation). In Favorites, left only removes the favorite. |
| **Translation** | Tap **Translate** in the player: English and other lyrics → Arabic, Arabic lyrics → English, on the phone with Google ML Kit (free, works offline after a one-time ~30 MB download over any connection). MyMemory web service as a fallback. A Franco-Arabic line (7abibi) under Arabic lyrics, on by default. |
| **Updates** (1.3) | Checks GitHub once a day (and Settings › Check for updates); downloads the new APK with a percentage and opens Android's installer. |
| **Favorites, Recently played, Resume** | Heart songs, browse history, continue where you stopped; the last song is restored (paused) on launch. |
| **Artwork** | Embedded art → iTunes → Deezer (strict match) → a generated cover. A faint singer photo (Deezer) behind the lyrics. |
| **Sound** | Device equalizer (presets + bands), bass boost, 3D surround (virtualizer), volume boost up to +12 dB. |
| **Live sound wave** | Optional faint waveform in the player (uses Android's visualizer, which requires the microphone permission; nothing is recorded). |
| **Podcasts** | Search podcasts, stream episodes or download them for offline listening. |
| **Download from link** | Save direct audio links, Dropbox and Google Drive files into the app's library. |
| **Search** | By title, artist, album, or words in lyrics that have been found. |
| **Keep screen on** | The screen stays awake while the app is in the foreground. |

Full walkthrough: **[docs/FEATURES.md](docs/FEATURES.md)**.

## Install the APK

1. Download `Melodia-android.apk` from the repository's **Releases** page (or `app-release.apk` from your own build) to your phone.
2. Open it from your browser's downloads or a file manager.
3. When Android asks, allow **Install unknown apps** for that app (Settings › Apps › *your browser or file manager* › Install unknown apps), then go back and tap **Install**.
4. If Play Protect warns about an unknown developer, choose **Install anyway** (only if you trust the source).
5. Updating keeps your data only if the new APK is signed with the **same key** as the installed one; otherwise uninstall first.

The APK contains native code for **arm64-v8a and armeabi-v7a only** (phones). It won't install on x86/x86_64 devices or most emulators.

## Permissions

| Permission | Why |
|---|---|
| **Music and audio** (`READ_MEDIA_AUDIO` on Android 13+, `READ_EXTERNAL_STORAGE` on 12 and older) | List and play the audio files on your phone. Asked at first launch. Without it, only in-app downloads and streamed podcasts appear. |
| **Notifications** (Android 13+) | Show the playback notification with controls. Asked at first launch. |
| **Microphone** (`RECORD_AUDIO`) | **Only for the live sound wave** in the player: Android's `Visualizer` API requires it. Melodia never records. Asked once when you first open the player; you can deny it or turn the wave off in Settings. |
| Internet, foreground service (media playback), wake lock, modify audio settings | Lyrics/artwork/podcasts, background playback, and audio effects. Granted automatically. |
| **Install unknown apps** (`REQUEST_INSTALL_PACKAGES`) | Only for in-app updates: Android asks once before Melodia can open the installer for a downloaded update. |
| **Nearby devices** (`BLUETOOTH_CONNECT`, Android 12+) | Only for car auto-play: list paired Bluetooth devices so you can mark your car. Asked only when you tap *Show paired devices*. |

## Android Auto

Melodia is a standard Android Auto media app (Media3 `MediaLibraryService`). Because it is installed from GitHub and not the Play Store, Android Auto hides it until you allow unknown sources once:

1. On the phone open Android Auto settings (Settings › Connected devices › Android Auto, or the Android Auto app).
2. Scroll down and tap **Version** about 10 times, then confirm, to turn on developer settings.
3. Tap **⋮** (top right) › **Developer settings** › turn on **Unknown sources**.
4. Back in Android Auto settings › **Customize launcher**, make sure Melodia is ticked.

The same steps are in the app under Settings › Car. Android Auto support has not been tested in a car or on the Desktop Head Unit.

## Requirements

- Android 8.0 (API 26) or newer, ARM phone (arm64-v8a or armeabi-v7a).
- Internet for lyrics, artwork, podcasts and the one-time translation model download.

## Known limitations

- **Untested build.** Built on Linux and not tested on real devices.
- **No AI transcription yet.** Unlike iOS, the Android app does not transcribe speech; captions come only from LRCLIB lyrics.
- **No AI karaoke / vocal removal yet.**
- **No YouTube or Spotify tabs**, and YouTube/Spotify links are refused by the downloader (their terms and DRM).
- **No home-screen widget.**
- **APK limited to arm64-v8a and armeabi-v7a** to keep ML Kit's native libraries small.
- **Audio effects depend on the device.** Equalizer bands and presets come from Android's built-in effects and vary by phone; some devices lack them.
- **MyMemory fallback limits**: about 5,000 characters/day anonymously, more with an email in Settings. The fallback always assumes English source text.
- Themes use metadata only (no transcript).
- Settings › About still shows "1.0".

## Building

Open this folder in Android Studio, or run `./gradlew assembleRelease`. Details, including signing and aarch64 Linux hosts: **[docs/BUILDING.md](docs/BUILDING.md)**.

### Signing (short version)

Release builds are signed with **your own keystore**, which is never committed:

1. Create a keystore, for example:
   ```sh
   keytool -genkeypair -v -keystore my-release.jks -alias melodia -keyalg RSA -keysize 2048 -validity 10000
   ```
2. Create `keystore.properties` in this folder (next to `settings.gradle.kts`):
   ```properties
   storeFile=my-release.jks
   storePassword=<your store password>
   keyAlias=melodia
   keyPassword=<your key password>
   ```
   `storeFile` is resolved relative to this folder.
3. `./gradlew assembleRelease` → `app/build/outputs/apk/release/app-release.apk`.

Both `*.jks` and `keystore.properties` are git-ignored. **Without `keystore.properties`, the release build falls back to the debug key**, which is fine for trying the app but not for publishing updates.

## Documentation

- [docs/FEATURES.md](docs/FEATURES.md): every feature and how to use it
- [docs/BUILDING.md](docs/BUILDING.md): build, sign, aarch64 notes
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): file-by-file map and data flow
- [docs/PRIVACY.md](docs/PRIVACY.md): what leaves the device
- [THIRD_PARTY.md](THIRD_PARTY.md): licenses and credits
- [CHANGELOG.md](CHANGELOG.md): version history

## Disclaimer

Melodia is provided **as is, without warranty** of any kind (see [LICENSE](LICENSE)). It is an unofficial project and is **not affiliated with or endorsed by** Apple, Google, Spotify, YouTube, Shazam, Genius, Deezer, LRCLIB or MyMemory. Lyrics, artwork and translations come from third-party services and belong to their respective owners. Use it for personal listening with audio you own or have the rights to. The app does **not** download or rip YouTube or Spotify content. Translations and automatically generated transcripts may be inaccurate. Full text: [DISCLAIMER.md](../DISCLAIMER.md) at the repository root.

## License

MIT © 2026 John Asaad. Third-party components keep their own licenses; see [THIRD_PARTY.md](THIRD_PARTY.md).
