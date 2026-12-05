# Game state and local saves

`GameState` is the single writer. `SaveService`, `SecureStore`, `GameState` and `MifitState` are project autoloads, in that order. Game and Mi Fitness hydration are synchronous and emit `hydrated` once. A screen that starts later should check `GameState.is_hydrated` rather than unconditionally awaiting a signal that may already have fired.

## Screen and service API

Read `GameState.hp`, `xp`, `level`, `hero`, `window`, `history`, `inventory` (artifacts, including duplicates), `cosmetics`, `slots`, `asleep`, `pending_bed_time`, `pending_wake_time`, `pending_chest` and `last_evaluation`. A missing hero/window/evaluation or check-in is `null`; without a hero, level and XP are zero. `GameState.state` exposes the six persisted fields, including `state.game.onboardingDone` and `state.meta`. Containers are recursively read-only. Fetch the current view when notified; an older reference stays a snapshot of that revision, not a mutable handle.

```gdscript
func _ready() -> void:
    if not GameState.is_hydrated:
        await GameState.hydrated
    GameState.changed.connect(_render)
    _render()

func _on_wake_pressed() -> void:
    if GameState.asleep:
        GameState.wake_now()
```

`changed` is the signal to redraw from current state; it also covers check-ins and equipment that have no game event. Services can subscribe to `GameState.state_changed.connect(_on_game_event)` with `func _on_game_event(event: StringName, payload: Dictionary) -> void`. A committed turn emits `NIGHT_EVALUATED` (`outcome`), then `HP_CHANGED` (`hp`), `LEVEL_UP` (`level`) and `DEATH` when applicable. `RESURRECTED` carries `artifact` only for a Phoenix Feather; `WINDOW_CHANGED` has no payload fields. **`CHEST_AWARDED` (`rarity`) fires when the chest is opened**, not when a level makes it available. This is the order and meaning in `src/state/actions.ts`. The latest 100 records (`type`, UTC `at`, optional `payload`) are in `GameState.events`; hydration and demo restore never replay old signals.

| User interaction | Action |
| --- | --- |
| Tutorial Next | Navigate only. Do not call a state action. |
| Confirm first mode | `complete_onboarding(window)` commits the chosen window and its new hero together. Later use `try_change_window(window)` for the weekly change. |
| Sleep / Wake up | `sleep_now()` marks bed; `wake_now()` marks wake and commits one turn. Show the saved `last_evaluation` on the results screen; **do not evaluate in `_ready()`**. |
| Explicit check-ins | `check_in("bed"/"wake", at_min, now_ms)` records only the mark. `evaluate_current_night`, `run_night_turn` and `apply_night_turn` are equivalent **committing** entry points for pending marks. An empty turn returns neutral `MISSED` without changing the store. For a preview, see `../core/README.md`. |
| Open chest | `open_chest()` spends `pending_chest` and returns loot, or `null`. Reopening the scene is not a roll. |
| Inventory / life | `equip(slot, id)`, `unequip(slot)`, `equip_cosmetic(id)`, `use_hourglass(date)`, `use_phoenix_feather()`, `can_resurrect()`, `try_resurrect(success)`, `start_new_hero()` and `reset()`. A new hero is **not** a reset; the core applies the inventory penalty and preserves history. |
| Demo panel | `toggle_demo_mode()`, `run_demo_night("perfect"/"bad"/"death")`, `reset_demo()`. The first demo night captures an in-memory snapshot (`has_demo_snapshot`); restore does not rerun any turns. As in `src/systems/demoMode.ts`, the demo actions themselves use the real store/save. The snapshot does not survive process death. |

All game actions accept an optional final Unix-millisecond timestamp. The default (`-1`) calls `GameState.clock`, a zero-argument `Callable`; the production clock reads system time. `open_chest` and `start_new_hero` take an optional RNG callable **before** the timestamp. Actual check-ins use `SleepTime.now_night_line` (local 12:00 = 0); night records and event timestamps use the UTC date/time of the turn. No network, scene or device plugin participates in the transaction.

## Persistence and recovery

`user://game.json` is private per-app storage on Android. Version 1 is a JSON object with a top-level `schema_version: 1` and the same six TypeScript keys: `game`, `meta`, `pendingBedTime`, `pendingWakeTime`, `pendingChest`, `lastEvaluation`. No event log, demo snapshot, hydration flag or credentials are serialized. The inner camelCase game and meta fields are documented in `../core/README.md`. `meta.lastCheckInAtMs` and `meta.appliedWidgetIds` additionally track native delivery. Widget receipts are not gameplay progress and survive progress/demo resets.

Each state-changing action writes and closes a sibling `game.json.tmp`, then renames it over `game.json`. Only after a successful replacement does the new state become visible and emit signals. On failure the previous state remains current, `save_failed(error)` fires, and a wake returns an empty dictionary (not a successful evaluation). A process killed after sleep therefore restarts asleep; a process killed after a committed wake restarts with the result and no pending marks. A wake already marked via the lower-level `check_in` keeps its recorded time when `wake_now()` finishes it. There is no turn at startup.

