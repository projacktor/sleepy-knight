# EightBitSleep — Godot Android services (stage A)

The plugin contains one `GodotPlugin`, no game state, and no receivers, alarm service, NFC permissions or network client. Call `res://services/android_bridge.gd` from Godot, not the Java singleton. The bridge is a `RefCounted`: keep an instance while listening to its signals. It needs no scene or autoload.

## Build and export

Requirements: Godot **4.7.2.stable** and its Android export templates, Python 3, JDK 21, Android SDK platform 36, build-tools 36.0.0 and NDK 27.1.12297006. Use the Godot editor's Android SDK/JDK settings for export. For Gradle set `ANDROID_HOME` to the SDK (or set `sdk.dir` in ignored `local.properties`); on Linux `~/Android/Sdk` is recognized automatically. The initial build needs network access for the pinned Gradle distribution and Maven dependencies.

From the repository root:

```sh
(cd godot/android_plugin && ./gradlew :plugin:assembleRelease :plugin:testReleaseUnitTest)
godot --headless --path godot --import
mkdir -p godot/build/android
godot --headless --path godot --export-debug 'Android Plugin' "$PWD/godot/build/android/the-sleepy-knight-plugin.apk"
```

The wrapper runs `prepare_android.py`. On a fresh checkout this verifies the official `android_source.zip` by SHA-256, installs it in `godot/android/build/` and writes Godot's `.build_version` marker. If templates are stored elsewhere set `GODOT_ANDROID_SOURCE_ZIP` to that exact zip. The template includes both Godot library AARs, wrapper JAR, instrumented fixtures and generated resources: **none are vendored**. Wrapper launchers/properties are in git; the bootstrap supplies the matching JAR. The template uses the installed build-tools/NDK pins instead of downloading the versions in upstream `config.gradle`; Godot's prebuilt JNI libraries are not recompiled. Plugin bytecode targets Java 17; minimum SDK is 24, target SDK is 36.

`assembleRelease` stages `godot/android/plugins/eightbitsleep-plugin.aar` plus `EightBitSleep.gdap` from this directory. Rebuild before exporting after any Kotlin/resource change. A `.gdap` pointing at a missing AAR is ignored by Godot, so **build the AAR first**. Neither artifact needs to be committed. The [4.7.2 exporter](https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/export/export_plugin.cpp) still uses `.gdap` as a compatibility packaging descriptor for `plugins/EightBitSleep`; it is **not** what makes this a v2 runtime plugin. The AAR's application metadata maps `org.godotengine.plugin.v2.EightBitSleep` to `com.eightbitsleep.plugin.EightBitSleep`. There is no second singleton or editor add-on. Gradle compiles against the release Godot AAR (`compileOnly`), not a second bundled engine. The descriptor declares AndroidX Core for the image provider.

Only **Android Plugin** enables Gradle and this plugin. It installs as `com.eightbitsleep.app.godotplugin`, includes arm64-v8a and x86_64 and starts the normal game. The original two presets and their package names are unchanged. Gradle caches, the installed template, staged libraries, APKs and keystores are not source files.

## Bridge API

GDScript service → native signature (types are Godot types; Kotlin returns `Array<org.godotengine.godot.Dictionary>` for the queue):

| Service | Native singleton | Result |
| --- | --- | --- |
| `get_version()` | `getVersion() -> String` | Plugin version; `""` if absent. |
| `secure_put(key, value)` | `securePut(key: String, value: String) -> bool` | Successful validated, encrypted write. |
| `secure_get(key)` | `secureGet(key: String) -> String` | Decrypted value; `""` if missing, rejected or unreadable. |
| `secure_erase(key)` | `secureErase(key: String) -> bool` | Deletes a slot; a missing permitted slot is already erased. |
| `set_locale(locale)` | `setLocale(locale: String) -> bool` | Commits a canonical ID; invalid input returns false without changing it. |
| `get_locale()` | `getLocale() -> String` | Effective native locale, default `en` off Android. |
| `share_text(title, text)` | `shareText(title: String, text: String) -> bool` | Queues the system chooser for `text/plain`; rejects blank text. |
| `share_image(path, title)` | `shareImage(path: String, title: String) -> bool` | Queues the chooser for a readable PNG/JPEG/WebP in `user://share/`. |
| `get_pending_widget_actions()` | `getPendingWidgetActions() -> Array[Dictionary]` | Drains the queue (see below); `[]` if absent. |

