# Siri & Shortcuts in Melodia

Melodia (v3.0+) can be driven from Siri, the Shortcuts app, Back Tap, Action Button, Focus automations and so on, in two ways:

1. **App Intents**: actions that appear in the Shortcuts app under **Melodia**, ten of them with built-in Siri phrases.
2. **URL actions**: `melodia://…` links (the older `audioscribe://…` scheme works too) that you can run with the Shortcuts **Open URL** action. These always work, even when iOS hasn't indexed the App Intents.

All actions open Melodia (`openAppWhenRun`), because playback, the microphone and translation run inside the app.

## Important limits

- **Open the app once first.** iOS only lists an app's intents after it has been launched at least once (and sometimes after a restart of the phone).
- **Builds made without Xcode may not show the intents at all.** The Linux cross-build compiles the intents into the app, but it cannot run Apple's `appintentsmetadataprocessor`, which writes the metadata iOS reads to list them. If Melodia does not appear in the Shortcuts app's app list, use the URL actions below; they do the same thing. An Xcode build includes the metadata.
- iOS allows at most **10 App Shortcuts with Siri phrases** per app. The other intents are still available as actions in the Shortcuts editor.

## App Intents

| Action (Shortcuts app) | Siri phrase | What it does |
|---|---|---|
| Play or Pause | "Play or pause Melodia" / "Pause Melodia" | Toggles playback; starts your favorites if nothing is loaded |
| Next Track | "Next song in Melodia" / "Skip in Melodia" | Next song |
| Play Favorites | "Play favorites in Melodia" | Shuffles your favorites |
| Play Playlist | "Play a playlist in Melodia" | Plays a smart playlist: Favorites, Most Played, Recently Added, Not Played in 30 Days, Recently Played, Voice Notes, PDF Audiobooks, All Songs; optional Shuffle |
| Start Sleep Mode | "Start sleep mode in Melodia" | Plays, then fades out when the phone has been still for 15 minutes |
| Start Sleep Timer | "Start a sleep timer in Melodia" | Stops after N minutes (1–600) with a 30-second fade |
| Translate Current Lyrics | "Translate the lyrics in Melodia" | Translates what's playing (Arabic songs to English, others to Arabic) and opens Now Playing with the translation shown |
| Start Voice Note | "Start a voice note in Melodia" | Opens the Voice Notes studio and starts recording |
| Open Free Music | "Open free music in Melodia" | Opens the Online tab on Free Music |
| Play Song | "Play a song in Melodia" | Asks for a name and plays the closest match in your library |
| Play | – | Resumes playback |
| Pause | – | Pauses |
| Previous Track | – | Previous song (or start of this one) |
| Shuffle All | – | Shuffles the whole library |
| Play Mood Mix | – | Calm, Upbeat, Energetic or Worship |
| Turn Off Sleep Timer | – | Cancels the sleep timer / sleep mode |
| Set Playback Speed | – | 0.5× to 2×, pitch kept |
| Make Audio from PDF | – | Opens the PDF-to-audio screen and the Files picker |
| Sing Along | – | Opens Sing Along for the song that's playing |

When Kids Mode is on, song and shuffle actions only pick tracks allowed in Kids Mode.

## URL actions

In the Shortcuts app: **New Shortcut › Add Action › Open URL**, paste a link, and name the shortcut (Siri runs it by that name). Spaces in values must be written as `%20`.

| URL | Action |
|---|---|
| `melodia://toggle` | Play / pause |
| `melodia://play` | Resume (or shuffle favorites if nothing is loaded) |
| `melodia://pause` | Pause |
| `melodia://next` | Next song |
| `melodia://previous` | Previous song |
| `melodia://play-favorites` | Shuffle favorites |
| `melodia://shuffle` | Shuffle everything |
| `melodia://play?q=Song%20Name` | Play a song by name |
| `melodia://playlist?name=Most%20Played` | Play a smart playlist (`Favorites`, `Most Played`, `Recently Added`, `Not Played Lately`, `Recently Played`, `Voice Notes`, `PDF Audiobooks`, `All`, a mood such as `Calm`, or one of your theme names) |
| `melodia://mood?mood=Calm` | Mood mix |
| `melodia://sleep` | Sleep mode (fade out when you fall asleep) |
| `melodia://sleep?minutes=30` | Sleep timer, 30 minutes |
| `melodia://sleep?mode=end` | Stop at the end of this song |
| `melodia://sleep-off` | Turn the sleep timer off |
| `melodia://speed?rate=1.25` | Playback speed |
| `melodia://translate` | Translate the current lyrics |
| `melodia://voice-note` | Start a voice note |
| `melodia://free-music` | Open Free Music |
| `melodia://pdf` | Make audio from a PDF |
| `melodia://sing` | Sing Along |
| `melodia://learn` | Learn This Song (A–B loop, slow) |
| `melodia://now-playing` | Open the Now Playing screen |

The same list is in the app under **Settings › Siri & Shortcuts**, where you can long-press a link to copy it.

## Examples

- **Bedtime:** Personal Automation › Time of Day 22:30 › Open URL `melodia://playlist?name=Calm` then Open URL `melodia://sleep?minutes=45`.
- **Back Tap:** Settings › Accessibility › Touch › Back Tap › Double Tap › choose a shortcut that opens `melodia://toggle`.
- **Quick memo:** a shortcut named "Voice memo" with Open URL `melodia://voice-note`; say "Hey Siri, voice memo".