Missing, malformed or unsupported-version saves log one line and start clean. `save_schema.gd:migrate` is the version migration boundary: validate and normalize before feeding any JSON to the typed core. This first release does not import RN AsyncStorage.

## Widget delivery (Godot side)

Kotlin stores `{action, atMin, tapTimestamp, uniqueId}` in its queue, not in `game.json`. `action` is `"sleep"` or `"wake"`; `atMin` is the **tap's local minute from noon** (0–1439); `tapTimestamp` is its Unix time in milliseconds, not seconds or delivery time; `uniqueId` is a stable, nonempty **string** per tap. Drain pending actions in tap order after hydration, calling `GameState.apply_pending_action(action, now_ms)` for each. It uses `atMin` for the mark and `tapTimestamp` for the turn, including the UTC history date, event and weekly-charge times. `now_ms` is only the receipt-processing time.

The result includes `status`, `applied`, `processedAtMs`, `uniqueId` for a valid envelope and `evaluation` for an applied wake. Native handling:

- `applied` / `duplicate` / `stale`: acknowledge this ID. Stale includes sleep while asleep, wake while awake, or a tap older than the last accepted check-in. Even a stale ID is recorded so it cannot take effect in a later night.
- `save_failed`: **retain and retry** the same ID. The receipt, marks, history and resulting progress share one atomic save; there is no split write that can double-apply or lose a wake.
- `invalid`: discard/report the malformed envelope; do not retry it unchanged. No state was written.

The ID journal is not capped at the event-log limit: evicting a consumed ID could make an old native delivery effective after a restart. Refresh widgets from `changed` or the returned result, not by issuing a second game command.

## Mi Fitness and secrets

`MifitState` stores link metadata (`connected`, `region`, `savedAt`, `lastError`) and **one** sleep-plan response, its locale, and its cache timestamp in `user://mifit.json`. Call `set_connected(region, now_ms)`, `set_last_error(message)` or `disconnect_meta()`; disconnect also drops the cached plan. `set_sleep_plan(plan, locale, now_ms)` accepts the `CachedSleepPlan` response fields, not the auth request. `get_sleep_plan(locale, now_ms)` returns a read-only response or `null` for a different language, no entry or age **≥ 24 hours**. A new plan replaces the old language. `clear_sleep_plan()` invalidates it explicitly. Pass the normalized UI locale (`en`, `ru`, `zh-Hans`), not a Mi Fitness region. The reference TTL check is in `src/systems/sleepPlan.ts`; locale tagging is new. Pass only user-facing error messages, never auth payloads.

`SecureStore.put(key, value: String) -> bool`, `SecureStore.get(key) -> String or null`, `SecureStore.erase(key) -> bool` are the only session-secret entry points. Use the constants `SecureStore.MIFIT_SESSION_KEY` (serialized `StoredMiFitnessSession` from `src/contracts/mifit.ts`) and `SecureStore.DOT_API_KEY`. Only these two write keys are accepted. Never pass Mi Fitness passwords, email verification codes, or login request bodies. Erase the session key separately on unlink. GDScript resolves `get(key)` for the two keys through the `Object.get` property hook.

**Desktop is obfuscation, not a vault:** `user://session.bin` uses an app-known, device-derived passphrase. It is not protection against someone with local access. Android does **not** fall back to that file: until the plugin is present, `put`/`erase` return `false`, and secret reads return `null`. The future Godot Android plugin v2 singleton `SleepKeystore` must expose `put(key: String, value: String): Boolean`, `get(key: String): String?`, `erase(key: String): Boolean`. Use Android Keystore for a non-exportable encryption key and store only the encrypted values in app-private storage. Never log their contents.

## Headless checks

```sh
godot --headless --path godot --script res://state/tests/run_state_tests.gd
godot --headless --path godot --script res://core/tests/run_parity.gd
```

The state runner uses a unique temporary directory under the OS cache (`~/.cache/opencode-scratch/state-save/` on Linux), injects it into the real autoloads before hydration and removes it on completion. It does not touch the user's saves. The three required scenarios print individually:

- **`kill after sleep: wake once across taps and screen reopen`** — drop the store, hydrate a fresh instance, then wake twice and reopen. The persisted wake-mark recovery path is also exercised.
- **`widget wake while closed: replay, tap time and stale receipt`** — apply a captured wake days later, verify its minute, UTC date, XP and event timestamp, then resend its ID after another reload.
- **`offline night: unavailable HTTP does not block the local result`** — confirm that a real HTTP request fails against a closed local endpoint, finish a night, reload the result and reject another wake.

Other cases cover atomic write failure and retry, nested read-only views, all seven event types and log rollover, item consumption, demo restore, secret separation, locale mismatch and the exact cache-expiry boundary. These are Godot-side tests, not an Android launcher or Keystore hardware test.
