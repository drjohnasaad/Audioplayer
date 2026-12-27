# Changelog (Melodia for iOS, formerly AudioScribe)

All versions were released between 26 and 27 December 2026. Versions before 3.0 were named AudioScribe. Builds were cross-compiled on Linux and are largely untested on devices. The Android app has its own changelog in [android/CHANGELOG.md](android/CHANGELOG.md).

## 3.0 (build 15) — Melodia (Dec 27, 2026)
**AudioScribe is now Melodia.** New name and colorful M-wave icon. The bundle ID (`com.johnsaad.audioscribe`), widget ID, App Group and the `audioscribe://` scheme are unchanged so it installs over 2.x; `melodia://` is added. The GitHub repository moved from `drjohnasaad/Audioplayer` to `drjohnasaad/Melodia`.

- **Song Info**: album, singer, composer, lyricist, year, genre and file details (tags, Music library, iTunes, MusicBrainz).
- **Playback**: speed 0.5×–2× with pitch kept (remembered for podcasts/talks), A–B loop, crossfade (fade out then fade in; no overlap), gapless.
- **Smart playlists** (Most Played, Recently Added, Not Played in 30 Days) and **mood mixes** (Calm, Upbeat, Energetic, Worship) from on-device analysis.
- **Bookmarks** with notes.
- **Lyric tools**: share a line as a card, line meaning, side-by-side lyrics and translation, Franco-Arabic under Arabic lyrics, repeat a line.
- **Talk tools**: auto summary, chapters, Bible verse spotting.
- **Learn a song** (slowed, A–B loop) and **Sing Along** (scores words and timing, not pitch).
- **Voice Notes studio**: record, transcribe, translate.
- **PDF to audio**: PDFKit text with Vision OCR for scanned pages, cleaned of headers/footers/page numbers/citations, read with Apple's on-device voices (story or plain style), saved as an m4a with captions and chapters under *PDF Audiobooks*. From Library › + › Make Audio from PDF, a Shortcut, or "Open in Melodia" for PDFs.
- **Your own videos**: import mp4/mov/m4v from Files, Photos (picker, no library permission) or the share sheet; film badge in the Library. Now Playing gets an **Audio only / Video** switch: Audio only plays the sound through the normal engine (background, Lock Screen, EQ, lyrics, transcription; the sound is exported once to .m4a when needed); Video plays the original file in the system player at the same position with Picture in Picture and AirPlay (`allowsExternalPlayback`, AirPlay route picker). The picture is detached when the app goes to the background without PiP so sound continues. No Chromecast (Google Cast SDK can't be linked in the Linux build). Video document types (`public.movie`, MPEG-4, QuickTime, M4V) declared.
- **Narrator voice**: Settings › Narrator Voice (also from the PDF screen) lists every English (US) voice on the iPhone with Male/Female and Default/Enhanced/Premium, a Preview button, and speed and pitch sliders; used by PDF to audio. Hint to download more voices in iPhone Settings → Accessibility → Spoken Content → Voices → English (US).
- **Free Music**: Internet Archive, ccMixter, Radio Browser and LibriVox only (free, legal, no API keys); background play and offline saving.
- **Share with Lyrics**: `.audioscribe` packages (audio + synced lyrics + translation + artwork), declared as a document type so Files and AirDrop open them in Melodia.
- **Kids Mode** (4-digit PIN, stored in UserDefaults), **wake-up alarm** (notification-based), **duplicates & storage** cleanup, **search inside audio**.
- **Siri & Shortcuts**: 19 App Intents (play, pause, play/pause, next, previous, favorites, shuffle all, song, playlist, mood, sleep mode, sleep timer, timer off, speed, translate lyrics, voice note, Free Music, PDF to audio, Sing Along), 10 with Siri phrases, plus `melodia://` URL actions. See [docs/SHORTCUTS.md](docs/SHORTCUTS.md).
- **Accessibility**: VoiceOver labels and values on the main controls (play/pause, next/previous, shuffle, repeat, favorite, lyrics, translate, sleep, sound, AirPlay, add menu, mini player, track rows and tiles); adjustable scrubber; Dynamic Type for titles, lyrics, translation and home shelves.
- **Info.plist**: microphone permission text, document types for audio, PDF and `.audioscribe`, exported UTType `com.johnsaad.audioscribe.package`, loose PNG app icons in all iPhone/iPad sizes.

Known limits: no Chromecast (AirPlay only); EQ/karaoke don't apply in Video mode; crossfade has no overlap; Sing Along doesn't judge pitch; the Kids Mode PIN is not secure storage; App Intents may need one app launch and may not be listed at all in Linux builds (URL actions always work); Free Music is limited to the four free catalogs above; untested on a device.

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
