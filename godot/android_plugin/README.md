# EightBitSleep — Godot Android services (stage B)

The plugin contains one `GodotPlugin` and no game state. Stage A provides secure storage, locale and sharing; stage B adds native reminders, a lock-screen alarm, two launcher widgets, NFC quote scanning and `eightbitsleep://` deep links. Widget taps, reminders, alarms and deep links are OS-initiated entry points; none mutates HP/XP directly, and Godot remains the single game-state writer. Call `res://services/android_bridge.gd` from Godot, not the Java singleton. The bridge is a `RefCounted`: keep an instance while listening to its signals. It needs no scene or autoload.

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
| `peek_pending_widget_actions()` | `peekPendingWidgetActions() -> Array<Dictionary>` | Non-destructive named read; entries stay queued. `[]` if absent. |
| `get_pending_widget_actions()` | `getPendingWidgetActions() -> Array<Dictionary>` | Stage A alias; now also non-destructive. |
| `ack_widget_actions(ids)` | `ackWidgetActions(idsJson: String) -> bool` | Removes acknowledged IDs and appends them to the consumed ring in one commit. |
| `update_widgets(snapshot_json)` | `updateWidgets(snapshotJson: String) -> bool` | Stores the hero/HP/streak snapshot and re-renders both widgets. |
| `are_notifications_permitted()` | `areNotificationsPermitted() -> bool` | Android 13+ runtime permission and notification enablement. |
| `request_notifications_permission()` | `requestNotificationsPermission() -> bool` | Asks the activity once; result arrives as `plugin_event("notifications_permission", …)`. |
| `sync_notifications(config_json)` | `syncNotifications(configJson: String) -> bool` | Saves the sleep window and schedules both daily reminders. |
| `cancel_notifications()` | `cancelNotifications() -> bool` | Cancels pending reminders and forgets the stored window. |
| `sync_alarm(config_json)` | `syncAlarm(configJson: String) -> bool` | Saves `{enabled, wakeMin}`; disabled cancels. |
| `cancel_alarm()` | `cancelAlarm() -> bool` | Cancels the next ring without touching the game. |
| `get_next_alarm_at_ms()` | `getNextAlarmAtMs() -> Long` | Epoch millis of the scheduled ring; `0` when off. |
| `can_schedule_exact_alarms()` | `canScheduleExactAlarms() -> bool` | Android 12+ `SCHEDULE_EXACT_ALARM` access; always true below. |
| `open_exact_alarm_settings()` | `openExactAlarmSettings() -> bool` | Opens the system exact-alarm screen for this app; unavailable below 12. |
| `is_nfc_supported()` | `isNfcSupported() -> bool` | Hardware/feature presence. |
| `is_nfc_enabled()` | `isNfcEnabled() -> bool` | Hardware present and radio on. |
| `start_nfc_scan()` | `startNfcScan() -> bool` | Enables foreground reader mode for NFC A/B/F/V. |
| `stop_nfc_scan()` | `stopNfcScan() -> bool` | Disables reader mode; safe when not scanning. |
| `consume_pending_deep_link()` | `consumePendingDeepLink() -> String` | Cold-start URI (`""` if none); warm links arrive as a signal. |

Both layers expose `locale_changed(payload: Dictionary)`, `plugin_event(event_name: String, payload: Dictionary)`, `nfc_scanned(payload: Dictionary)` and `deep_link_received(payload: Dictionary)`. Event names are `locale_changed`, `notifications_permission`, `nfc_scanned` and `nfc_error`. On a committed change they carry `{"locale": "ru"}` (or another canonical ID) and `("locale_changed", {"locale": "ru"})`, respectively. An unchanged/invalid locale emits neither. Godot's actual Java v2 signal API is `GodotPlugin.emitSignal`; it dispatches on the Godot render thread. The GDScript service forwards the signals without touching UI, TranslationServer or game state. Desktop without a plugin logs once per process; writes/shares return `false`, reads use the defaults above, and no signals are synthesized.

`share_image` globalizes Godot paths. Write a rendered image under `user://share/` first, e.g. `user://share/mosaic.png`. The non-exported `FileProvider` exposes only `files/share/`, canonicalizes the path, and grants temporary read access to the selected file via a `content://` URI. No general filesystem or storage permission. A successful share call means “queued on the UI thread”, not “player sent the item”. Missing activity, unreadable input, or device failure is not a game failure.

## Native persistence

