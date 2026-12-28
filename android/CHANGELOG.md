# Changelog (Melodia for Android)

All versions were built on 26–27 December 2026 on a Linux host and have not been tested on real devices. The iOS app's history is in [../CHANGELOG.md](../CHANGELOG.md).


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
