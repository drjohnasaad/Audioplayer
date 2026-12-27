# AudioScribe (Audioplayer)

An Apple Music / Spotify–style audio player for iPhone that shows **live, word-by-word captions** for the audio you already own: real time-synced lyrics for songs, and on-device speech transcription for everything else (talks, podcasts, lessons, voice notes). It also finds album art, sorts your audio into themes, translates lyrics into Arabic, and has an equalizer, volume boost, 3D sound and AI karaoke.

This repository (`github.com/drjohnasaad/Audioplayer`) holds the **iOS app at the root** and the **Android app in [`android/`](android/)**.

- Language: Swift 5 / SwiftUI, iOS 16.1+
- App version: 2.11 (build 13)
- License: [MIT](LICENSE)

> **Status:** these builds were compiled on Linux and are **largely untested** on real devices. Expect rough edges. See [Known limitations](#known-limitations).

## Screenshots

_Screenshots coming soon._ (Add images to `docs/screenshots/` and link them here: Library, Now Playing with live captions, lyrics sync bar, Sound screen, Online tab.)

## Features

| Feature | What it does |
|---|---|
| **Library & themes** | Scans DRM-free songs in the Music app, everything in Files › On My iPhone › AudioScribe, and any folder you add from Files. Groups items into themes (Faith & Worship, Learning, Arabic Music, Talks & Podcasts, …) from metadata and, once transcribed, from what is said. |
| **Player** | AVAudioEngine playback with mini player, full-screen Now Playing, drag-to-seek scrubber, shuffle, repeat-one, AirPlay, Lock Screen / Control Center controls, background audio. Long audio (> 10 min) gets −15 s / +30 s buttons. |
| **Live word captions** | Words light up as they are sung or spoken. Tap any word to jump to that moment. |
| **Synced lyrics (LRCLIB)** | Songs get real time-synced lyrics from [LRCLIB](https://lrclib.net), including word-level timing when available. Matching works across Arabic and Latin spellings of names. |
| **Song recognition** | If a song's name doesn't match, AudioScribe can identify it by sound (ShazamKit) and, with an optional Genius token, search lines it heard. |
| **Speech transcription** | For non-songs or songs without lyrics: Apple's speech recognizer in parallel 45-second chunks, starting where you are listening. Auto-detects English, Arabic, Spanish, German (plus your phone's language). |
| **Lyrics sync tools** | A timing ruler you can drag while the song plays, per-line "This Line Starts Now" anchors, and **Auto-Sync**, which listens and lines lyrics up with the singing. |
| **Arabic translation** | Translates lyrics/transcripts to Arabic line by line with Google ML Kit on the device (free, offline after a one-time ~30 MB model download); MyMemory web service as a fallback; or "Translate with iPhone" using iOS's own Translate. |
| **Favorites, Recently Played, Resume** | Heart any track, browse recently played, and continue where you stopped. The last song is restored (paused) on launch. |
| **Artwork** | Embedded art → `cover.jpg` beside the file → iTunes / Deezer (strict artist + title match) → a cover drawn on the phone. A faint singer photo (Deezer) sits behind the lyrics. |
| **Sound** | 10-band EQ with 10 presets, volume boost up to +12 dB with a limiter, HRTF 3D sound with stage width and room controls. |
| **Karaoke & AI karaoke** | Instant "Karaoke" and "Vocals Only" filters, plus AI separation with Meta's HTDemucs running on the device through Core ML. |
| **Podcasts & downloads** | Search podcasts (iTunes directory), download episodes for offline listening; they are transcribed like any file. |
| **Download from Link** | Save direct audio links, archive.org, Dropbox and Google Drive files to your library. |
| **YouTube & Spotify tabs** | YouTube's mobile website in an embedded browser; your Spotify playlists and Liked Songs (songs open in the Spotify app). |
| **Search** | Finds songs by title/artist/album **and** by words said or sung inside the audio, then jumps to that moment. |
| **Keep screen on** | The screen stays awake while the app is in the foreground; the phone sleeps normally in the background. |

Full walkthrough: **[docs/FEATURES.md](docs/FEATURES.md)**.

## Install (sideload)

AudioScribe is not on the App Store. Install the IPA yourself:

1. Download `AudioScribe.ipa` from this repository's **Releases** page (or build it, see [docs/BUILDING.md](docs/BUILDING.md)).
2. Sign and install it with one of:
   - **[Sideloadly](https://sideloadly.io)** (Windows/macOS): connect the iPhone, drag the IPA in, sign in with your Apple ID, press Start.
   - **[AltStore](https://altstore.io)** / SideStore: open the IPA from Files with AltStore and install.
   - TrollStore (on supported iOS versions) installs without re-signing.
3. With a free Apple ID the app must be re-signed every 7 days (AltStore can refresh it automatically).
4. If iOS asks, trust the developer profile in **Settings › General › VPN & Device Management**, and on iOS 16+ turn on **Settings › Privacy & Security › Developer Mode**.

## First run: permissions

| Prompt | Why |
|---|---|
| **Media & Apple Music** | To list and play songs saved in the Music app. Without it, only files you import or add from Files appear. |
| **Speech Recognition** | To transcribe audio that has no lyrics. Without it, synced lyrics still work. |

Tips:
- For **offline** Arabic transcription, add Arabic under **Settings › General › Keyboard › Dictation Languages**. With **Fast Mode** on (default) and an internet connection, Apple's server recognizer is used instead and needs no download.
- Drop audio into **Files › On My iPhone › AudioScribe**, or tap **+** in Library to import files, add a folder, or download from a link.

## Requirements

- iPhone (or iPad) on **iOS 16.1 or later**.
- About 80 MB of space for the app (most of it is the bundled AI karaoke model), plus ~30 MB the first time you translate.
- Internet is optional: needed for lyrics, artwork, Fast Mode transcription, translation model download, podcasts and the Online tab.

## Known limitations

- **Untested builds.** Release IPAs are cross-compiled on Linux (see `build-linux.sh`) and ad-hoc signed; they have had little testing on real devices.
- **ShazamKit may not work when sideloaded.** Song recognition by sound needs Apple's ShazamKit service, which can refuse apps that aren't signed with a matching App ID/entitlement. Lyrics by name and by heard words (Genius) still work.
- **No CarPlay app screen.** A CarPlay audio app screen needs a restricted CarPlay entitlement from Apple. Playback still shows in CarPlay's standard Now Playing.
- **YouTube background play is not supported.** The YouTube tab is YouTube's own mobile website; it pauses when the app leaves the foreground (background play is a YouTube Premium feature).
- **No YouTube or Spotify downloading, by design.** There is no yt-dlp or similar. Downloading from YouTube or Spotify would break their terms of service and DRM, so "Download from Link" refuses those links.
- **Spotify needs your own Client ID.** Create an app at [developer.spotify.com](https://developer.spotify.com/dashboard), add the redirect URI `audioscribe://spotify-callback`, tick iOS, and paste the Client ID into the Spotify tab. In development mode, add your Spotify account under the app's **User Management**. Songs play in the Spotify app; Spotify does not let other apps play or caption its audio.
- **Genius token is optional.** It only improves "find lyrics from heard words". Get one at [genius.com/api-clients](https://genius.com/api-clients).
- **MyMemory fallback limits.** If ML Kit fails, translation falls back to the free MyMemory service: about 5,000 characters/day anonymously, about 50,000/day with an email in Settings › Translation. Requests are capped at ~500 characters each.
- **Apple Music streaming / DRM songs** can't be played or transcribed by third-party apps; only songs downloaded as local, DRM-free files appear.
- **Transcription runs while the app is open.**
- **AI karaoke takes minutes per song** and runs on the CPU (the GPU's float16 math overflows in this model).
- **Live Lyrics** roll on the Lock Screen, in the Dynamic Island and in a Home Screen widget (the widget needs an App Group, which some sideloading tools may not register).

## Android version

An Android port (Kotlin / Jetpack Compose, Android 8.0+) lives in **[`android/`](android/)**. See **[android/README.md](android/README.md)** for features, install and build instructions. It has synced lyrics, translation, artwork, podcasts, EQ and more, but no AI transcription or AI karaoke yet.

## Building

Two ways, both described in **[docs/BUILDING.md](docs/BUILDING.md)**:
1. **Xcode** on a Mac, project generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`.
2. **Linux cross-build** with `build-linux.sh` (kabiroberai's Swift toolchain, the iPhoneOS 16.5 SDK and `ldid`).

The Google ML Kit binaries (`Vendor/MLKit/Frameworks`, `Vendor/MLKit/lib`) and the HTDemucs model are **not committed**; BUILDING.md explains how to fetch them.

## Documentation

- [docs/FEATURES.md](docs/FEATURES.md): every feature and how to use it
- [docs/BUILDING.md](docs/BUILDING.md): build with Xcode or on Linux
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): file-by-file map and data flow
- [docs/PRIVACY.md](docs/PRIVACY.md): what leaves the device
- [THIRD_PARTY.md](THIRD_PARTY.md): licenses and credits
- [CHANGELOG.md](CHANGELOG.md): version history
- [DISCLAIMER.md](DISCLAIMER.md)

## Disclaimer

AudioScribe is provided **as is, without warranty** of any kind (see [LICENSE](LICENSE)). It is an unofficial project and is **not affiliated with or endorsed by** Apple, Google, Spotify, YouTube, Shazam, Genius, Deezer, LRCLIB or MyMemory. Lyrics, artwork and translations come from third-party services and belong to their respective owners. Use it for personal listening with audio you own or have the rights to. The app does **not** download or rip YouTube or Spotify content. Translations and automatically generated transcripts may be inaccurate. Full text: [DISCLAIMER.md](DISCLAIMER.md).

## License

MIT © 2026 John Asaad. Third-party components keep their own licenses; see [THIRD_PARTY.md](THIRD_PARTY.md).
