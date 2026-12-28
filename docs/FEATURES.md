# Melodia for iOS: features and how to use them

_Melodia was called Melodia before version 3.0._

This guide covers version 2.11. Tabs along the bottom: **Library, Themes, Online, Search, Settings**. A mini player sits above the tab bar whenever something is loaded; tap it to open **Now Playing**.

---

## 1. Library and themes

**Where audio comes from** (`Library.swift`)
- **Music app**: every song with a local, DRM-free file (needs the *Media & Apple Music* permission). Cloud-only and protected Apple Music tracks are skipped because iOS gives third-party apps no access to them.
- **Files › On My iPhone › Melodia**: anything you drop there, including subfolders.
- **Folders you add**: Library › **+** › *Add a Folder to Scan* (folder access is remembered with a security-scoped bookmark).
- **Import Audio Files**: Library › **+** › *Import Audio Files* copies files into the app folder. Opening an audio file "in Melodia" from another app does the same.
- Supported extensions: mp3, m4a, aac, wav, aif/aiff, caf, flac, m4b, mp4, alac, opus, ogg (playback depends on what iOS can decode).

The library rescans on launch, whenever the app returns to the foreground, on pull-to-refresh, and from *Rescan*.

**Tidy titles.** File names like `Artist - Title (Official Video) [dQw4w9WgXcQ].mp3` are cleaned: video IDs and "(Official Video/Audio/Lyrics)" tags are removed, and "Artist - Title" is split when the artist tag is empty.

**Library screen.** A greeting, theme chips, six quick tiles (recently played first, with a thin resume bar), then links to **Recently Played, Favorites, Songs, Albums, Transcribed**, a shelf per theme, and **Recently Added**.

**Themes** (`ThemeClassifier.swift`). Each item is placed in one of: Faith & Worship, Health & Medicine, Learning, Tech & Career, Kids & Family, Talks & Podcasts, News & Money, Sports, Arabic Music, Pop & Hits, Rock & Alternative, Hip-Hop & R&B, Chill & Instrumental, Voice Notes, Unsorted. The score uses English and Arabic keywords in the metadata and file path, words in the transcript, and Apple's on-device word embeddings. If nothing matches, the speaking rate decides (talk vs. instrumental). Everything runs on the device.
- Move an item by hand: long-press › **Move to Theme**.
- Re-run sorting: Settings › Library › **Re-sort Themes**.

---

## 2. Player

(`Player.swift`, `NowPlaying.swift`)
- Plays through AVAudioEngine so the sound can be shaped (EQ, boost, 3D, karaoke).
- **Scrubber**: drag anywhere on the bar; it grows while held and seeks on release. A faint live sound wave runs behind it (`Spectrum.swift`).
- **Transport**: shuffle, previous, play/pause, next, repeat-one. Audio longer than 10 minutes swaps previous/next for **−15 s / +30 s**; the ••• menu has the other pair.
- **Volume** slider (system volume) and **AirPlay** picker.
- **Lock Screen / Control Center / headphones**: play, pause, next, previous and position scrubbing. Playback pauses on interruptions (calls) and when headphones are unplugged. Background audio is enabled.
- **Background colour** follows the cover's average colour, fading to black.
- Bottom row: captions on/off, Arabic translation, voice mode (Original / Karaoke / Vocals Only / Make AI Karaoke), Sound, AirPlay, more (•••).

---

## 3. Live word captions and tap-to-seek

Turn captions on with the speech-bubble button in Now Playing (on by default).
- The current line is centred and its words brighten as they are reached; past lines dim, future lines are faint.
- **Tap any word** to jump to it. Tap a translated line to jump to the start of that line.
- Arabic captions are laid out right-to-left.
- While transcription is still running you will see "Still transcribing… NN%" under the words already found.
- The mini player shows the current caption line instead of the artist.

Captions come from one of two sources per track: **synced lyrics** (songs) or **speech transcription** (everything else, or songs with no lyrics found).

