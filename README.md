# The Sleepy Knight

Pixel-art sleep tamagotchi. Your hero stays alive only while **you** sleep —
bad nights deal damage, and a perfect week levels you up and opens a loot chest.

## Stack

- **Game:** Godot 4.7, GDScript
- **Android services:** Kotlin plugin (`godot/android_plugin/`)
- **Backend:** Go (`server/`) — AI oracle, morning chat and Mi Fitness
- **Asset pipeline:** Python (`tools/`) with `assets/manifest.data.json`

## Layout

| Path                  | Contents |
| --------------------- | -------- |
| `godot/`              | The Godot 4 project (scenes, UI, core, state, i18n, branding, audio, Kotlin `android_plugin/`) |
| `godot_assets/`       | Generated art pack, linked into the project as `res://assets/` (`godot/assets`) |
| `assets/`             | Tracked art sources the exporters read: `manifest.data.json`, PixelLab sprites/icons/atmosphere, design drops, Luma paintings, start-screen plaques |
| `tools/godot_export/` | Builds `godot_assets/` from `assets/` (+ `tests/` regression suite) |
| `tools/hero_anim/`    | Hero rig generator (`generate.py`), 1-bit derivation (`derive.py`), portraits (`portraits.py`), per-hero `profiles/` |
| `tools/pixellab_*.py` | `pixellab_gen.py` (PixelLab API CLI) and `pixellab_batch.py` (bulk regeneration) — kept because `hero_anim/derive.py` imports them |
| `tools/import_journey.py`, `tools/manifest_lib.py` | Manifest bookkeeping shared by the exporters |
| `tools/verify_journey_seams.py` | Forest-tile seam checker over the exported pack |
| `tools/ci/`           | `sync_build_config.py` — bakes version/API origin before an Android export |
| `server/`             | Go backend: AI oracle, morning chat, sleep plans, Mi Fitness sync |
| `.github/workflows/`  | `build-app.yml` (Godot Android release APK) and `deploy-server.yml` (Go backend deploy) |

## Run

Open `godot/project.godot` in Godot, or run:

```sh
godot --path godot
```

Headless import and smoke tests:

```sh
godot --headless --path godot --import
godot --headless --path godot --script res://core/tests/run_parity.gd
godot --headless --path godot --script res://state/tests/run_state_tests.gd
```

Asset pipeline:

```sh
python3 tools/godot_export/export_all.py                # full rebuild (needs the git-ignored raw drops)
python3 tools/godot_export/export_all.py --only generic # partial rebuild
python3 tools/godot_export/tests/test_export_all.py     # exporter regression suite
python3 tools/verify_journey_seams.py                   # forest-tile seam check
```

Hero animation rig (see `tools/hero_anim/README.md`):

```sh
python3 tools/hero_anim/generate.py --update-manifest --all
python3 tools/hero_anim/derive.py --all --icon
```

Backend tests:

```sh
go -C server test ./...
```

PixelLab regeneration (optional, needs `PIXELLAB_SECRET` in `.env` — see
`.env.example`): `python3 tools/pixellab_batch.py`.
