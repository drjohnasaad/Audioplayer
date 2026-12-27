# Changelog (iOS)

All versions were released between 26 and 27 December 2026. Builds were cross-compiled on Linux and are largely untested on devices. The Android app has its own changelog in [android/CHANGELOG.md](android/CHANGELOG.md).

## 2.12 (Dec 27, 2026)
- Rolling lyrics on the Lock Screen and in the Dynamic Island (Live Activity: current + next line, progress bar), with a switch in Settings › Live Lyrics.
- Live Lyrics home-screen widget (small/medium) that rolls lines on its own timeline via the App Group `group.com.johnsaad.audioscribe`.
- Sleep mode (moon button): 15/30/45/60/90 minutes, end of song, or "When I fall asleep" (phone still for 15 minutes); 30-second fade-out.
- Related artwork: when no real cover exists, a free Wikimedia Commons photo matching the song's name is turned into a cover before falling back to a drawn one.

## 2.11 (build 13)
- On-device Arabic translation with **Google ML Kit**: free, unlimited, offline after a one-time ~30 MB model download. Shows "Downloading translator…" / "Translating…" status.
- MyMemory kept only as a fallback when ML Kit fails.
- Linux build vendors ML Kit (`Vendor/MLKit` scripts: dependency resolver, dependency build, `objc_msgSend` selector stubs).

## 2.10
- **Lyrics sync bar**: drag a ruler while the song plays to shift lyrics earlier/later live (0.1 s steps, ±30 s), with −/+ buttons and Reset.
- **Auto-Sync**: listens to the part of the song around the playhead and lines the lyrics up with the singing.

## 2.9
- **Sync anchors**: long-press a line › "This Line Starts Now", plus Lyrics Earlier/Later (±0.5 s) and Reset Timing. Several anchors stretch timing piecewise.
- Translation fixes: timeouts, retries, batching, clearer limit messages, optional email for a higher MyMemory limit.
- **Translate with iPhone (unlimited)**: lyrics as selectable text for iOS's built-in Translate.

## 2.8
- **Shazam**: recognise songs by sound when their names don't match.
- **Genius**: optional token to find lyrics from lines heard by speech recognition.

## 2.7
- **Arabic lyrics matching**: Arabic ↔ Latin name matching (consonant skeletons, Arabizi), clip-style titles split into artist/title parts, multi-search on LRCLIB, stricter duration checks, plain-lyrics fallback paced across the song.
- One-time background sweep retries lyrics for songs captioned by speech.

## 2.6
- **Resume** where you stopped; **Recently Played** list; last song restored (paused) on launch.

## 2.5
- Keep the screen on while the app is in the foreground; normal sleep in the background.

## 2.4
- **Favorites** (heart).
- Arabic lyric translation (MyMemory, free daily limit).
- Faint singer photo (Deezer) behind the lyrics.
- Live sound wave behind the scrubber.
- Plain dark look.
- Dynamic Island / Live Activity switched off.

## 2.3
- Songs use **time-synced lyrics from LRCLIB** (speech recognition missed sung lines); speech transcription kept for non-songs and songs with no lyrics found.
- Spanish and German transcription; better language auto-detect.

## 2.2
- Transcript gaps fixed: overlapping pieces, retries, a second pass for failed pieces; older transcripts redone once.

## 2.1
- Layout overflow fix; Spotify-style UI (greeting, theme chips, quick tiles, cover-colour gradient).

## 2.0
- Live **word-by-word captions** with tap-to-seek; chunked parallel transcription starting at the playhead; Arabic auto-detect; **Fast Mode** using Apple's online recognizer.
- Artwork for every track: embedded → folder `cover.jpg` → strict iTunes/Deezer artist+title match → drawn theme cover.
- **AVAudioEngine** playback: 10-band EQ with presets, volume boost with limiter, HRTF 3D sound, karaoke / vocals modes.
- **AI karaoke** with Meta's HTDemucs (MIT), Core ML conversion by john-rocky/CoreML-Models, compiled on the device.
- **Online** tab: Podcasts (search + offline download), YouTube (embedded `m.youtube.com`), Spotify (your playlists via the Web API, plays in the Spotify app).
- **Download from Link** (direct audio, Dropbox, Google Drive, archive.org).
- Live Activity / Dynamic Island widget extension.
- Linux build script (`build-linux.sh`).

## 1.0 (follow-up)
- iOS 16 / Swift 5.8 compatibility (deployment target 16.1); Linux build.

## 1.0
- First release: Apple Music–style player that scans DRM-free Music-library songs, the app's Files folder and added folders.
- Offline transcription with Apple's on-device speech recognizer, shown as synced, tappable "lyrics" and searchable.
- Automatic album art (embedded, then the iTunes catalog).
- Theme grouping (Faith & Worship, Health & Medicine, Learning, Tech & Career, Kids & Family, Talks & Podcasts, Arabic Music, …).
- GitHub Actions workflow for an unsigned IPA.
