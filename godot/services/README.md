# Godot services

`ApiClient`, `AudioService` and `EinkService` are `Node` classes. Instantiate them once and add them to the tree. The live root paths are `/root/ApiClient`, `/root/AudioService` and `/root/EinkService`; `project.godot` is deliberately not wired by this change. In Godot, a **globally named autoload must not have the same name as a `class_name`**. Use a bootstrap that mounts named root children, or register non-singleton autoload entries (the **Enable**/global-variable checkbox off) and look up their root paths. Do not add `ApiClient="*res://services/api_client.gd"` alongside `class_name ApiClient`.

## API client

`get_origin()` / `set_origin(origin)` read or persist the override in `[api] origin` of `user://api.cfg`. An empty override uses `EIGHTBITSLEEP_API_ORIGIN`, `EXPO_PUBLIC_API_ORIGIN`, `EXPO_PUBLIC_API_URL` in order, then `http://85.159.228.60:8080`. Use an **HTTPS** override before entering real credentials: the legacy default is cleartext HTTP. Each call owns an `HTTPRequest` with a timeout and does not follow redirects. Errors are values, not exceptions; no request body or credential is logged.

- `await request_oracle_reply(turns, locale = "")` and `await request_morning_reply(turns, context, locale = "")`: 75 s timeout. Success: `{ok, status, reply, locale}`. Default locale comes from `/root/Locale`; when neither a tag nor the singleton is available, the oracle request omits the field. An explicit tag is normalized with `Locale.resolve_locale`. The server's echoed locale wins.
- `await mifit_login(username, password, region)` / `await mifit_verify_email(challenge_id, code)`: 60 s timeout. Success has `ok: true`, `region`, and either `status: "connected"` plus `session`, or `status: "email_verification_required"` plus `challengeId`. Auth failure, like other request failures, has `{ok: false, status: <HTTP code or 0>, error}`. `auto_persist` defaults to `true`: a connection is only reported after the v1 record is written to `SecureStore.MIFIT_SESSION_KEY` and metadata is updated in `MifitState`. Set it to `false` for an in-memory login only.
- `load_mifit_session()` returns the validated v1 record or `null`. `disconnect_mifit()` clears its secure slot and public metadata, including the cached plan; returns success. Do not log the session or save its fields in game/settings data.
- `await fetch_sleep_plan(locale = "", force_refresh = false)` checks the 24-hour `MifitState` cache first. Success: `{ok: true, cached, plan_data, locale}`. A fetch has a 90 s timeout; `plan_data` holds `fetchedAt`, `status` (`ok`/`no_data`), `lumaMessage` and any returned `plan`/`stats`. No session or HTTP 401 sets `session_expired: true`; forced refresh skips the cache. Failures do not overwrite a valid plan. No public signals.

## Audio

`is_day_theme_time(hour)`, `choose_music_track(asleep, hour)` and `ms_until_next_theme_boundary(time_dict)` are static. The clock dictionary uses local `hour`, `minute`, `second`, and optional `millisecond`. Day runs from 05:00 inclusive to 18:00 exclusive; an active sleep always uses night.

- `is_sound_enabled()`, `set_sound_enabled(enabled)` and signal `sound_enabled_changed(enabled: bool)`. The default is on, stored in `[audio] sound_enabled` in `user://settings.cfg`; other sections are preserved. Muting immediately silences music and effects.
- `play_music(MUSIC_DAY | MUSIC_NIGHT)` fades the outgoing track out over 250 ms, then fades the looping incoming track to 0.5 linear volume over 300 ms. `stop_music()` clears the requested theme. `play_sfx(SFX_CHEST | SFX_DAMAGE | SFX_DEATH | SFX_VICTORY)` uses preloaded players; music resumes only after the last active effect ends. Replaying the same effect restarts it.
- `bind_game_state(game_state)` subscribes to `changed` and schedules the next local music boundary. The service binds `/root/GameState` automatically when mounted and resyncs on application resume. A manual `bind_game_state(null)` detaches the subscription.

## Dot cards

The default destination is the Dot Cloud, **not** the Go API. `set_api_base(url)` overrides it (e.g. for loopback tests). Pushes time out after 8 s and return `false` for unset configuration, failed capture, refusal, timeout or non-2xx. They do not change game state.

- `parse_device_id(input)` is static. `set_config(device_id, api_key)` accepts a raw ID or NFC URL. Only `{deviceId}` is written to `SaveService.base_path/eink.json`; the token is in `SecureStore.DOT_API_KEY`. `get_config()` returns `{deviceId, apiKey}` in memory or `{}`; never print it. `has_config()` / `clear_config()` return booleans.
- Mount `res://ui/eink/EinkCard.tscn` once **after** `/root/EinkService` is available. `EinkCardHost` registers itself, or call `set_capture_providers(card_provider, icon_provider)` explicitly. A provider takes the game dictionary and returns a raw base64 PNG, directly, asynchronously, or via a signal emitting the PNG. Missing/freed providers and expired captures fail closed. The service never loads a scene or UI resource.
- `await push_hero_card(game, config = {})` / `await push_stats_card(game, config = {})`: an empty config uses the stored one. `schedule_push(game)` is the trailing five-second debounce; the game-state listener should call it with `GameState.state.game`. `await customize_widgets(device_id = "", api_key = "")` optionally stores new settings, then sends both cards independently using the current hero or the demo fixture. Returns `{ok, image_ok, text_ok}`. No public signals.
- `await host.render_card_png_base64(game)` / `await host.render_icon_png_base64(game = {})` return a 296×152 or 40×40 opaque, binary-color PNG, or `""` if unavailable. The active locale determines the labels; only the card's private font copies disable antialiasing. Simultaneous card captures cannot overwrite one another. A dummy/headless rendering driver cannot produce an image.

## Verification

From the repository root, with Godot 4.7.2:

```sh
godot --headless --path godot --import
godot --headless --path godot --script res://services/tests/run_services_tests.gd
LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a godot --display-driver x11 --audio-driver Dummy \
  --path godot --script res://services/tests/run_services_tests.gd -- --render
```

The runner isolates save/config/secret writes, generates disposable test values at runtime and posts only to a per-run `127.0.0.1` TCP server. It runs the UI-owned renderer suite in a separate Godot process. `--render` requires a real rendering driver; Xvfb with software GL works without a display or root. For just the visual checks, use `res://ui/eink/tests/run_eink_preview.gd` with the same Xvfb flags. The decoded EN/RU/zh-Hans cards and icon are checked for dimensions and exactly two colors; proofs go to `$HOME/.cache/opencode-scratch/eink_preview/{card_en,card_ru,card_zh_Hans,icon_40}.png`, outside Git.

Desktop checks exercise `SecureStore`'s desktop implementation, not Android Keystore. The integration base's `state/secure_store.gd` expects a `SleepKeystore` singleton, whereas the Android plugin exposes `EightBitSleep.securePut/secureGet/secureErase`. Integrate these in the state/plugin layer; these services deliberately do not bypass `SecureStore` or fall back to plaintext. Real Mi Fitness authentication, Dot device delivery/display, device audio and Android secure storage still require device testing.
