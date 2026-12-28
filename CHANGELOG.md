# Changelog (Melodia for iOS)

All versions were released between 26 and 27 December 2026. Versions before 3.0 were named AudioScribe. Builds were cross-compiled on Linux and are largely untested on devices. The Android app has its own changelog in [android/CHANGELOG.md](android/CHANGELOG.md).

## 3.0.6 (build 21) — Dec 28, 2026
- Podcasts: tap an episode to stream it right away (the rest of the show follows as the queue). Before, rows only offered Download and Ask.
- **Podcasts gallery** (Online › Podcasts), Spotify-style like Free Music / Radio: search, then cover-art shelves for *Continue listening*, *New episodes*, *Following*, *Favorites*, *Because you follow …* (For you), and browse shelves *Top podcasts*, *Top in Egypt*, *Arabic · بودكاست عربي*, *Christian & Coptic*, *News*, *Health*, *Kids & Family*, *Education* (Apple's free iTunes Search and top-chart feeds, no keys). Tiles fall back to colored initials. The Islamic-content filter applies (hidden by default).
- **Show page**: big artwork header, **Follow / Following**, **☆ favorite show**, **Newest ↔ Oldest** (remembered per show), **Play from first episode** (oldest first, then each next episode in order). The whole feed is loaded (paged feeds are followed, not just the latest 100) and shown 100 at a time with *Show more*.
- **Follow + New episodes**: followed shows are re-read when Podcasts opens (at most every 15 min) and on pull to refresh; *New episodes* lists their recent episodes with a white dot for ones released since you followed and not played yet (*Mark all seen*). Stored on the iPhone only; no background refresh or push.
- **Bookmarks**: ☆ on every episode row and in Now Playing. **Library › Podcasts** (new segment next to Songs | Downloads | Audiobooks): Continue listening, Favorite shows, Following, Bookmarked episodes (tap to stream, swipe to remove).
- **Continue listening**: each episode's position (streamed or downloaded) is saved every few seconds and on pause / switch; playing it again resumes there. Rows show a progress bar and "23 min left"; near the end (last 30 s or 97 %) it is marked Played. Long-press an episode to mark played / unplayed.
- **All episodes from Now Playing**: ••• › *All Episodes · Previous Episodes* opens the show's full list (same sort and Play from first).
- **Episode transcript as rolling lyrics**: while an episode streams, its published transcript (`<podcast:transcript>`) shows in Live Lyrics and on the mini player, Lock Screen widget and Live Activity: WebVTT / SRT / JSON roll in sync; HTML / plain text is spread over the episode by length (approximate). With no published transcript, **Transcribe · تفريغ** downloads the episode and Melodia's own transcriber writes the words (English or Arabic) as it plays. Downloaded episodes with a timed published transcript use it instead of speech transcription.
- **Similar podcasts**: a shelf on each show page and *Because you follow …* shelves. Candidates come from iTunes Search (same genre, keywords from the title / description, genre chart); they are ranked on the iPhone with NaturalLanguage sentence embeddings plus word overlap. With Apple Intelligence (iOS 26) the on-device model names each group in a few words; otherwise the genre name is used.
- Fix: the widget's Info.plist lost its NSExtension key in the Xcode build, so iOS refused to install 3.0.5's first upload.

## 3.0.5 (build 20) (Dec 28, 2026)
- **Built with Xcode 26 on GitHub Actions** (macOS runner) instead of the Linux cross-compile, so *Ask this episode* and *Talk mode* can use Apple's on-device Foundation Model on Apple Intelligence iPhones (iOS 26+, iPhone 15 Pro or newer). Other iPhones keep the transcript-search fallback.
- The HTDemucs vocal separation model (AI karaoke) is still bundled: CI takes it from the v3.0.4 release IPA (cached, not in git) and copies the .mlpackage into the app, compiled on the phone on first use as before.
- No feature changes otherwise. Unsigned IPA for sideloading; not tested on a device.

## 3.0.4 (build 19) (Dec 27, 2026)
- **Ask this episode**: an Ask button in Now Playing (podcasts, audiobooks, long talks) and on every episode in Online › Podcasts opens a chat sheet: type or tap the mic (on-device speech recognition when the iPhone supports the language), quick chips *Summarize*, *Key points*, *What did they say about…*, answers as bubbles with tappable [mm:ss] times that jump the player (online episodes start streaming there), optional read-aloud with the system voices (Arabic voices for Arabic answers).
- **Talk mode**: a big Talk button for a hands-free back-and-forth: the episode pauses, Melodia listens, answers aloud sentence by sentence while the answer is still being written, then listens a few seconds for a follow-up (the last two questions are kept as context). Say "continue", "resume" or "كمّل" (or stay silent) to go back to the episode; "stop" / "خلاص" ends without resuming. English and Arabic.
- **Transcript sources**: the feed's published transcript (`<podcast:transcript>`, WebVTT / SRT / JSON / HTML / text) is used first and cached; otherwise Melodia's own transcription of the downloaded episode (progress shown, Ask works on the part already transcribed); otherwise the show notes. Answers use the transcript up to the playhead plus the best-matching passages from the whole episode.
- **Answers on the iPhone only, no keys**: with Apple Intelligence (iOS 26, iPhone 15 Pro or newer) the on-device Foundation Model writes the answer (long episodes are summarized part by part). If the model doesn't take Arabic, questions and excerpts are translated with ML Kit and the answer is translated back and spoken in Arabic. **This build was made on Linux with the iOS 16.5 SDK, which has no FoundationModels framework, so the release IPA always uses the fallback**: transcript search showing the closest moments with times and extractive key points, with the notice "Ask needs iPhone 15 Pro or newer with Apple Intelligence". The Foundation Models code compiles only with Xcode 26 (`#if canImport(FoundationModels)`); CI now selects the newest Xcode on the runner.
- **Library › Songs | Downloads | Audiobooks**: a segmented control at the top of Library. *Downloads* lists everything saved inside Melodia (Free Music, podcast episodes, PDF audiobooks, link downloads) with cover, kind, size, total storage used, sort Newest / Name, search, swipe left to delete with Undo (the file waits 6 s in a private folder), swipe right to favorite, Play All / Shuffle. A *Downloads* shelf on the Library home opens it.
- **Audiobooks**: LibriVox (public domain) plus Internet Archive LibriVox recordings / audio_bookspoetry and Arabic audiobooks (كتاب مسموع، كتب صوتية), public-domain / Creative Commons only. English / العربية switch, search, book page with cover, author, description, licence and chapters, **Resume** at the chapter and second you left (saved while it plays), Download Book or single chapters (PD/CC only) into Downloads, Continue listening. Speed and the sleep timer are in Now Playing › •••. Also an *Arabic Audiobooks · كتب صوتية* shelf in Free Music.
- **Offline mode (battery saver)**: Settings toggle and an Online/Offline pill in the Library header, remembered. When on, an app-wide URL protocol fails every http(s) request (lyrics, artwork, radio, podcasts, Free Music, update check, MyMemory), streaming is refused, speech recognition stays on the device, the Online tab shows an "Offline mode is on" banner, the visualizer stops, the player clock ticks slower, and artwork/lyrics lookups are skipped rather than marked "not found". Saved lyrics and cached covers still show. One-time suggestion when the battery is under 20 %.
- **Christian music**: Free Music shelves *Coptic Hymns*, *Arabic Christian Praise · ترانيم* and *Christian & Gospel* (Internet Archive, most downloaded first, junk titles dropped), a ccMixter *Worship* mix, and a *Coptic & Christian Radio* shelf (Radio Browser tags coptic / christian / gospel / worship, Egypt first, then the USA).
- **Licences**: Save Offline is offered only for public-domain and Creative Commons items; everything else is stream-only. Each item shows its licence where the source gives one.
- **Islamic content hidden by default**: the Quran radio shelf and chips are gone, and stations or items whose name or tags mention Quran / Islam (English and Arabic spellings) are filtered from Radio, Featured Egypt, search, Free Music and Audiobooks. Settings › Content › *Show Islamic content* turns them back on.
- Picture in Picture for videos was already on in the Videos tab (AVPlayerViewController); the Videos tab has no YouTube embeds.
- Episode downloaded checkmark is white (no green).

## 3.0.3 (build 18) (Dec 27, 2026)
- **☕ Buy me a coffee**: Settings › About & Community has a "Buy me a coffee" row under the Telegram link ("Melodia is free. If you enjoy it, a coffee keeps it going."), and the one-time community card on Home has a small coffee chip. Both open the PayPal tip link (`Community.coffee`) with `openURL`, so Safari or the PayPal app handles it. White on dark, no new colors.

## 3.0.2 (build 17) (Dec 27, 2026)
- **Free Music gallery**: horizontal shelves of 150 pt rounded cover tiles (title + artist), search across Internet Archive, ccMixter and LibriVox, `FmCollectionView` with big header art, Play / Shuffle and the track list. Archive shelves sorted by downloads.
- **Album art fix**: stream tracks had no `artworkFile`, so `ArtworkView` (mini player, Now Playing) showed the theme placeholder and `StreamArt` used uncached `AsyncImage`. New `RemoteArt` loader (NSCache + Caches/remote-art); `ArtworkView` falls back to the catalog cover for streams; the Lock Screen uses the same cache, or an initials tile. Saved downloads store the catalog cover via `Artwork.setCatalog` (source `catalog`, never replaced by a name search).
- **Radio gallery** (Online › Radio): station tiles with centered logos / initials, heart + long-press favorite, shelves Favorites, Featured Egypt, Egypt (Arabic), USA, Quran, News, Coptic/Christian; chips, search, full lists with swipe favorite.
- **Downloads**: streamed with `URLSession.bytes`, progress ring + percent, cancel, checkmark, Retry; MB counter without Content-Length.
- **Swipes** on song lists and search results (leading favorite, trailing delete with confirmation; Favorites removes the favorite only).
- **Update check** (GitHub latest release, `ios: x.y.z` line) with Update (opens the download page) / Later / Skip this version; Settings › About & Community with Check for Updates and the Telegram community link; one-time community card on Home.

## 3.0.1 (build 16) (Dec 27, 2026)
- **Rolling lyrics fixed (Live Activity + widget).** Cause: in 3.0 the Live Activity was only fed by a throttled Combine pipeline on the player's time, its updates were fire-and-forget tasks that could land out of order, a relaunch ended the running activity, and the widget data was rewritten and every widget timeline reloaded every ~2 s from jitter in the computed song start (with a never-ending timeline). Now a dedicated timer (common run-loop modes, keeps running in the background while audio plays) tracks the synced line; `Activity.update` runs on every line change (max 1/s, serialized, `ActivityContent` with a `staleDate`), the activity starts with the current line and an existing one is re-adopted. The widget snapshot changes only on song, play/pause, speed or seek; `reloadTimelines(ofKind:)` is throttled; the timeline has one entry per upcoming line for the next 2 minutes and then asks again. Settings › Live Lyrics shows if the App Group is missing in a re-signed install, and the last ActivityKit error. `NSSupportsLiveActivities` and `NSSupportsLiveActivitiesFrequentUpdates` are in Info.plist. iOS may still delay Home Screen widget refreshes; the Dynamic Island is the reliable live view.
- **Narrator voices**: Premium › Enhanced › Default ordering, best en-US voice picked automatically ("Best available"), novelty/compact voices (Albert, Bad News, Bells, Boing, Bubbles, Cellos, Good News, Jester, Organ, Superstar, Trinoids, Whisper, Wobble, Zarvox, Fred, Junior, Ralph, Kathy, Eloquence voices) behind *Show all*, a banner with **Open Settings** when only basic voices are installed (Settings → Accessibility → Spoken Content → Voices → English → United States → Ava/Zoe/Evan Premium). Default rate `AVSpeechUtteranceDefaultSpeechRate × 0.95`, sentence by sentence, `postUtteranceDelay` 0.15. The PDF narration no longer uses SSML pitch drift.
- **PDF to audio**: renders into a file instead of failing: per-sentence `AVSpeechSynthesizer.write` into a PCM CAF (each sentence has its own token, so a late "finished" can't cut the next one short; a watchdog prevents hangs), then AAC `.m4a` via `AVAssetExportSession` (kept as CAF if export fails). Progress bar per sentence, Cancel. Saved straight into the Library (3.0 waited for a library scan that was skipped when one was already running, so the track and its transcript often never appeared) with title, author, first-page artwork, chapters, and one synced line per sentence (from the recorded audio lengths). The screen shows the extracted text as a scrollable transcript: following the recording, then highlighting the sentence playing (tap to jump). PDFKit text page by page; Vision OCR (accurate, en-US + Arabic where supported) for pages without text.
- **Radio**: *Egypt (Arabic)* and *USA* sections (Radio Browser `bycountrycodeexact`, by clicks then votes, `hidebroken`, MP3/AAC/HLS only), genre chips (EG: Quran, News, Music, Talk, Christian/Coptic; US: Pop, Country, Jazz, News, Christian), search, favorites (also used by car auto-play), favicons, *Featured Egypt* resolved by name at runtime (Nogoum FM, Nile FM, Radio Masr, Mega FM, Egyptian Quran Radio from Cairo, Radio Hits 88.2, Nagham FM, 9090; only those returned with a working stream are shown). Zeno.fm token URLs use the station URL instead. A *World* tab keeps the old search.
- **Library › Videos**: grid with thumbnails (`AVAssetImageGenerator`), duration, sort (date/name), search, delete (swipe or long-press), tap to play with the Audio only / Video switch.
- **Auto-play in the car**: Settings › Auto-play in the Car (resume last / favorites / a playlist / a radio station); starts on `AVAudioSession.routeChangeNotification` when a `.carAudio` output or a Bluetooth device marked *My car* appears, while the app is running or suspended. New **Play in Car** App Intent (`AudioStartingIntent`, doesn't open the app) and `melodia://car`; in-app help and docs for a "When CarPlay connects → Play in Car" automation. Remote commands (play, pause, toggle, next, previous, scrub) explicitly enabled and ±15 s skip disabled so car controls show next/previous. No CarPlay app UI (entitlement).
- **Name**: everything user-visible says Melodia. Song packages are now `.melodia` (`com.johnsaad.melodia.package`); `.audioscribe` files still open. Spotify redirect URI is now `melodia://spotify-callback` (add it to your Spotify developer app). Widget opens `melodia://nowplaying`. Xcode project/targets/schemes, app bundle (`Melodia.app`), executables and Swift modules renamed to `Melodia` / `MelodiaWidget`; `build-linux.sh`, `package.py`, `Podfile`, CI and docs updated. Unchanged on purpose: bundle IDs, App Group, `audioscribe://` scheme (beside `melodia://`).
- README: screenshots.

Known limits: not tested on a device; Home Screen widget refresh timing is up to iOS; car auto-play can't launch Melodia by itself; Shortcuts made with 3.0's intents may need re-adding after the module rename.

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