Both layers expose `locale_changed(payload: Dictionary)` and `plugin_event(event_name: String, payload: Dictionary)`. On a committed change they carry `{"locale": "ru"}` (or another canonical ID) and `("locale_changed", {"locale": "ru"})`, respectively. An unchanged/invalid locale emits neither. Godot's actual Java v2 signal API is `GodotPlugin.emitSignal`; it dispatches on the Godot render thread. The GDScript service forwards the signals without touching UI, TranslationServer or game state. Desktop without a plugin logs once per process; writes/shares return `false`, reads use the defaults above, and no signals are synthesized.

`share_image` globalizes Godot paths. Write a rendered image under `user://share/` first, e.g. `user://share/mosaic.png`. The non-exported `FileProvider` exposes only `files/share/`, canonicalizes the path, and grants temporary read access to the selected file via a `content://` URI. No general filesystem or storage permission. A successful share call means “queued on the UI thread”, not “player sent the item”. Missing activity, unreadable input, or device failure is not a game failure.

## Native persistence

- Private, same-process `SharedPreferences`: **`eightbitsleep_native_v1`**. Kotlin providers/services use `NativePreferences` even when Godot is not running. The string key **`locale`** is the single native source; stored IDs are exactly `en`, `ru`, `zh-Hans`. Before the first write, use the device language: Russian → `ru`; `zh-Hans`, `zh-CN`, `zh-SG` → `zh-Hans`; otherwise `en`. An explicit Hant script does not select Simplified Chinese. For the “follow device” setting Godot sends the newly resolved canonical ID. Native code should get strings from `NativePreferences(context).localizedContext()`, not the process-default `Resources`. There are matching English, Russian and Simplified Chinese resources (`values-zh-rCN`).
- **`pending_widget_actions`**: one JSON array in arrival order. Each element has `{action: "sleep" | "wake", atMin: int, tapTimestamp: int64, uniqueId: String}`. `atMin` is **minutes since local noon** in `0..1439`, captured at tap; `tapTimestamp` is Unix **milliseconds**; `uniqueId` is nonempty, unique per tap, stable across retries. Never localize these names/IDs. Future same-process widget writers must synchronize their read/append/commit with `NativePreferences.WIDGET_LOCK`, the same lock as the reader. The drain filters malformed rows and duplicate IDs, removes the preference with a synchronous commit, and returns only after success. Subsequent reads are empty. No taps are generated and no state changes are made in stage A.
- **Crash boundary:** the drain is destructive. It prevents repeated reads of a batch, but cannot make delivery and a separate Godot save atomic. The widget/state follow-up must provide durable handoff/acknowledgment (or a replay journal) and persist consumed IDs alongside game changes for exactly-once application across process death. Use tap time as `now`, not the time of app launch.
- **Secure store**: separate private file `eightbitsleep_sealed_v1`. Android Keystore generates a non-exportable 256-bit AES key with alias `eightbitsleep.aes.v1`. Each write uses provider-generated 96-bit IV, AES-GCM with a 128-bit authentication tag, and the slot name as authenticated associated data. Preferences hold slot names plus Base64(IV || ciphertext || tag), never plaintext values. Backup is disabled for the app; errors (including missing key or failed authentication) return safe defaults without logging keys, values or exception messages. Erase removes that entry, not every user's slot.
- Slot names: 1–128 ASCII letters/digits or `._/-`, starting with a letter/digit. Non-empty values are limited to 65,536 UTF-16 code units. Reserved Mi Fitness namespace allows **only** `8bit-sleep.mifit-session.v1`, with the exact post-login session-record shape from `src/contracts/mifit.ts`. Never pass/store the login request, password, pending challenge, or email code. Credential-like slots and object/array payloads containing credential fields are rejected. Use `dot.api_key` for the Dot token, never game JSON or the widget preferences. Do not put real credentials or sample sessions in source, tests, logs or docs.

## Smoke check

