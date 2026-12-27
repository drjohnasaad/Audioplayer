# AudioScribe for Android: privacy

**Short version:** no account, no server, no analytics, no ads. Your library, lyrics, translations, favorites and history stay on your phone. Some features contact third-party services; this page lists which, and what is sent.

## Stored on your device only

Covers, lyrics, translations, listening history, resume positions, favorites and settings are saved in the app's private storage and SharedPreferences; downloads go to the app's folder under `Android/data/com.audioscribe.app/files/Music/AudioScribe`. AudioScribe does not upload or sync any of it. Uninstalling the app deletes it. Android's own backup may include app data, as for any app.

## What leaves the device, and when

| Service | When | What is sent |
|---|---|---|
| **LRCLIB** (`lrclib.net`) | Opening a song in Now Playing without cached lyrics (and *Try again*) | Guessed title and artist as search text, with a `User-Agent: AudioScribe/1.0` header. No audio. |
| **Apple iTunes Search API** (`itunes.apple.com`) | Finding a cover; searching podcasts | Artist and title, or your podcast search text. |
| **Deezer API** (`api.deezer.com` and its image CDN) | Finding a cover; fetching a singer photo for the lyrics background | Artist and title / artist name. |
| **Google ML Kit** | First Arabic translation (per language) | Downloads the language model(s) from Google (~30 MB). Language detection and translation then run **on the device**; the lyrics are not sent to Google by AudioScribe. The ML Kit SDK may send its own diagnostics/usage data to Google under Google's ML Kit terms. |
| **MyMemory** (`api.mymemory.translated.net`) | Only if ML Kit translation fails | Each lyric line being translated, the language pair (en→ar), and your email if you entered one. |
| **Podcast hosts** | Opening a show, streaming or downloading an episode | Normal HTTP requests to the show's RSS feed, artwork and audio (some feeds use plain `http://`, which the app allows). |
| **Link downloads** | Download from link | A request to the URL you pasted (Dropbox/Drive links rewritten to direct download). |

No audio is ever uploaded.

## Permissions

- **Music and audio / storage**: read your audio files to list and play them.
- **Notifications**: playback controls notification.
- **Microphone**: only because Android's `Visualizer` API (used for the faint sound wave in the player) requires it. **AudioScribe never records audio** and nothing from the microphone is stored or sent. Deny it or turn off *Sound wave in player*, and everything else still works.
- Internet, foreground service, wake lock, modify audio settings: normal permissions for streaming, background playback and audio effects.

## Your control

- Leave the MyMemory email empty.
- Settings › *Clear artwork cache* / *Clear lyrics cache*; Recently played › clear history.
- Deny the microphone permission or turn off the sound wave.
- Uninstall the app to remove all data.

Each third-party service has its own privacy policy and terms, which apply when the app contacts it.
