# Building AudioScribe for Android

The project lives in `Audioplayer/android` (this folder). It is a single-module Gradle project (`:app`).

## Toolchain

| Item | Version |
|---|---|
| Gradle (wrapper) | 8.7 |
| Android Gradle Plugin | 8.3.2 |
| Kotlin | 1.9.23 (Compose compiler extension 1.5.11) |
| JDK | 17 |
| compileSdk / targetSdk | 34 |
| minSdk | 26 (Android 8.0) |
| ABIs packaged | `arm64-v8a`, `armeabi-v7a` |

Main libraries: Compose BOM 2024.04.01 (Material 3, icons-extended), AndroidX Media3 1.3.1 (ExoPlayer, Session), Coil 2.6.0, AndroidX Palette 1.0.0, kotlinx-coroutines 1.8.0, Google ML Kit Translate 17.0.3 and Language ID 17.0.6. All are fetched from Google Maven / Maven Central; nothing is vendored.

## Option A: Android Studio

1. Install Android Studio (Hedgehog or newer) with the Android SDK 34 platform and a JDK 17 (the bundled JBR works).
2. **File › Open** and choose the `android/` folder of the repository.
3. Let Studio sync. It creates `local.properties` with your SDK path (`sdk.dir=…`); this file is git-ignored.
4. **Build › Build App Bundle(s) / APK(s) › Build APK(s)**, or run on a connected ARM device.

## Option B: command line

```sh
cd android
# tell Gradle where the SDK is, if ANDROID_HOME / ANDROID_SDK_ROOT isn't set:
echo "sdk.dir=$HOME/Android/Sdk" > local.properties
./gradlew assembleRelease        # or assembleDebug
```

Output:
- `app/build/outputs/apk/release/app-release.apk`
- `app/build/outputs/apk/debug/app-debug.apk`

Install on a connected phone with `adb install -r app/build/outputs/apk/release/app-release.apk`.

`gradle.properties` is tuned for a small build machine (1.25 GB heap, no daemon, one worker, in-process Kotlin compiler). Raise `org.gradle.jvmargs` and `org.gradle.workers.max` on a larger machine if you like.

## Signing

`app/build.gradle.kts` reads an optional **`keystore.properties`** from this folder:

```properties
storeFile=my-release.jks        # path relative to the android/ folder
storePassword=<store password>
keyAlias=<key alias>
keyPassword=<key password>
```

- If the file exists, the `release` build type is signed with that key.
- If it doesn't, **release falls back to the debug signing key** (`~/.android/debug.keystore`). Such an APK installs fine but can't be updated by a properly signed build without uninstalling first.

Create your own keystore once and keep it safe (losing it means you can't ship updates that install over existing copies):

```sh
keytool -genkeypair -v -keystore my-release.jks -alias audioscribe \
  -keyalg RSA -keysize 2048 -validity 10000
```

**Never commit the keystore or `keystore.properties`.** `.gitignore` excludes `*.jks`, `*.keystore` and `keystore.properties`. For CI, write `keystore.properties` and the keystore from encrypted secrets at build time.

## Building on an aarch64 (ARM64) Linux host

Google's SDK `aapt2` and the `aapt2` that AGP downloads from Maven are x86-64 binaries, so resource processing fails on ARM64 Linux. Point AGP at an ARM64 build of `aapt2` (for example one built from AOSP or a community ARM64 build-tools package) **in your user-level Gradle properties**, not in the project:

```properties
# ~/.gradle/gradle.properties
android.aapt2FromMavenOverride=/path/to/arm64/aapt2
```

Keeping it in `~/.gradle/gradle.properties` means the project's own `gradle.properties` stays portable. You may also need ARM64 builds of other SDK tools that run during the build (for example `zipalign`) if Gradle reports them as not executable. Desktop (macOS, Windows, x86-64 Linux) users need none of this.

## Release build settings

- `isMinifyEnabled = false` (no R8 shrinking), so no ProGuard rules are needed.
- Lint does not block release builds (`checkReleaseBuilds = false`, `abortOnError = false`).
- `buildConfig = true` is enabled; `versionName "1.1"`, `versionCode 2`.
- `ndk.abiFilters` limits native libraries (from ML Kit) to `arm64-v8a` and `armeabi-v7a`. Remove the filter to support x86/x86_64 devices or emulators, at the cost of a larger APK.

## Troubleshooting

- **`SDK location not found`**: create `local.properties` with `sdk.dir=…` or set `ANDROID_HOME`.
- **`AAPT2 … Daemon startup failed` / `cannot execute binary file`** on ARM64 Linux: see the aarch64 section above.
- **APK installs but can't update an existing install**: the two APKs are signed with different keys; uninstall the old one or sign both with the same keystore.
- **App doesn't install on an emulator**: the default x86_64 emulator image isn't covered by the ABI filter; use an ARM64 image or remove the filter.