On desktop, `godot --headless --path godot res://scenes/dev/plugin_dev/plugin_dev.tscn` checks all fallback methods and exits. On Android the stock 4.7.2 templates reject scene paths on the command line. Instead, the **opt-in debug-only** template hook applies an Android assets overlay with `override.cfg`; it does not edit `project.godot`, touch the normal main scene, or affect release builds.

```sh
apk="$PWD/godot/build/android/eightbitsleep-smoke.apk"
ORG_GRADLE_PROJECT_eightbitsleepSmoke=true godot --headless --path godot --export-debug 'Android Plugin' "$apk"
# Use only the serial of your own booted API 36 x86_64 AVD.
adb -s "$serial" install -r "$apk"
adb -s "$serial" shell am start -W -n com.eightbitsleep.app.godotplugin/com.godot.game.GodotAppLauncher
adb -s "$serial" logcat -d -s EightBitSleep:I godot:I GodotPluginRegistry:I
apkanalyzer dex packages --defined-only "$apk"
aapt2 dump xmltree --file AndroidManifest.xml "$apk"
```

The probe calls `getVersion`, puts/reads/erases a non-secret marker, drains the widget queue, sets Russian, receives **both** signals, and restores the original effective locale. It prints `Android bridge PASS` on success. Only the dev scene supports an optional chooser check: before a cold launch, put `text` or `image` in the debug app's `files/plugin_dev_share` via `adb ... shell run-as`. The scene consumes it once. No share intent is sent on a normal launch. The host emulator's SwiftShader can render blank; use logcat, not screenshots, to verify the calls.

## Stage A verification

On the host, `:plugin:assembleRelease :plugin:testReleaseUnitTest` finished with `BUILD SUCCESSFUL` (7 tests, 0 failures/errors); the staged AAR was **34,240 bytes**. Both exports completed. The normal arm64/x86_64 debug APK was **215,724,251 bytes** (not a release-size measurement). `aapt2 dump xmltree` and `apkanalyzer dex packages --defined-only` reported:

```text
android:name="org.godotengine.plugin.v2.EightBitSleep"
android:value="com.eightbitsleep.plugin.EightBitSleep"
C d 22 24 2841  com.eightbitsleep.plugin.EightBitSleep
```

On the API 36 x86_64 AVD, the normal APK logged the plugin initialization and `main.gd: hero animation playing=true`. In the opt-in smoke APK, with two test taps seeded while the app was stopped, logcat showed:

```text
I EightBitSleep: getVersion -> 0.1.0
I godot: [plugin_dev] version=0.1.0 secure round trip=true erased=true
I godot: [plugin_dev] widget taps=2 repeat empty=true
I godot: [plugin_dev] locale_changed locale=ru
I godot: [plugin_dev] plugin_event name=locale_changed locale=ru
I godot: [plugin_dev] Android bridge PASS
```

Text and image probes each opened Android's `ChooserActivityLauncher`; the image chooser had a content URI and read permission, not a `file://` URI. No recipient was selected. Rendering/physical hardware and real user credentials were not acceptance fixtures.

## Later stages (not implemented here)

- **Local notifications:** native localized channels, bedtime −60 min and morning +15 min, rebuild future notifications after a language/window change. No check-in from notification delivery; unavailable/denied permission leaves offline play working.
- **Alarm:** off by default. Show/check the next ring and system access, reschedule time changes and cancel when disabled. Ring on a locked phone with the game closed until manual **Dismiss**. No snooze, no wake check-in, no HP/XP mutation.
- **Launcher widgets:** preserve `SleepStats` (2×2, min 110×110 dp) and `SleepToggle` (2×1, min 110×40 dp). Native `AppWidgetProvider` + `RemoteViews` handle a cold tap, append to the shared queue, and optimistically update widgets. Re-localize on language change. Godot alone restores `pendingBedTime` and applies actions once; do not make Android a second writer of HP/XP.
- **NFC:** user-initiated Quote NDEF reading with a manual fallback. No tag, no hardware, cancellation or network failure must break play. Keep Dot's two direct HTTPS pushes (296×152 B&W + text API) separate from launcher widgets and the Go server.
- **Deep link:** `eightbitsleep://` opens the game; opening a link is not a sleep/wake action. No Mi Fitness credentials in links, logs or preferences. Physical NFC/Dot, real account login, alarm and widget behavior, and native-speaker translation review remain follow-up checks.
