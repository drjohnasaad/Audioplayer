# AudioScribe for iOS: privacy

**Short version:** AudioScribe has no account, no server, no analytics and no ads. Your library, transcripts, translations, favorites and history are stored only on your iPhone. Some features contact third-party services; this page lists exactly which, and what is sent.

## Stored on your device only

Everything the app keeps (track list and metadata, transcripts and lyrics, translations, lyric timing fixes, favorites, recently played, resume positions, artwork, AI karaoke stems, settings) is saved in the app's own sandbox (`Application Support`, `Caches`, `Documents`, `UserDefaults`). Nothing is uploaded or synced by AudioScribe. Deleting the app deletes it all. iOS device backups (iCloud/Finder) may include the app's data, as for any app.

Sensitive settings you enter (Genius token, MyMemory email, Spotify Client ID and the Spotify refresh token) are stored in `UserDefaults` on the device, not in the Keychain.

## What leaves the device, and when

| Service | When | What is sent |
|---|---|---|
| **LRCLIB** (`lrclib.net`) | Looking up lyrics for song-like tracks (automatic unless lyrics are already found) | Guessed track title and artist name (search text), with a `User-Agent: AudioScribe/2.7 (personal iOS app)` header. No audio. |
| **Apple iTunes Search API** (`itunes.apple.com`) | Finding album art (if *Download Album Art* is on); searching podcasts | Guessed artist/title/album or show name, or your podcast search text. |
| **Deezer API** (`api.deezer.com`, Deezer image CDN) | Finding album art; fetching a singer photo for the lyrics background | Guessed artist and title / artist name. |
| **Apple speech recognition** (server) | Transcribing when **Fast Mode** is on (default) and you are online | **Audio** of the track, in ~50-second pieces, sent to Apple under Apple's privacy policy. With Fast Mode off, or offline, recognition runs on the device and no audio leaves it. |
| **Apple ShazamKit** | When a song's name doesn't match any lyrics | Audio **signatures** (fingerprints) computed from three 12-second samples; not the audio itself. |
| **Genius API** (`api.genius.com`) | Only if you entered a Genius token, after speech transcription of a song with no lyrics found | Up to three transcribed lines (≤ 90 characters each) as search text, plus your token. |
| **Google ML Kit** | First translation into Arabic | Downloads the translation model(s) from Google (~30 MB). Translation itself then runs **on the device**; the lyrics are not sent to Google by AudioScribe. ML Kit's SDK may send its own diagnostics/usage data to Google under Google's ML Kit terms. |
| **MyMemory** (`api.mymemory.translated.net`) | Only if ML Kit translation fails | The lyric/transcript lines being translated, the language pair, and your email if you entered one (it raises the free limit). |
| **Podcast hosts** | Viewing a show / downloading an episode | Standard HTTP requests to the show's RSS feed, artwork and audio URLs. |
| **Link downloads** | Download from Link | A request to the URL you pasted (Dropbox/Google Drive links are rewritten to direct-download form). |
| **YouTube** (`m.youtube.com`) | Using the YouTube tab | Whatever YouTube's own website collects; it runs in an embedded browser that keeps its cookies (your sign-in). |
| **Spotify** (`accounts.spotify.com`, `api.spotify.com`) | Using the Spotify tab after you add a Client ID | OAuth sign-in (PKCE), then requests for your playlists and Liked Songs. Tapping a song hands it to the Spotify app. |

No audio is uploaded except to Apple's speech service in Fast Mode. AI karaoke (HTDemucs), theme sorting, keyword extraction, on-device transcription and ML Kit translation all run locally.

## Permissions

- **Media & Apple Music**: read the list of songs in the Music app and play local, DRM-free ones.
- **Speech Recognition**: transcribe audio.
- No microphone, location, contacts, photos or tracking permissions are requested.

## Your control

- Turn off **Fast Mode** to keep transcription fully on the device.
- Turn off **Transcribe Automatically** and **Download Album Art** to avoid automatic lookups.
- Leave the Genius token and MyMemory email empty.
- Sign out of Spotify (removes the stored refresh token); clear YouTube by signing out on the site.
- Delete the app to remove all of its data.

Each third-party service has its own privacy policy and terms, which apply when the app contacts it.

- **Wikimedia Commons** (commons.wikimedia.org): words from a song title are sent to find a related cover photo when no real artwork exists.
