# Third-party software, models and services

AudioScribe's own source code is MIT-licensed (see [LICENSE](LICENSE)). It builds on, bundles, or talks to the components below, which keep their own licenses and terms. This file covers the iOS app at the repository root; the Android app's list is in [android/THIRD_PARTY.md](android/THIRD_PARTY.md).

## Bundled in the app (IPA)

### HTDemucs (Meta AI): AI karaoke model
- Hybrid Transformer Demucs by Meta AI Research, <https://github.com/facebookresearch/demucs>, **MIT License**, Copyright (c) Meta Platforms, Inc. and affiliates.
- Core ML conversion (`HTDemucs_SourceSeparation_F32.mlpackage`) and the DemucsDemo sample whose STFT/iSTFT and model I/O handling `Sources/Separator.swift` follows: **john-rocky/CoreML-Models**, <https://github.com/john-rocky/CoreML-Models> (repository licensed Apache-2.0 per GitHub; model release `demucs-v1`). Check the repository for the model files' terms.
- The model is **not committed** to this repository; it is downloaded at build time (see [docs/BUILDING.md](docs/BUILDING.md)) and included in release IPAs.

### Google ML Kit Translate: on-device translation
- `MLKitTranslate`, `MLKitNaturalLanguage`, `MLKitCommon` (prebuilt, closed-source binaries from Google), used under the **Google ML Kit Terms of Service** (<https://developers.google.com/ml-kit/terms>) and the Google APIs Terms of Service. Translation models are downloaded from Google at run time.
- The ML Kit binaries are **not redistributed in this repository**. Builders fetch them themselves (CocoaPods or `Vendor/MLKit` scripts). Release IPAs that include them are subject to Google's terms.
- Open-source dependencies compiled alongside ML Kit in the Linux build (`Vendor/MLKit/build-deps.sh` → `libmlkdeps.a`, not committed):

| Component | License |
|---|---|
| GoogleUtilities | Apache-2.0 |
| GoogleDataTransport | Apache-2.0 |
| GoogleUtilitiesComponents (firebase-ios-sdk) | Apache-2.0 |
| PromisesObjC (google/promises) | Apache-2.0 |
| GTMSessionFetcher | Apache-2.0 |
| GoogleToolboxForMac | Apache-2.0 |
| nanopb | zlib license |
| SSZipArchive (ZipArchive) | MIT |
| minizip-ng (inside SSZipArchive) | zlib license |

## Apple frameworks

SwiftUI, AVFoundation / AVAudioEngine, MediaPlayer, Speech (`SFSpeechRecognizer`), ShazamKit, Core ML, Accelerate (vDSP), NaturalLanguage, Core Image, WebKit, AuthenticationServices, ActivityKit / WidgetKit, Network, CryptoKit. Used under Apple's SDK license. Speech recognition in Fast Mode and ShazamKit use Apple services.

## Web services the app calls (not bundled)

| Service | Used for | Terms |
|---|---|---|
| **LRCLIB** (<https://lrclib.net>) | Time-synced and plain lyrics. Free, open, no key. Lyrics remain the property of their rights holders. | <https://lrclib.net> |
| **iTunes Search API** (Apple) | Album art lookup, podcast directory search | Apple's iTunes Search API / affiliate terms |
| **Deezer API** | Album art and artist photos | <https://developers.deezer.com> terms |
| **MyMemory** (Translated) | Fallback machine translation | <https://mymemory.translated.net/doc/usagelimits.php> |
| **Genius API** | Optional song search from heard lines (user's own token) | <https://genius.com/developers> |
| **Spotify Web API** | Reading the user's playlists / Liked Songs (user's own Client ID) | Spotify Developer Terms |
| **YouTube** | Embedded mobile website (`m.youtube.com`) only | YouTube Terms of Service |
| **Apple Shazam** (ShazamKit) | Song recognition by audio fingerprint | Apple's terms |

## Build tools (not shipped)

- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (MIT)
- [kabiroberai/swift-toolchain-linux](https://github.com/kabiroberai/swift-toolchain-linux) (Swift / LLVM: Apache-2.0 with Runtime Library Exception)
- [theos/sdks](https://github.com/theos/sdks) (iPhoneOS 16.5 SDK; Apple SDK terms apply)
- [ldid](https://github.com/ProcursusTeam/ldid) (AGPL-3.0; used only as a build tool)
- GitHub Actions: `actions/checkout`, `actions/upload-artifact`, `softprops/action-gh-release`

## Trademarks

Apple, iPhone, Apple Music, CarPlay, AirPlay, Shazam, Google, ML Kit, Android, YouTube, Spotify, Genius, Deezer and other names are trademarks of their respective owners. AudioScribe is not affiliated with or endorsed by any of them. See [DISCLAIMER.md](DISCLAIMER.md).