- Private, same-process `SharedPreferences`: **`eightbitsleep_native_v1`**. Kotlin providers/services use `NativePreferences` even when Godot is not running. The string key **`locale`** is the single native source; stored IDs are exactly `en`, `ru`, `zh-Hans`. Before the first write, use the device language: Russian → `ru`; `zh-Hans`, `zh-CN`, `zh-SG` → `zh-Hans`; otherwise `en`. An explicit Hant script does not select Simplified Chinese. For the “follow device” setting Godot sends the newly resolved canonical ID. Native code should get strings from `NativePreferences(context).localizedContext()`, not the process-default `Resources`. There are matching English, Russian and Simplified Chinese resources (`values-zh-rCN`).
- **`pending_widget_actions`**: one JSON array in arrival order. Each element has `{action: "sleep" | "wake", atMin: int, tapTimestamp: int64, uniqueId: String}`. `atMin` is **minutes since local noon** in `0..1439`, captured at tap; `tapTimestamp` is Unix **milliseconds**; `uniqueId` is nonempty, unique per tap, stable across retries. Never localize these names/IDs. Widget writers synchronize their read/append/commit with `NativePreferences.WIDGET_LOCK`. Reading with `peekPendingWidgetActions` filters malformed rows and already consumed IDs but **does not remove anything**; only `ackWidgetActions(ids)` removes rows, and it does so in the same synchronous commit that appends those IDs to `consumed_widget_ids`. No taps are generated and no HP/XP is changed natively.
- **`consumed_widget_ids`**: a JSON array ring of the last 64 acknowledged IDs. It is the native idempotency guard if a widget row survives a crash after Godot saved but before ack.
- **`widget_snapshot_json`**: `{heroType, heroName, level, hp, maxHp, streak, isSleeping, pendingBedTime, hasHero}`. Godot refreshes it after each state change; a native tap flips `isSleeping` optimistically before Godot confirms. `!hasHero` opens the app instead of queueing a tap.
- **`reminder_config_json`** `{bedMin, wakeMin, lastWakeDateUtc}` and **`alarm_config_json`** `{enabled, wakeMin}`. Alarm defaults to `{enabled:false, wakeMin:1140}` and has no snooze field; **`alarm_enabled`** mirrors the boolean so “off by default” is directly inspectable. **`alarm_next_at_ms`** is the last scheduled trigger for diagnostics. `lastWakeDateUtc` suppresses only that UTC day's morning reminder.
- **`pending_deep_link`**: the one URI captured by `DeepLinkActivity` on a cold start, removed by `consumePendingDeepLink()`.
- **Crash-safe widget boundary:** `WidgetReplay.drain(GameState, bridge)` peeks, applies each row through `GameState.apply_pending_action`, lets the state save `appliedWidgetIds` in `user://game.json`, and only then acknowledges terminal IDs (`applied`, `stale`, `duplicate`, `invalid`). A process death between save and ack replays the row, but the saved journal returns `duplicate`, so no second night turn occurs; the retry then acks it. `save_failed` rows stay queued. Use tap time as `now`, not the time of app launch.
- **Secure store**: separate private file `eightbitsleep_sealed_v1`. Android Keystore generates a non-exportable 256-bit AES key with alias `eightbitsleep.aes.v1`. Each write uses provider-generated 96-bit IV, AES-GCM with a 128-bit authentication tag, and the slot name as authenticated associated data. Preferences hold slot names plus Base64(IV || ciphertext || tag), never plaintext values. Backup is disabled for the app; errors (including missing key or failed authentication) return safe defaults without logging keys, values or exception messages. Erase removes that entry, not every user's slot.
- Slot names: 1–128 ASCII letters/digits or `._/-`, starting with a letter/digit. Non-empty values are limited to 65,536 UTF-16 code units. Reserved Mi Fitness namespace allows **only** `8bit-sleep.mifit-session.v1`, with the exact post-login session-record shape from `src/contracts/mifit.ts`. Never pass/store the login request, password, pending challenge, or email code. Credential-like slots and object/array payloads containing credential fields are rejected. Use `dot.api_key` for the Dot token, never game JSON or the widget preferences. Do not put real credentials or sample sessions in source, tests, logs or docs.

## Stage B native services

### Notifications

Channels `ebs_bedtime` and `ebs_morning` (default importance) plus `ebs_alarm` (high, silent — the ringing service owns sound). Names and copy come from `values`, `values-ru` and `values-zh-rCN` through `NativePreferences(context).localizedContext()`. `syncNotifications(configJson)` cancels the previous pair and schedules a bedtime reminder **60 minutes before `bedMin`** and a morning reminder **15 minutes after `wakeMin`**, both in noon-based minutes and with the same DST-safe wall-clock math as Godot. The morning reminder moves to tomorrow when `lastWakeDateUtc` is already today; a stale date does not skip. Delivery and notification taps never start a turn — the content intent only opens the app. Reminder IDs are 5201/5202; `ReminderReceiver` re-arms both after each delivery and checks permission before posting. `setLocale`, time changes and boot re-sync with the stored config. On Android 13+ `requestNotificationsPermission()` requests `POST_NOTIFICATIONS` from the activity and emits `notifications_permission` with `{"granted": bool}`; denied permission leaves offline play untouched.