**Speech transcription** (`Transcriber.swift`)
- Audio is cut into 45-second pieces with 2.5 s overlap, recognised two at a time. The piece under the playhead goes first, and the song you start playing jumps the queue.
- Failed pieces are retried (up to 3 online tries and one on-device try), and the whole track gets one more pass for gaps.
- **Language**: Auto-detect tries short samples in English, Arabic (your chosen dialect), Spanish, German and your phone's language, and keeps the best. Arabic is picked straight away if the title/artist/album is in Arabic script. Force a language per track: long-press › **Transcribe Again In…** (Find Song Lyrics, Auto-detect, Arabic, English, Spanish, German). Settings also offers French as a global choice.
- **Fast Mode** (Settings, on by default): when online, Apple's server recognizer is used (faster, Arabic needs no download). Off, or offline: on-device only.
- If AI karaoke stems exist, transcription reads the clean vocals track for better accuracy.
- Settings › Live Captions: **Transcribe Automatically**, **Language**, **Arabic Dialect** (Saudi/Gulf, UAE, Kuwait, Qatar), **Fast Mode**, **Transcribe Everything Now**.

---

## 4. Synced lyrics from LRCLIB (including Arabic matching)

(`Lyrics.swift`) For song-like tracks (45 s to 15 min, not a talk or voice note), Melodia first looks for real lyrics on [LRCLIB](https://lrclib.net) (free, no key):
1. Several guesses at artist and title are built from tags and the file name.
2. LRCLIB is searched by track + artist, by "artist title", and by title alone.
3. Each candidate is scored by title (70%) and artist (30%) similarity. Clip-style names such as `Elissa - Aa Bali Habibi (Official Clip) / إليسا - ع بالي حبيبي` are split into their parts.
4. **Arabic ↔ Latin matching**: names are also compared as consonant "skeletons" (Arabic letters and Arabizi such as `3`, `7`, `2` mapped to Latin consonants, vowels dropped), so *Tamally Maak* can match *تملي معاك*.
5. Synced lyrics whose duration is more than ~8 s off the file are rejected (timing would be wrong). Word-timed "lyricsfile" data is preferred, then LRC line timing (words spread across the line), then plain lyrics paced across the song.

Songs already captioned by speech get one more lyrics attempt in the background with the improved matcher. To go back to lyrics after forcing speech: long-press › Transcribe Again In… › **Find Song Lyrics**.

---

## 5. Shazam and heard-words lookup

When names don't match anything:
- **Shazam** (`SongID` in `Lyrics.swift`): three 12-second samples (at 25%, 50%, 70%) are matched with ShazamKit. A hit fills in a missing artist/album and is used to search LRCLIB again. *May not work in sideloaded builds* (see README).
- **Heard words (Genius)**: after speech transcription, the three longest lines heard are searched on the Genius API, and each hit is tried on LRCLIB. Requires a free Genius access token in **Settings › Find Lyrics by Heard Words** (create an app at genius.com/api-clients, then *Generate Access Token*). Without a token this step is skipped.

---

## 6. Lyrics sync: ruler, anchors and Auto-Sync

If lyrics run early or late:
- **Ruler**: tap the timer button (top-right of the captions) to open the sync bar. Drag the ruler left or right while the song plays; each tick is 0.1 s, range ±30 s. **− / +** step 0.1 s. The current shift is shown (e.g. `+1.3 s`).
- **Auto-Sync**: listens to about 40 s around the current position (using the AI vocals track if available), matches the words it hears to the lyric words, and applies the most common time shift. Works best during a verse; if not enough words are heard you'll be asked to try elsewhere or drag the ruler.
- **Anchors**: long-press a lyric line › **This Line Starts Now** pins that line to the current playback time. With several anchors, timing between them is stretched piecewise-linearly, which fixes lyrics that drift. The same menu has **Lyrics Earlier (−0.5 s)**, **Lyrics Later (+0.5 s)** and **Reset Timing**.
- Fixes are saved per track. **Reset** clears anchors and shift.

---

## 7. Translation to Arabic

(`Translator.swift`) Tap the Arabic translation button in Now Playing. The first tap translates; later taps show/hide the translation under each line. Disabled when captions are already Arabic.
1. **Google ML Kit, on-device** (primary): free and unlimited. The first time, a ~30 MB language model downloads ("Downloading translator (one time, ~30 MB)…"); after that it works offline. Source language comes from the transcript's language (English if unknown).
2. **MyMemory** (fallback, only if ML Kit fails): lines are sent in batches of up to ~450 characters to `api.mymemory.translated.net`. Free daily limit is about 5,000 characters, about 50,000 with an email in **Settings › Translation**. If the limit is hit you'll see a message; tap translate again later to fill gaps.
3. **Translate with iPhone (unlimited)**: Now Playing › ••• (bottom row) opens all lyrics as selectable text. Tap and hold › *Select All* › *Translate* to use iOS's own translator.

Each track is translated once and the result is saved with it. Re-transcribing or replacing lyrics clears the old translation.

---

## 8. Favorites, Recently Played and Resume

- **Favorites**: heart button in Now Playing, or long-press › *Add to Favorites*. Listed under Library › Favorites.
- **Recently Played**: every track you start is time-stamped; Library › Recently Played lists them newest first.
- **Resume**: the position is saved every few seconds and when the app leaves the foreground. Starting the track again continues from there if you were more than 10 s in and more than 10 s from the end. Finishing a track clears its resume point.
- **Restore on launch**: the last track is put back in the mini player, paused at its position.

---

## 9. Artwork pipeline and singer photo

(`Artwork.swift`) Every track ends up with a cover:
1. Art embedded in the file or Music library item (including ID3 `APIC` / iTunes `covr`).
2. An image beside the file: `cover.jpg/png`, `folder.jpg`, `artwork.jpg`, `front.jpg` (downloaded podcasts use this).
3. **iTunes Search** (Egypt/Saudi storefronts for Arabic names, US otherwise) and **Deezer**, trying several cleaned-up guesses. A result is only accepted if both the title and the artist really match.
4. Otherwise a cover is **drawn on the phone** from the theme's colours and icon, with title and artist. Drawn covers are retried online later (up to 3 times).

**Singer photo**: the main artist's photo from Deezer (only when the name matches closely) is shown faintly behind the lyrics; otherwise the cover is used.

Settings › Artwork: **Download Album Art** on/off, **Find Better Artwork Now**. Per track: long-press › **Find Artwork Again**.

---

## 10. Sound: EQ, boost and 3D

Open from Now Playing (sliders button) or Settings › Sound. (`SoundView.swift`, `Player.swift`)
- **Equalizer**: 10 bands (32 Hz–16 kHz, ±12 dB). Presets: Flat, Bass Boost, Vocal / Speech, Arabic Tarab, Pop, Rock, Hip-Hop, Classical, Treble Boost, Late Night. Drag the band handles for a custom curve.
- **Volume Boost**: 0 to +12 dB, followed by a peak limiter so loud parts don't crackle.
- **3D Sound**: places left and right channels around you with Apple's HRTF renderer; **Stage Width** and **Room** (reverb) sliders. Best with headphones.
- **Reset** (top-left) returns EQ and boost to flat. All settings are remembered.

---

## 11. Karaoke and AI karaoke

Voice modes (Now Playing voice button, or the Sound screen):
- **Original**.
- **Karaoke (Music Only)**: instantly, a filter that cancels centre-panned vocals while keeping bass.
- **Vocals Only**: instantly, a centre-channel band-pass (≈180 Hz–6 kHz).

**AI karaoke** (`Separator.swift`): choose **Make AI Karaoke** (voice menu, track long-press, or Sound screen). Meta's **HTDemucs** model, bundled in the app as a Core ML package and compiled on the phone the first time, splits the song into a vocals track and a music track. It processes ~7.8 s segments with overlap on the CPU, so expect a few minutes per song. Progress shows in the Sound screen; the quick filter plays meanwhile. When done, Karaoke and Vocals Only switch to the real stems, and the song is re-transcribed from the clean vocals (unless it already has database lyrics). Delete the stems from the Sound screen (**Delete Separated Tracks**).

---

## 12. Podcasts and downloads

Online › **Podcasts** (`Online.swift`)
- Search in English or Arabic (Apple's podcast directory; Arabic queries use the Egypt storefront).
- Open a show to see up to 100 recent episodes from its RSS feed.
- Tap the download arrow to save an episode to `Files › Melodia › Podcasts › <Show>`; the show's artwork is saved as `cover.jpg` beside it. Downloaded episodes appear in the library, play offline and get captions like any file.

---

## 13. Download from Link

Library › **+** › **Download from Link** (the clipboard is pre-filled). Accepts:
- Direct audio links (mp3, m4a, wav, ogg, flac…, or a server that reports an audio content type),
- archive.org files and podcast episode URLs,
- **Dropbox** share links (converted to `dl=1`),
- **Google Drive** file links (converted to a direct download).

Files are saved to `Files › Melodia › Downloads` and added to the library. **YouTube and Spotify links are refused** by design: their audio stays inside their own apps.

---

## 14. YouTube and Spotify tabs

**YouTube**: YouTube's mobile site (`m.youtube.com`) in an embedded browser, with back, forward, home, library and reload buttons. Your sign-in is kept between launches. Inline playback and Picture in Picture are allowed by the web view; background play is not supported. Nothing is downloaded and captions are not available for YouTube audio.

**Spotify**: one-time setup:
1. At [developer.spotify.com › Dashboard](https://developer.spotify.com/dashboard) create an app.
2. Add the Redirect URI **`melodia://spotify-callback`** and tick **iOS**.
3. In development mode, add your Spotify account's email under **User Management**.
4. Paste the app's **Client ID** in Online › Spotify and tap **Sign in to Spotify**.

Sign-in uses OAuth with PKCE (no client secret). Requested scopes: `playlist-read-private playlist-read-collaborative user-library-read`. You then see **Liked Songs** and your playlists; tapping a song opens it in the Spotify app (or open.spotify.com). Spotify audio is not played or captioned inside Melodia. **Sign Out** removes the stored refresh token.

---

## 15. Search

Search tab (`Views.swift`): type a title, artist, album, **or words that are sung or spoken in the audio**. Transcript matches show the matching line in quotes; tapping the result plays the track and jumps to that line.

---

## 16. Keep screen on

While Melodia is in the foreground the screen does not auto-lock (handy for reading lyrics). As soon as the app goes to the background, normal auto-lock returns. There is no setting for this.

---

## 17. Settings reference

| Section | Setting | Default |
|---|---|---|
| Live Captions | Transcribe Automatically | On |
| | Language (Auto-detect, English, Arabic, Spanish, German, French) | Auto-detect |
| | Arabic Dialect (Saudi/Gulf, UAE, Kuwait, Qatar) | Saudi/Gulf |
| | Fast Mode (uses internet) | On |
| | Transcribe Everything Now | action |
| Find Lyrics by Heard Words | Genius access token | empty (optional) |
| Translation | Email for MyMemory | empty (optional) |
| Sound | Equalizer, Boost & 3D Sound | opens Sound |
| Artwork | Download Album Art | On |
| | Find Better Artwork Now | action |
| Library | item and transcribed counts, Rescan Now, Re-sort Themes | — |

Per-track actions (long-press any track, or the ⋯ button next to the title in Now Playing): Transcribe Now, Transcribe Again In…, Find Artwork Again, Add/Remove Favorites, Make AI Karaoke, Move to Theme.


## Live Lyrics on the Lock Screen, Dynamic Island and Home Screen (2.12)
- While a song plays, the current and next lyric lines roll on the Lock Screen and in the Dynamic Island. Turn it off in Settings › Live Lyrics.
- Add the **Live Lyrics** widget: touch and hold the Home Screen › + › Melodia. It rolls lines by itself; it needs the App Group, which some sideloading tools may not register.

## Sleep mode (2.12)
Tap the moon in the player: 15–90 minutes, end of song, or **When I fall asleep** (stops after the phone has lain still for 15 minutes). Playback fades out over 30 seconds.

## Related artwork (2.12)
If no real cover is found, Melodia searches Wikimedia Commons for a photo matching words in the song's name and makes it into a cover with the title. Otherwise it draws one.


## What's new in 3.0

### PDF to audio
Library › **+** › **Make Audio from PDF** (or open a PDF from Files › Share › **Melodia**, or the "Make Audio from PDF" shortcut). Pick a style (**Story**: pauses at commas, sentence ends, paragraphs and chapter titles, slight pitch variation, quoted dialogue voiced a little differently; **Plain**: steady reading), a speed, and English/Arabic voices (Preview plays a sample). **Make Audio** reads page by page: text from the PDF's text layer, or on-device text recognition for scanned pages. Repeated headers/footers, page numbers, URLs, citation marks and a trailing References section are skipped. The result is saved under **PDF Audiobooks** in your library (and Files › Melodia › PDF Audiobooks) with the first page as its cover, captions that follow the voice, and chapters from headings. For a more natural voice download a Premium or Enhanced voice in iPhone Settings › Accessibility › Spoken Content › Voices.

### Free Music
Online › **Free Music** searches Internet Archive (public-domain and Creative Commons audio), ccMixter (Creative Commons), Radio Browser (internet radio) and LibriVox (public-domain audiobooks). Everything streams and keeps playing in the background; Archive, ccMixter and LibriVox items can be saved to Files › Melodia › Free Music.

### Siri & Shortcuts
See [SHORTCUTS.md](SHORTCUTS.md) for every action, Siri phrase and `melodia://` link. In the app: Settings › Siri & Shortcuts.

### Song Info, speed and loops
Tap the song title in Now Playing (or ⋯ › Song Info) for album, singer, composer, lyricist and file details. ⋯ › Speed sets 0.5×–2× (pitch kept). Learn This Song loops a section slowly. Settings has crossfade (fade out, then fade in; no overlap) and gapless playback.

### Smart playlists, moods and bookmarks
The Library home shows Most Played, Recently Added, Not Played in 30 Days, Favorites and mood mixes (Calm, Upbeat, Energetic, Worship), analysed on the device. ⋯ › Add Bookmark saves the current moment with a note.

### Lyrics and talks
Long-press a lyric line to share it as a card, ask what it means, repeat it, or adjust timing. Arabic lyrics can show Franco-Arabic underneath. For talks and sermons, ⋯ › Summary, Chapters & Verses gives an automatic summary, chapters and the Bible verses mentioned.

### Sing Along, Voice Notes, Kids Mode, alarm, cleanup
- **Sing Along** listens through the microphone and scores how many words you sang and how close your timing was (not pitch).
- **Voice Notes** (Library › Voice Notes) records, transcribes and translates notes.
- **Kids Mode** (Settings) shows only items you allowed, behind a 4-digit PIN (kept in UserDefaults, so it is a child lock, not security).
- **Alarm** wakes you with a song through a notification (a 29-second clip; Silent and Focus can mute it).
- **Duplicates & Storage** lists duplicate files and what uses space.

### Share with Lyrics
⋯ › Share with Lyrics makes a `.melodia` file (older versions made `.audioscribe` files, which still open) with the audio, synced lyrics, translation and artwork. Opening it on another iPhone with Melodia imports everything.

### Accessibility
Player buttons, the mini player, track rows and tiles have VoiceOver labels; the position bar can be adjusted by swiping up/down (±15 s). Titles, lyrics and translations grow with the Dynamic Type text size.

### Your own videos
Library › **+** › **Import Audio or Video Files** (Files) or **Import Videos from Photos**, or share a video from another app to Melodia. mp4, mov and m4v are supported; videos show a film badge. In Now Playing a video gets an **Audio only / Video** switch:
- **Audio only** (default): the video's sound plays like a song, with background play, Lock Screen controls, EQ, karaoke, lyrics and transcription.
- **Video**: the picture fills the screen with the system controls, at the same moment. Use **Picture in Picture** to keep watching over other apps, or the AirPlay button to show it on an Apple TV or AirPlay TV. **Audio only** (top left) goes back to lyrics. Chromecast is not supported.
Only videos you own and import yourself; Melodia does not download from video sites.

### Narrator voice
Settings › **Narrator Voice** (or **English narrator** on the PDF screen) lists every English (US) voice installed on the iPhone with Male/Female and quality (Default, Enhanced, Premium). Tap ▶︎ to hear a sample, tap a name to choose it, and set speed and pitch. Enhanced and Premium voices sound much more natural; download them in iPhone Settings → Accessibility → Spoken Content → Voices → English (US), then come back.
