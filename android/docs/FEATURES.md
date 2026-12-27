# AudioScribe for Android: features and how to use them

Version 1.1. Tabs along the bottom: **Library, Search, Online, Settings**. When something is loaded, a mini player (cover, title, heart, play/pause, progress line) sits above the tabs; tap it to open **Now Playing**. The Back button closes Sound, then Now Playing, then an album or Recently played screen, then returns to Library.

---

## 1. Library

(`Library.kt`, `TitleCleaner.kt`)

**Sources**
- **Device audio** via MediaStore: every audio file of **15 seconds or longer** (needs the Music and audio permission).
- **In-app downloads**: files saved by the podcast or link downloader into the app's own music folder (`Android/data/com.audioscribe.app/files/Music/AudioScribe`). Their titles/artists/artwork are remembered in a small index file. Supported extensions: mp3, m4a, aac, ogg, opus, wav, flac, webm, mp4, 3gp, amr.

**Title cleanup**: removes YouTube-style 11-character ids in brackets, "(Official Video/Audio/Lyrics/Visualizer/HD/4K)" tags, trailing "Official Video", curly quotes and underscores. If the artist is unknown and the title looks like `Artist - Title`, it is split.

**Rescan**: the refresh button on Home, or Settings › Rescan library. The library is also scanned at launch and after permissions are granted or a download finishes.

## 2. Home screen and themes

(`Screens.kt`)
- **Greeting** (Good morning / afternoon / evening) and a rescan button.
- **Theme chips**: *All* plus each theme present in your library. Tapping a chip filters every row below; tap again to clear.
- **Quick tiles**: six tiles, recently played first, then newest additions.
- **Recently played** (with *See all*), **Favorites**, **Songs** (30 newest), **Albums** (tap to open: Play / Shuffle), **Lyrics found** (songs with cached lyrics), and **All songs (N)**.
- Covers of partly played songs show a thin white progress bar.

**Themes** (`Library.theme`): Faith & Worship, Arabic Music, Kids & Family, Talks & Podcasts, Learning, Health & Medicine, Pop & Hits, Rock & Alternative, Hip-Hop & R&B, Chill & Instrumental, Voice Notes. Chosen from English/Arabic keywords in the title, artist, album and file path; otherwise Arabic-script names → Arabic Music, items over 20 minutes → Talks & Podcasts, everything else → Pop & Hits. Themes can't be edited by hand in this version.

## 3. Player

(`NowPlaying.kt`, `Playback.kt`)
- One shared **Media3 ExoPlayer** wrapped in a `MediaSessionService`: playback continues in the background, with a **notification** and **lock-screen** controls. It requests audio focus and pauses when headphones are unplugged.
- **Top bar**: close (down arrow), "Playing from" album, and the Sound button.
- **Cover or lyrics**: tap the cover to show lyrics; the *Lyrics/Cover* chip switches back.
- **Title, artist and heart** (favorite).
- **Seek bar** with elapsed and total time.
- **Controls**: shuffle, previous, play/pause, next, repeat-one. For audio longer than 10 minutes, previous/next become **back 15 s / forward 30 s**. Previous restarts the song if more than 3 s in.
- **Bottom chips**: Lyrics/Cover, **Arabic** (translation), **Sound**.
- **Background** gradient from the cover's dominant colour (kept dark for readable text).
- **Live sound wave** above the seek bar (see section 9).

## 4. Synced lyrics (LRCLIB) and tap-to-seek

