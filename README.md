<p align="center"><img src="docs/images/melodia-icon.png" alt="Melodia icon" width="160"></p>

# Melodia

**Melodia** is an Apple Music / Spotify–style audio player for iPhone that shows **live, word-by-word captions** for the audio you already own: real time-synced lyrics for songs, and on-device speech transcription for everything else (talks, podcasts, lessons, voice notes). It finds album art, sorts your audio into themes, translates lyrics (Arabic ⇄ English), streams free and legal music, turns PDFs into audiobooks, and has an equalizer, volume boost, 3D sound and AI karaoke.

This repository (`github.com/drjohnasaad/Melodia`, formerly `Audioplayer`) holds the **iOS app at the root** and the **Android app in [`android/`](android/)**.

- Language: Swift 5 / SwiftUI, iOS 16.1+
- App version: **3.0.3 (build 18)** · Android **1.3.1**
- Bundle ID (kept from the app's first versions so existing installs update in place): `com.johnsaad.audioscribe`, widget `com.johnsaad.audioscribe.widget`, App Group `group.com.johnsaad.audioscribe`; URL schemes `melodia://` and `audioscribe://`
- License: [MIT](LICENSE)

> **Status:** these builds were compiled on Linux and are **largely untested** on real devices. Expect rough edges. See [Known limitations](#known-limitations).

## Screenshots

Taken on an iPhone running Melodia 3.0.

| | | | |
|:-:|:-:|:-:|:-:|
| <img src="docs/images/screenshots/library-home.jpg" width="200" alt="Library: themes, recent songs and shelves"> | <img src="docs/images/screenshots/now-playing-lyrics-translation.jpg" width="200" alt="Now Playing: synced lyrics with Arabic translation"> | <img src="docs/images/screenshots/now-playing-menu.jpg" width="200" alt="Now Playing menu: translate, share, summary, sing along"> | <img src="docs/images/screenshots/lyrics-timing-auto-sync.jpg" width="200" alt="Lyrics timing bar with Auto-Sync"> |
| Library: themes, recent songs and shelves | Now Playing: synced lyrics with Arabic translation | Now Playing menu: translate, share, summary, sing along | Lyrics timing bar with Auto-Sync |
| <img src="docs/images/screenshots/settings-live-captions-lyrics.jpg" width="200" alt="Settings: live captions and Live Lyrics"> | <img src="docs/images/screenshots/settings-playback-lyrics-display.jpg" width="200" alt="Settings: crossfade, gapless, lyrics display"> | <img src="docs/images/screenshots/settings-moods-tools-kids.jpg" width="200" alt="Settings: moods, tools, Kids Mode"> | <img src="docs/images/screenshots/settings-sound-artwork-library.jpg" width="200" alt="Settings: sound, artwork, library"> |
| Settings: live captions and Live Lyrics | Settings: crossfade, gapless, lyrics display | Settings: moods, tools, Kids Mode | Settings: sound, artwork, library |

> Join the Melodia community on Telegram: **[t.me/melodiaplayer](https://t.me/melodiaplayer)** (news, tips, feedback).

## New in 3.0.3 (iPhone) and Android 1.3.1

| Change | What it does |
|---|---|
| **☕ Buy me a coffee** | Settings › About & Community (iPhone) and Settings (Android) have a "Buy me a coffee" row next to the Telegram community link, and the one-time community card has a small coffee chip. It opens a PayPal tip link in the browser or the PayPal app. Melodia stays free; tips are optional. |
| **Android tabs** | All six bottom tabs (Library, Search, Free, Radio, Podcasts, Settings) use short labels that fit 360 dp phones and large system font sizes. |

> Melodia is free. If you enjoy it, a coffee keeps it going: [paypal.com/qrcodes/p2pqrc/4RE9FRJ4HG8CC](https://www.paypal.com/qrcodes/p2pqrc/4RE9FRJ4HG8CC)

## New in 3.0.2 (iPhone) and Android 1.3

| Change | What it does |
|---|---|
| **Free Music gallery** | Online › Free Music is now Spotify-style shelves of large square covers (Popular on the Archive, Creative Commons moods, Audiobooks, Jazz 78s, Hymns & Worship, Classical, Arabic, Live Concerts) with search; tap a cover for an album/book/playlist screen with big header art and the track list. |
| **Album art fixed** | Free Music and radio covers come from the catalogs' own image URLs through a memory + disk cache, and now show in lists, Now Playing, the mini player and the Lock Screen. A saved track keeps its catalog cover as artwork. A colored placeholder only when there is no cover. |
| **Radio gallery** | Online › Radio: shelves of station tiles (Favorites, Featured Egypt, Egypt (Arabic), USA, Quran, News, Coptic/Christian) with the logo centered or the station's initials; tap to play, hold or tap the heart to favorite. |
| **Download progress** | A ring with percent on the download button (tap to cancel), a checkmark when saved, Retry on errors; MB counter when the server sends no size. |
| **Swipe on songs** | Right = favorite, left = delete (asks first). In Favorites, left only removes the favorite. |
| **Update check** | Once a day and in Settings › About & Community: tells you when a new version is on GitHub and opens the download page. |
| **Android 1.3** | Free Music and Radio on Android, Android Auto, car auto-play, two-way translation, in-app updates. See [android/CHANGELOG.md](android/CHANGELOG.md). |

## New in 3.0.1

| Change | What it does |
|---|---|
| **Rolling Live Lyrics fixed** | The Dynamic Island / Lock Screen Live Activity now updates on every synced-line change (at most once a second, in order, with a stale date), driven by its own timer that keeps running in the background. The Home Screen widget gets a timeline with one entry per upcoming line for the next 2 minutes and is reloaded on song, seek and play/pause changes (and, throttled, on line changes). iOS may still delay widget refreshes; the Dynamic Island is the reliable live view. |
| **Natural narrator voices** | Voices sorted Premium › Enhanced › Default, the best installed en-US voice chosen automatically, novelty/compact voices hidden behind *Show all*, and a banner with an **Open Settings** button when no Premium/Enhanced voice is installed. Default pace is Apple's default × 0.95, sentence by sentence with short pauses. |
| **PDF to audio downloads a file** | Text from PDFKit page by page, Vision OCR (English + Arabic) for scanned pages. The narration is recorded into an audio file (CAF, converted to AAC .m4a) with a progress bar and Cancel, and saved to the Library as a normal track (PDF title, first page as artwork): offline, background, Lock Screen, speed, bookmarks. The text is shown as a scrollable transcript that highlights the sentence playing, and is saved as synced lyrics. |
| **Radio: Egypt (Arabic) and USA** | Curated sections from Radio Browser (most played first, broken stations hidden, only MP3/AAC/HLS streams), genre chips (Egypt: Quran, News, Music, Talk, Christian/Coptic; USA: Pop, Country, Jazz, News, Christian), search, favorites, station logos, and a **Featured Egypt** list looked up by name at runtime (only stations the directory returns with a working stream). |
| **Videos in the Library** | A Videos grid with thumbnails, durations, sort by date or name, search and delete; tap to play with the Audio only / Video switch (PiP, AirPlay). |
| **Auto-play in the car** | Settings › Auto-play in the Car: start resume-last, favorites, a playlist or a radio station when CarPlay audio or a Bluetooth device you mark as your car connects (while Melodia is running). A **Play in Car** Shortcuts action plus a CarPlay automation covers the rest ([docs/SHORTCUTS.md](docs/SHORTCUTS.md)). |
| **The old name is gone** | User-visible text, song packages (now `.melodia`; old `.audioscribe` files still open), the Spotify redirect (`melodia://spotify-callback`), Xcode targets, app bundle (`Melodia.app`) and Swift modules are all Melodia. Bundle IDs, App Group and the old URL scheme stay so it updates in place. |

## New in 3.0

| Feature | What it does |
|---|---|
| **Song Info** | Album, singer, composer, lyricist, year, genre and file details from the file's tags, the Music library, iTunes and MusicBrainz. |
| **Speed, A–B loop, crossfade, gapless** | 0.5×–2× with pitch kept (remembered per podcast/talk), repeat a section, crossfade between songs (a fade-out then fade-in, **not** an overlap), gapless albums. |
| **Smart playlists & mood mixes** | Most Played, Recently Added, Not Played in 30 Days, plus Calm / Upbeat / Energetic / Worship mixes from on-device audio analysis. |
| **Bookmarks** | Save moments in long audio with a note and jump back. |
| **Lyric tools** | Share a line as a card, "What does this line mean?", side-by-side lyrics and translation, Franco-Arabic (Arabizi) under Arabic lyrics, repeat a line. |
| **Talk tools** | Auto summary and chapters for long speech; Bible verses mentioned in a sermon are detected and listed. |
| **Learn a song** | Slowed playback with an A–B loop on a line. |
| **Sing Along** | Sing with the lyrics and get a score for **words and timing** (not pitch). |
| **Voice Notes studio** | Record, transcribe and translate notes. |
| **PDF to audio** | Turn a PDF (including scanned pages, via on-device text recognition) into an audiobook read by Apple's on-device voices, with captions that follow the voice and chapters from headings. Library › + › **Make Audio from PDF**, or open a PDF "in Melodia" from Files / the share sheet. |
| **Your own videos** | Import mp4 / mov / m4v files from Files, Photos or the share sheet (they show a film badge in the Library). **Audio only** (default) plays the video's sound like any song, in the background with Lock Screen controls, EQ, lyrics and transcription. **Video** shows the picture with the system player, **Picture in Picture** and **AirPlay** to an Apple TV or AirPlay TV. Local files you own only; nothing is downloaded from video sites. |
| **Narrator voice** | Choose the English (US) voice for PDF to audio from every voice on your iPhone, shown with Male/Female and Default/Enhanced/Premium quality, with Preview, speed and pitch. Settings › Narrator Voice. More voices: iPhone Settings → Accessibility → Spoken Content → Voices → English (US). |
| **Free Music** | Streams and saves only free, legal catalogs: Internet Archive, ccMixter, Radio Browser (internet radio) and LibriVox (public-domain audiobooks). Plays in the background. |
| **Share with Lyrics** | A `.audioscribe` package holds the audio plus its synced lyrics, translation and artwork; open it on another iPhone running Melodia. |
| **Kids Mode** | Only items a parent allowed, big tiles, no Online / Settings / delete; PIN-protected. |
| **Wake-up alarm** | Wake to a song from your library (via a notification; see limits). |
| **Duplicates & storage** | Find duplicate files and see what uses space. |
| **Search inside audio** | Finds words said or sung inside your audio and jumps there. |
| **Siri & Shortcuts** | 19 App Intents (10 with Siri phrases) and `melodia://` URL actions: play/pause/next, playlists, sleep timer, translate lyrics, voice note, Free Music, PDF to audio… See **[docs/SHORTCUTS.md](docs/SHORTCUTS.md)**. |
| **Accessibility** | VoiceOver labels on the player controls, mini player, track rows and tiles (the scrubber is adjustable by swipe); titles, lyrics and translations follow Dynamic Type. |

## Features (from earlier versions)

| Feature | What it does |
|---|---|
| **Library & themes** | Scans DRM-free songs in the Music app, everything in Files › On My iPhone › Melodia, and any folder you add from Files. Groups items into themes (Faith & Worship, Learning, Arabic Music, Talks & Podcasts, …) from metadata and, once transcribed, from what is said. |
| **Player** | AVAudioEngine playback with mini player, full-screen Now Playing, drag-to-seek scrubber, shuffle, repeat-one, AirPlay, Lock Screen / Control Center controls, background audio. Long audio (> 10 min) gets −15 s / +30 s buttons. |
| **Live word captions** | Words light up as they are sung or spoken. Tap any word to jump to that moment. |
| **Synced lyrics (LRCLIB)** | Songs get real time-synced lyrics from [LRCLIB](https://lrclib.net), including word-level timing when available. Matching works across Arabic and Latin spellings of names. |
| **Song recognition** | If a song's name doesn't match, Melodia can identify it by sound (ShazamKit) and, with an optional Genius token, search lines it heard. |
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

Melodia is not on the App Store. Install the IPA yourself:

1. Download `Melodia-v3.0.zip` from this repository's **Releases** page, unzip it in Files to get `Melodia-v3.0.ipa` (or build it, see [docs/BUILDING.md](docs/BUILDING.md)).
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
| **Speech Recognition** | To transcribe audio that has no lyrics, and to check your words in Sing Along. Without it, synced lyrics still work. |
| **Microphone** | Only when you record a voice note or use Sing Along. |
| **Photos** | None needed: the Photos video picker only gives Melodia the videos you pick. |
| **Notifications** | Only if you set the wake-up alarm. |

Tips:
- For **offline** Arabic transcription, add Arabic under **Settings › General › Keyboard › Dictation Languages**. With **Fast Mode** on (default) and an internet connection, Apple's server recognizer is used instead and needs no download.
- Drop audio into **Files › On My iPhone › Melodia**, or tap **+** in Library to import files, add a folder, or download from a link.

## Requirements

- iPhone (or iPad) on **iOS 16.1 or later**.
- About 90 MB of space for the app (most of it is the bundled AI karaoke model), plus ~30 MB the first time you translate.
- Internet is optional: needed for lyrics, artwork, Fast Mode transcription, translation model download, podcasts, Free Music and the Online tab.

## Known limitations

- **Untested builds.** Release IPAs are cross-compiled on Linux (see `build-linux.sh`) and ad-hoc signed; they have had little testing on real devices.
- **ShazamKit may not work when sideloaded.** Song recognition by sound needs Apple's ShazamKit service, which can refuse apps that aren't signed with a matching App ID/entitlement. Lyrics by name and by heard words (Genius) still work.
- **No CarPlay app screen.** A CarPlay audio app screen needs a restricted CarPlay entitlement from Apple. Playback still shows in CarPlay's standard Now Playing.
- **YouTube background play is not supported.** The YouTube tab is YouTube's own mobile website; it pauses when the app leaves the foreground (background play is a YouTube Premium feature).
- **No YouTube or Spotify downloading, by design.** There is no yt-dlp or similar. Downloading from YouTube or Spotify would break their terms of service and DRM, so "Download from Link" refuses those links.
- **Spotify needs your own Client ID.** Create an app at [developer.spotify.com](https://developer.spotify.com/dashboard), add the redirect URI `melodia://spotify-callback` (changed in 3.0.1; add it to an existing Spotify app), tick iOS, and paste the Client ID into the Spotify tab. In development mode, add your Spotify account under the app's **User Management**. Songs play in the Spotify app; Spotify does not let other apps play or caption its audio.
- **Genius token is optional.** It only improves "find lyrics from heard words". Get one at [genius.com/api-clients](https://genius.com/api-clients).
- **MyMemory fallback limits.** If ML Kit fails, translation falls back to the free MyMemory service: about 5,000 characters/day anonymously, about 50,000/day with an email in Settings › Translation. Requests are capped at ~500 characters each.
- **Apple Music streaming / DRM songs** can't be played or transcribed by third-party apps; only songs downloaded as local, DRM-free files appear.
- **Transcription runs while the app is open.**
- **AI karaoke takes minutes per song** and runs on the CPU (the GPU's float16 math overflows in this model).
- **Crossfade has no overlap.** Songs fade out and the next fades in; the two never play on top of each other.
- **Sing Along scores words and timing, not pitch.** It compares what speech recognition hears with the lyrics.
- **Kids Mode PIN is stored in UserDefaults**, not the Keychain. It keeps small children out of settings; it is not real security.
- **Shortcuts may need the app launched once.** iOS lists App Intents only after the app has run, and Linux builds lack the App Intents metadata Xcode generates, so the actions may not appear at all; the `melodia://` URL actions always work ([docs/SHORTCUTS.md](docs/SHORTCUTS.md)).
- **Free Music uses only free, legal catalogs** (Internet Archive, ccMixter, Radio Browser, LibriVox). Check each item's license before reusing it.
- **The wake-up alarm rings through a notification** (a 29-second clip), so Silent mode and Focus can mute it; the full song plays only if the app is still running.
- **PDF to audio uses Apple's voices** on the phone. Download a Premium/Enhanced voice in Settings › Accessibility › Spoken Content for a more natural sound. Very long PDFs take a while and keep the screen on.
- **No Chromecast.** Videos cast with AirPlay only; the Google Cast SDK can't be linked in the Linux build.
- **Video mode is separate from the audio engine.** EQ, boost, 3D sound and karaoke apply in Audio only mode; Video mode plays the file's original sound. A video without a sound track can only be played in Video mode. In Video mode, if you leave the app without Picture in Picture, the picture is detached so the sound keeps playing.
- **Narrator voices** are the ones installed on your iPhone; Enhanced/Premium voices must be downloaded in iPhone Settings first. Only English (US) voices are listed in the narrator picker (the PDF screen still has a separate Arabic voice picker).
- **Icons are loose PNGs.** The Linux build has no asset-catalog compiler, so the icon is shipped as PNG files listed in `Info.plist`.
- **Live Lyrics** roll on the Lock Screen, in the Dynamic Island and in a Home Screen widget. The widget needs the App Group, which some sideloading tools strip (Settings › Live Lyrics says so when it's missing), and iOS may delay widget refreshes; the Dynamic Island is the reliable live view.
- **Auto-play in the car** works only while Melodia is running or suspended; iOS doesn't launch apps on car connect, so use the Shortcuts automation. Linux builds may not list the **Play in Car** action (use `melodia://car`).
- **Renamed modules in 3.0.1**: Shortcuts made with the App Intents of 3.0 may need to be re-added.

## Android version

**Melodia for Android**, an Android port (Kotlin / Jetpack Compose, Android 8.0+) lives in **[`android/`](android/)**. See **[android/README.md](android/README.md)** for features, install and build instructions. It has synced lyrics, translation, artwork, podcasts, EQ and more, but no AI transcription or AI karaoke yet.

## Building

Two ways, both described in **[docs/BUILDING.md](docs/BUILDING.md)**:
1. **Xcode** on a Mac, project generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`.
2. **Linux cross-build** with `build-linux.sh` (kabiroberai's Swift toolchain, the iPhoneOS 16.5 SDK and `ldid`).

The Google ML Kit binaries (`Vendor/MLKit/Frameworks`, `Vendor/MLKit/lib`) and the HTDemucs model are **not committed**; BUILDING.md explains how to fetch them.

## Documentation

- [docs/FEATURES.md](docs/FEATURES.md): every feature and how to use it
- [docs/SHORTCUTS.md](docs/SHORTCUTS.md): Siri, Shortcuts and `melodia://` URL actions
- [docs/BUILDING.md](docs/BUILDING.md): build with Xcode or on Linux
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): file-by-file map and data flow
- [docs/PRIVACY.md](docs/PRIVACY.md): what leaves the device
- [THIRD_PARTY.md](THIRD_PARTY.md): licenses and credits
- [CHANGELOG.md](CHANGELOG.md): version history
- [DISCLAIMER.md](DISCLAIMER.md)

## Disclaimer

Melodia is provided **as is, without warranty** of any kind (see [LICENSE](LICENSE)). It is an unofficial project and is **not affiliated with or endorsed by** Apple, Google, Spotify, YouTube, Shazam, Genius, Deezer, LRCLIB or MyMemory. Lyrics, artwork and translations come from third-party services and belong to their respective owners. Use it for personal listening with audio you own or have the rights to. The app does **not** download or rip YouTube or Spotify content. Translations and automatically generated transcripts may be inaccurate. Full text: [DISCLAIMER.md](DISCLAIMER.md).

## License

MIT © 2026 John Asaad. Third-party components keep their own licenses; see [THIRD_PARTY.md](THIRD_PARTY.md).