### Alarm

Off by default: `syncAlarm("{\"enabled\":false}")` stores `{enabled:false, wakeMin:1140}` and cancels; nothing rings until Godot explicitly enables it. `syncAlarm` with `{enabled:true, wakeMin}` schedules the next wall-clock occurrence of the wake time (strictly after now). Android 12+ uses `setExactAndAllowWhileIdle` only when `canScheduleExactAlarms()` is true; otherwise it catches `SecurityException`/`IllegalArgumentException` and falls back to `setAndAllowWhileIdle` without crashing. `openExactAlarmSettings()` opens the system screen. `AlarmReceiver`, `RescheduleReceiver` (boot, time set, timezone, exact-alarm permission change) and `ReminderReceiver` never mutate game state.

When the alarm fires, `AlarmReceiver` starts `AlarmRingingService` (`foregroundServiceType="mediaPlayback"`) and posts a `CATEGORY_ALARM`/`PRIORITY_MAX` full-screen-intent notification with one **Dismiss** action. The service loops alarm audio on `USAGE_ALARM` (MediaPlayer, Ringtone fallback), runs a `[0, 700, 500]` vibration pattern, and starts `AlarmActivity`, which sets `setShowWhenLocked(true)`, `setTurnScreenOn(true)` and `FLAG_KEEP_SCREEN_ON`. There is **no snooze** anywhere. Dismiss stops the service, notification, sound and vibration; it does **not** write a check-in, append a widget action, or change HP/XP. The activity is non-exported; `AlarmReceiver` is exported so `adb` can exercise the path, but its actions only start/stop the ringing service.

### Widgets

`SleepStatsWidgetProvider` is 2×2 (`minWidth`/`minHeight` 110 dp) and `SleepToggleWidgetProvider` is 2×1 (`minWidth` 110 dp, `minHeight` 40 dp); both use `updatePeriodMillis="0"`, `RemoteViews` and bundled `drawable-nodpi` art scaled with filtering disabled for crisp pixels. `updateWidgets(snapshotJson)` stores the snapshot and re-renders both; `setLocale` re-renders them in the new language. A toggle tap with the app closed locks `WIDGET_LOCK`, reads the snapshot, and:

- without a hero, opens the app;
- otherwise computes `action` (`wake` when sleeping, else `sleep`) and `atMin` from the device's current local noon-based minute, appends one tap with a UUID, optimistically flips `isSleeping`, and refreshes both widgets. A failed commit leaves the queue untouched and logs instead of pretending success.

Godot later drains the queue with `WidgetReplay.drain` and acknowledges it; see the durable-boundary note above.

### NFC

`NFC` is an optional permission and `<uses-feature android:name="android.hardware.nfc" android:required="false"/>` keeps the APK installable without the radio. `startNfcScan()` enables foreground reader mode for NFC A/B/F/V; the first valid NDEF URI (`U`) or Text (`T`) record stops the reader and emits `nfc_scanned` / `plugin_event("nfc_scanned", {"raw": payload})`. Missing hardware, a disabled radio, no activity or an unreadable tag emits `plugin_event("nfc_error", {"reason": …})` and never crashes. NFC never triggers sleep/wake; the game decides what a quote means.

### Deep links

`eightbitsleep://` is registered on `DeepLinkActivity` (`Theme.NoDisplay`, exported, `VIEW` + `DEFAULT` + `BROWSABLE`). The trampoline validates the scheme, stores the URI for a cold start, launches the game with `SINGLE_TOP | CLEAR_TOP`, and finishes. Warm links are delivered as `deep_link_received({"uri": …})`; cold links are read once with `consumePendingDeepLink()`. Opening a link never starts `sleep_now` or `wake_now` and carries no credentials.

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

The probe runs stage A (`getVersion`, secure put/read/erase, locale switch and **both** locale signals), then stage B: stores the demo Knight snapshot, checks notification permission/request/sync/cancel, keeps the alarm off and checks `getNextAlarmAtMs() == 0`, reports exact-alarm access, checks NFC support/enabled and a start/stop pair, consumes a pending deep link, drains/acknowledges any widget rows through `WidgetReplay.drain`, and asserts the queue is empty afterwards. It restores the original locale and prints `[plugin_dev] Android bridge Stage B PASS deep_link=<uri>` for a deep-link launch or `… Stage B PASS (normal launch)` otherwise; a failed check prints `Stage B FAIL` with the individual booleans. NFC absence is expected on an emulator and only logs `nfc_error`. The dev scene also supports an optional chooser check: before a cold launch, put `text` or `image` in the debug app's `files/plugin_dev_share` via `adb ... shell run-as`. The scene consumes it once; no share intent is sent on a normal launch. The host emulator's SwiftShader can render blank; use logcat, not screenshots, to verify the calls.

