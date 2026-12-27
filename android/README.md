<p align="center"><img src="../docs/images/melodia-icon.png" alt="Melodia icon" width="140"></p>

# Melodia for Android

> Melodia was called **AudioScribe** before the iPhone app's 3.0 release. Android 1.2 (`Melodia-android.apk`) shows the Melodia name and icon; the package name `com.audioscribe.app` is unchanged so it updates 1.1 in place.

A Spotify-style music and podcast player for Android with **karaoke-style, time-synced lyrics** you can tap to seek, on-device **Arabic translation** of lyrics, automatic album art, theme grouping, podcasts, an equalizer and a volume boost. It is the Android port of the iOS app.

This folder is **`Audioplayer/android`** in the repository [`github.com/drjohnasaad/Melodia`](https://github.com/drjohnasaad/Melodia). The iOS app is at the repository root ([../README.md](../README.md)).

- Kotlin + Jetpack Compose (Material 3), package `com.audioscribe.app`
- **Android 8.0 (API 26) or newer**; targets API 34
- Version 1.2 (versionCode 3)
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
| **Arabic translation** | Translates lyrics to Arabic on the phone with Google ML Kit (free, offline after a one-time ~30 MB download). MyMemory web service as a fallback. |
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
   keytool -genkeypair -v -keystore my-release.jks -alias audioscribe -keyalg RSA -keysize 2048 -validity 10000
   ```
2. Create `keystore.properties` in this folder (next to `settings.gradle.kts`):
   ```properties
   storeFile=my-release.jks
   storePassword=<your store password>
   keyAlias=audioscribe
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