(`Lyrics.kt`) Lyrics are looked up when you open a song in Now Playing.
1. Guesses are built from the artist and title, including clip-style names such as `Elissa - Aa Bali Habibi (Official Clip) / إليسا - ع بالي حبيبي`, which are split into each part.
2. [LRCLIB](https://lrclib.net) is searched by track + artist, by "artist title", and by title alone.
3. Candidates are scored by title (70%) and artist (30%). Names are compared directly and as **consonant skeletons**, so Arabic and Latin spellings (including Arabizi digits like 3, 7, 2) can match: *Tamally Maak* ↔ *تملي معاك*.
4. **Synced lyrics more than 8 seconds longer or shorter than your file are never used** (the timing would be off). Word-timed data ("lyricsfile") is preferred, then LRC line timing (words spread across each line), then plain lyrics paced across the song.

In the lyrics view:
- The current line is larger and scrolls to about a third of the way down; its words turn white as they're reached; earlier lines are dimmer.
- **Tap any word** to jump to it; tap a translation line to jump to the start of its line.
- Arabic lines are shown right-to-left.
- The singer's photo (or the cover) is shown faintly behind.
- If nothing is found: "No synced lyrics found" with **Try again** (forces a fresh search).

Results are cached per song (in app storage). A "not found" result is remembered for 3 days before searching again automatically. Settings › **Clear lyrics cache** removes all cached lyrics and translations.

## 5. Arabic translation

(`Lyrics.kt` › `Translator`) Tap the **Arabic** chip in Now Playing. It turns translation display on/off (remembered) and switches to the lyrics view; the first time for a song it translates.
1. **Google ML Kit on-device** (primary): ML Kit Language ID detects the lyrics' language (English if unsure), then ML Kit Translate translates each line to Arabic. The first time, the needed model is downloaded (~30 MB, a toast says so); afterwards translation works offline and is unlimited.
2. **MyMemory** (fallback, only if ML Kit fails): line-by-line requests to `api.mymemory.translated.net`, always as English → Arabic. Add an email in **Settings › Translation** to raise the free daily limit. If the limit is reached, a message tells you.

Lines already in Arabic are skipped; if all lyrics are Arabic, you'll see "These lyrics are already Arabic". Translations appear under each line as they arrive and are cached per song.

## 6. Favorites, Recently played and Resume

(`History.kt`, `Playback.kt`)
- **Favorites**: heart in Now Playing or the mini player. Shown on Home.
- **Recently played**: every song you start is time-stamped. Home shows a row; *See all* opens a list with "x min ago" and "resume at m:ss", and a **clear history** button.
- **Resume**: the position is saved every 4 seconds while playing and on pause/stop. Playing the song again continues from there if you were more than 10 s in and more than 10 s from the end. Finishing a song clears its resume point.
- **Restore on launch**: the last song returns to the mini player, paused at its position.

## 7. Artwork and singer photo

(`Artwork.kt`) For each song, in order:
1. Art embedded in the file.
2. The artwork URL saved with a download or podcast episode.
3. **iTunes Search**: accepted only if title similarity ≥ 0.8 and artist ≥ 0.7.
4. **Deezer**: accepted only if title and artist similarity are both ≥ 0.8.
5. Otherwise a **generated cover** (dark gradient, music note, title and artist).

Covers are cached in app storage. **Singer photo**: the main artist's Deezer photo (only on a close name match) is shown faintly behind lyrics. Settings › **Clear artwork cache** fetches covers again.

## 8. Sound

(`SoundFx.kt`, Sound screen in `NowPlaying.kt`) Open from the Now Playing top bar, its *Sound* chip, or Settings › Sound.
- **Master switch** (off by default) enables all effects.
- **Presets**: the equalizer presets your device provides (names vary by phone).
- **Equalizer bands**: the device's bands (often 5), each with its centre frequency and dB level. Moving a band clears the preset.
- **Bass boost**, **3D surround** (Android virtualizer) and **Volume boost** (loudness enhancer, up to +12 dB; can distort at high levels).
- Settings persist and apply only to AudioScribe's player. If your device lacks these effects, the screen says so.

## 9. Live sound wave

A faint waveform drawn from Android's `Visualizer` on the player's audio session. Android requires the **microphone permission** for this API; the app asks once when you first open the player. **Nothing is recorded or sent anywhere.** Turn it off in Settings › *Sound wave in player*; deny the permission and no wave is shown.

## 10. Podcasts

(`Online.kt`, Online tab)
- Search podcasts (Apple's podcast directory, up to 30 shows).
- Open a show to load up to 100 episodes from its RSS feed (title, date, duration).
- **Tap an episode to stream it**, or tap the download icon to save it for offline listening (it appears in your library with the show's artwork).

## 11. Download from link

Online tab › *Download from link*. Paste a full `https://` link and tap **Download**.
- Direct audio links, **Dropbox** share links (rewritten to `dl=1`) and **Google Drive** file links (rewritten to direct download) are supported. Redirects are followed.
- Links that return a web page instead of audio, or files under 1 KB, are rejected with a message.
- **YouTube and Spotify links are refused** by design.
- Progress, completion and errors are listed under *Downloads*. Finished files are added to the library.

## 12. Search

Search tab: type to search **title, artist, album**, and the text of **lyrics already found** (cached). Lyrics matches are labelled "Lyrics match". Tap a result to play.

## 13. Keep screen on

While the app is in the foreground the screen stays on; once it's in the background the phone sleeps normally. The playback position is saved when the app is paused.

## 14. Settings reference

| Setting | What it does |
|---|---|
| Sound | Opens the Sound screen |
| Rescan library | Rescans and shows song / lyrics counts |
| Sound wave in player | Shows the live waveform (needs microphone permission) |
| Email for MyMemory (optional) | Raises the fallback translator's daily limit |
| Clear artwork cache | Deletes cached covers |
| Clear lyrics cache | Deletes cached lyrics and translations |
| About | App info (the label still reads 1.0) |
