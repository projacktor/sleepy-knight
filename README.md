# The Sleepy Knight

Pixel-art sleep tamagotchi. Your hero stays alive only while **you** sleep —
bad nights deal damage, and a perfect week levels you up and opens a loot chest.

## Stack

- **Game:** Godot 4.7, GDScript
- **Android services:** Kotlin plugin (`godot/android_plugin/`)
- **Backend:** Go (`server/`) — AI oracle, morning chat and Mi Fitness
- **Asset pipeline:** Python (`tools/`) with `assets/manifest.data.json`

## Run

Open `godot/project.godot` in Godot, or run:

```sh
godot --path godot
```

Run the headless checks:

```sh
godot --headless --path godot --script res://core/tests/run_parity.gd
godot --headless --path godot --script res://state/tests/run_state_tests.gd
go -C server test ./...
```