## Stage B verification

Host, all on the same working tree:

- `:plugin:assembleRelease :plugin:testReleaseUnitTest` → `BUILD SUCCESSFUL`, **22 tests** (7 stage A + 15 stage B), 0 failures/errors; staged AAR **165,216 bytes**.
- `godot --headless --path godot --import` → clean.
- `run_parity.gd` → **689 cases passed, 0 failed**; `run_state_tests.gd` → **15 cases passed, 0 failed**.
- Desktop `plugin_dev.tscn` → `[plugin_dev] desktop fallback=true`.
- Opt-in smoke APK **221,393,487 bytes** (debug, arm64-v8a + x86_64; not a release-size measurement).
- `aapt2 dump xmltree --file AndroidManifest.xml` shows `SleepStatsWidgetProvider`, `SleepToggleWidgetProvider`, `AlarmActivity`, `AlarmRingingService`, `AlarmReceiver`, `ReminderReceiver`, `RescheduleReceiver`, `DeepLinkActivity`, the `eightbitsleep` scheme, `POST_NOTIFICATIONS`, `SCHEDULE_EXACT_ALARM`, `USE_FULL_SCREEN_INTENT`, and `android.hardware.nfc` with `required=false`.

API 36 x86_64 AVD, smoke APK:

```text
I EightBitSleep: getVersion -> 0.2.0
I godot: [plugin_dev] stage A locale_changed=ru plugin_event=ru pass=true
I godot: [plugin_dev] stage B widgets=true notifications=true/true reminders=true/true
        alarm=true/0/true exact=true nfc=false/false/false/true replay={ peeked: 0, … acked: true }
I godot: [plugin_dev] Android bridge Stage B PASS (normal launch)
I EightBitSleep: plugin_event nfc_error { "reason": "unsupported" }   (emulator has no NFC)
```

- **Widget, Godot force-stopped:** an explicit `WIDGET_TOGGLE` broadcast logged `widget tap queued action=sleep atMin=489`; preferences showed one queue row and `isSleeping:true` (optimistic flip). The next launch drained it: `replay={peeked:1, applied:1, acked:true}`, `pending_widget_actions=[]`, and the ID appeared in `consumed_widget_ids`.
- **Alarm:** with the stored test fixture enabled, boot logged `rescheduling after android.intent.action.BOOT_COMPLETED` and `alarm scheduled exact at=1796491260000` (20:21 local) with `code:ALARM_MANAGER_WHILE_IDLE`. The screen was off (`mWakefulness=Dozing`); the alarm fired at 20:21:00.004, `AlarmRingingService` ran as foreground ID 5301 on `ebs_alarm`, `AlarmActivity` became `topResumedActivity`, and the device woke (`mWakefulness=Awake`). `ALARM_DISMISS` logged `alarm dismissed`; the service, notification and activity were gone, `game.json` SHA-256 was unchanged, and `pending_widget_actions` stayed empty — no check-in, HP/XP or queue mutation.
- **Deep link, cold:** `am start -W -a android.intent.action.VIEW -d "eightbitsleep://morning"` with the app stopped logged `deep link stored for cold start`, booted Godot, and printed `Android bridge Stage B PASS deep_link=eightbitsleep://morning`; a seeded tap was acked (`peeked:1, stale:1, acked:true`) and the queue was empty. **Warm:** a second link logged `deep_link_received uri=eightbitsleep://evening`.

A background FGS start from an ad-hoc `adb` broadcast is denied by Android 12+ (`ForegroundServiceStartNotAllowedException` logged, no crash); the real exact-alarm delivery carries the alarm allowlist and was the path verified above. Emulator rendering, audio output, physical NFC tags and real accounts are not acceptance fixtures.

## Remaining follow-ups

- Physical-device checks: OEM battery managers, real lock-screen/audio behavior, an actual NFC tag and Dot, and native-speaker review of the `ru`/`zh-rCN` copy.
- Launcher-widget visual polish and screenshot checks; the headless emulator uses SwiftShader and can render blank.
- Release-size measurement of the final game APK (the number above is a debug export). No Mi Fitness credentials are used by any of these components.
