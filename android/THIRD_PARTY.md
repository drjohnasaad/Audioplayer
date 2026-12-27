# Third-party software and services (Android)

AudioScribe for Android's own source code is MIT-licensed (see [LICENSE](LICENSE)). It depends on the libraries below (downloaded by Gradle at build time and packaged into the APK) and calls the listed web services. The iOS app's list is in [../THIRD_PARTY.md](../THIRD_PARTY.md).

## Libraries packaged in the APK

| Library | Version | License |
|---|---|---|
| AndroidX Core KTX, Activity Compose, Lifecycle (runtime, viewmodel-compose) | 1.13.1 / 1.9.0 / 2.7.0 | Apache-2.0 |
| Jetpack Compose (UI, Foundation, Material 3, Material Icons Extended), BOM | 2024.04.01 | Apache-2.0 |
| AndroidX Media3 (ExoPlayer, Session, Common) | 1.3.1 | Apache-2.0 |
| AndroidX Palette KTX | 1.0.0 | Apache-2.0 |
| Coil Compose | 2.6.0 | Apache-2.0 |
| kotlinx-coroutines (android, guava) | 1.8.0 | Apache-2.0 |
| Kotlin standard library | 1.9.23 | Apache-2.0 |
| **Google ML Kit Translate** (`com.google.mlkit:translate`) | 17.0.3 | Closed-source; **Google ML Kit Terms of Service** (<https://developers.google.com/ml-kit/terms>) |
| **Google ML Kit Language ID** (`com.google.mlkit:language-id`) | 17.0.6 | Closed-source; Google ML Kit Terms of Service |

Transitive dependencies (for example Guava, Google Play services components pulled in by ML Kit) keep their own licenses; run `./gradlew :app:dependencies` for the full tree. ML Kit translation models are downloaded from Google at run time.

## Android platform APIs

MediaStore, `MediaMetadataRetriever`, `android.media.audiofx` (Equalizer, BassBoost, Virtualizer, LoudnessEnhancer, Visualizer), `XmlPullParser`.

## Web services the app calls

| Service | Used for | Terms |
|---|---|---|
| **LRCLIB** (<https://lrclib.net>) | Time-synced and plain lyrics; free, no key. Lyrics remain the property of their rights holders. | <https://lrclib.net> |
| **iTunes Search API** (Apple) | Cover lookup, podcast directory search | Apple's iTunes Search API terms |
| **Deezer API** | Covers and artist photos | <https://developers.deezer.com> terms |
| **MyMemory** (Translated) | Fallback machine translation | <https://mymemory.translated.net/doc/usagelimits.php> |
| Podcast RSS feeds / hosts | Episode lists and audio | each publisher's terms |

## Build tools (not shipped)

Gradle 8.7 (Apache-2.0), Android Gradle Plugin 8.3.2 (Apache-2.0), Kotlin Gradle plugin 1.9.23 (Apache-2.0), Android SDK (Android SDK License).

## Trademarks

Android, Google, ML Kit, Apple, iTunes, Deezer, Dropbox, Google Drive, YouTube, Spotify and other names are trademarks of their respective owners. AudioScribe is not affiliated with or endorsed by any of them. See [../DISCLAIMER.md](../DISCLAIMER.md).
