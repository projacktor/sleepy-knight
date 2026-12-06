# Godot developer tools

## UI bounds and touch-scroll smoke test

`ui_bounds_smoke.gd` proves, for every major screen, in `en`, `ru` and
`zh-Hans`, at 360x640 and at the 360x800 of a 20:9 phone
(`stretch/aspect="expand"` keeps the width and grows the height):

* every visible `Control` lies inside the screen; content of a scroll
  container lies inside that container, so nothing is clipped by its edge;
  every label shows its whole text;
* every `ScrollContainer` is a `TouchScroll`: no visible scrollbar, content no
  wider than the container;
* on Settings, a drag that starts on a plank, on a button inside a drawer, on
  the drawer itself or on a text field scrolls the list and clicks nothing, in
  every event order a device can deliver (mouse only, touch only, touch with an
  emulated mouse, mouse with an emulated touch); a short tap still toggles the
  plank, focuses the login fields and lets the keyboard type into them; the
  wake wheel keeps its own drag; a flick coasts and stops inside the list.

The screen states include every Settings drawer (language, alarm with and
without the exact-alarm prompt, Mi Fit idle / form / error / email code /
connected, e-ink, the reset modal, the demo links), both Home states, all
Onboarding modes, the five Morning outcomes, the chest, death and Soul Tether
stages and every Sleep plan phase.

Two wirings that bounds cannot show are proven against the real screens:

* the Settings navigation planks (Heroes, Sleep journal, Guide) scroll the
  list without opening anything, in every event order, and a tap opens their
  route through the real `SceneRouter`, which swaps Settings out and keeps it
  for Back;
* the Mosaic SHARE word is typeset straight onto the inpainted wooden plaque:
  no flat cover rectangle, the whole plaque is the button, a press sinks the
  word, and a tap saves the share sheet exactly once.

```sh
~/.local/bin/godot --headless --path godot --script res://scenes/dev/ui_bounds_smoke.gd
# one locale at one size, while iterating:
~/.local/bin/godot --headless --path godot --script res://scenes/dev/ui_bounds_smoke.gd -- quick
```

Each run prints one `ui_bounds_smoke: PASS (n checks)` summary and exits 0;
it exits 1 with one `FAIL` line per broken invariant. `SaveService`,
`SecureStore`, the sound settings and the native coordinator are pointed at a
throw-away cache folder.

With Xvfb running (recipe below), the same script renders the Settings screen
with every drawer open in the three locales at both sizes, plus the list
scrolled to the Heroes / Sleep journal / Guide planks
(`settings_nav_rows_<locale>_<W>x<H>.png`):

```sh
DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
  --resolution 360x640 --script res://scenes/dev/ui_bounds_smoke.gd \
  -- capture "$HOME/.cache/opencode-scratch/verify_settings"
```

It writes `settings_<state>_<locale>_<W>x<H>.png` there and fails if a frame is
blank. The PNGs are throw-away proof artifacts and are not committed.

## Full game flow

Run the player smoke against the actual game scenes and router. Use a fresh
data directory per locale to isolate the locale and service preferences.

```sh
godot --headless --path godot --import
python3 godot/i18n/check_catalogs.py

full_flow_data=$(mktemp -d)
for locale in ru en zh-Hans; do
  XDG_DATA_HOME="$full_flow_data/$locale" godot --headless --path godot --max-fps 90 \
    --script res://scenes/dev/full_flow_smoke.gd -- "$locale" || break
done
rm -rf "$full_flow_data"
```

Each run prints one `full_flow_smoke: N checks, 0 failures` summary. The
script uses a separate save directory and a fake clock. A new Godot process
hydrates that save, consumes a cold Settings link, then wakes the hero from
the restored bedtime. The seven-GOOD-night and 700-XP checks use the same
night values as the engine fixtures. The chest uses a seeded roll so the
awarded artifact can be equipped and unequipped. Oracle and morning chat use
local responses, and the shared native bridge receives share, widget,
notification, alarm, and deep-link calls.

With Xvfb running as described below, use the same script with the renderer
enabled. For a virtual display started on `:97`:

```sh
full_flow_data=$(mktemp -d)
for locale in ru en zh-Hans; do
  DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 XDG_DATA_HOME="$full_flow_data/$locale" \
    godot --audio-driver Dummy --path godot --resolution 360x640 --max-fps 90 \
    --script res://scenes/dev/full_flow_smoke.gd -- "$locale" capture || break
done
rm -rf "$full_flow_data"
```

The capture run writes 360×640 PNGs to
`$HOME/.cache/opencode-scratch/full_flow_preview/<locale>/<step>.png`.
Each captured screen is also checked in place through
`ru → en → zh-Hans → ru` for text refresh, visible label lines, button
bounds, and CJK glyph coverage. Headless checks PNG generation and bridge
delivery. The Xvfb run also checks that the share PNG includes rendered art.

## SceneRouter developer tools

Two flat-colour screens (`router_test_a.tscn`, `router_test_b.tscn`) stand in for
real screens. Both implement `setup(params)`, so the smoke test can prove the
router hands params over before the target enters the tree.

### Headless smoke test

```sh
~/.local/bin/godot --headless --path godot --import   # once per worktree
~/.local/bin/godot --headless --path godot --script res://scenes/dev/router_smoke.gd
```

Asserts: `go_to` preloads and swaps; a second `go_to` during the transition is
ignored; params reach the target before `add_child`; `back()` returns to the
previous screen; `dismiss_to()` clears history unless the router is busy or
its destination is missing; a missing route logs an error and stays put; and
every sampled frame has exactly one current scene. Prints
`router_smoke: PASS` and exits 0 on success, exits 1 on any failure.

### Frame-by-frame capture (no empty frame proof)

`router_capture.gd` records one PNG per rendered frame from one idle frame
before the tap through six frames after the reveal, then measures the share of
non-background pixels per frame. The background is sampled from an empty
viewport first, so a frame rendered with no scene would score 0.0 and fail the
run. It writes `frame_NNN.png`, `empty_reference.png`, `strip.png` (all frames
side by side), `shares.txt` and `report.json`.

The capture needs a real renderer, so use a virtual X display. Nothing is opened
on the user's desktop and no sudo is needed: only the missing xvfb package is
downloaded and unpacked into the scratch cache.

```sh
mkdir -p "$HOME/.cache/opencode-scratch/scene-router/xvfb"
cd "$HOME/.cache/opencode-scratch/scene-router/xvfb"
for package in xvfb libxfont2 xauth; do
  dpkg -s "$package" >/dev/null 2>&1 || apt-get download "$package"
done
mkdir -p root
for package in ./*.deb; do
  [ -f "$package" ] && dpkg -x "$package" root
done

LD_LIBRARY_PATH="$PWD/root/usr/lib/x86_64-linux-gnu" \
  root/usr/bin/Xvfb :97 -screen 0 1080x1920x24 -nolisten tcp &
xvfb_pid=$!

cd /path/to/advx2026-project
~/.local/bin/godot --headless --path godot --import
DISPLAY=:97 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
  --resolution 1080x1920 --fixed-fps 60 --script res://scenes/dev/router_capture.gd \
  -- /home/projacktor/Projects/hack/advx26/refs/godot_router

kill "$xvfb_pid"
```

`--fixed-fps 60` makes the capture deterministic and dense: the ~370 ms
transition yields roughly 22 rendered frames between idle frames. Expected
output: a `frame=.. share=..` line per frame and
`router_capture: PASS (no empty frame)`. Every share should stay near 1.0; the
run exits 1 if any frame falls below 0.5, which is what an unpainted frame would
look like. Lower the X display number if `:97` is taken (or the X lock file is
stale), and always kill the Xvfb process afterwards.

Software rendering proves frame ordering and the absence of a blank frame; it
does not measure phone GPU performance.

## Godot Journey emulator proof

This Android-only proof uses the emulator named `advx_journey`. The RN reference emulator
`advx_rn_ref` is a separate device and must not be touched.

```sh
export ANDROID_HOME="$HOME/Android/Sdk"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

avdmanager create avd -n advx_journey -k "system-images;android-36;default;x86_64" -d pixel_7

"$ANDROID_HOME/emulator/emulator" -avd advx_journey -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -no-snapshot

adb devices
adb -s <serial> emu avd name
adb -s <serial> shell getprop sys.boot_completed

~/.local/bin/godot --headless --path godot --import
~/.local/bin/godot --headless --path godot --export-debug "Android Emulator" \
  build/android/the-sleepy-knight-emulator.apk

adb -s <serial> install -r build/android/the-sleepy-knight-emulator.apk
# The exported manifest currently resolves to the generated launcher activity.
adb -s <serial> shell am start -n com.eightbitsleep.app.godotemu/com.godot.game.GodotAppLauncher
sleep 3
adb -s <serial> exec-out screencap -p > /home/projacktor/Projects/hack/advx26/refs/godot_journey/knight-hp5.png

adb -s <serial> emu kill
```

### Host-side visual proof without Android

Use the downloaded Xvfb package in the shared scratch cache to render at a 1080×1920
virtual display. This needs no sudo and does not open a window on the desktop.

```sh
mkdir -p "$HOME/.cache/opencode-scratch/journey/xvfb"
cd "$HOME/.cache/opencode-scratch/journey/xvfb"
for package in xvfb libxfont2 xauth; do
  dpkg -s "$package" >/dev/null 2>&1 || apt-get download "$package"
done
mkdir -p root
for package in ./*.deb; do
  [ -f "$package" ] && dpkg -x "$package" root
done

LD_LIBRARY_PATH="$PWD/root/usr/lib/x86_64-linux-gnu" \
  root/usr/bin/Xvfb :99 -screen 0 1080x1920x24 -nolisten tcp &
xvfb_pid=$!

cd /path/to/advx2026-project
~/.local/bin/godot --headless --path godot --import
DISPLAY=:99 LIBGL_ALWAYS_SOFTWARE=1 ~/.local/bin/godot --path godot \
  --resolution 1080x1920 --script res://scenes/dev/journey_screenshot.gd \
  -- knight 5 /absolute/path/to/refs/godot_journey/knight-hp5.png

kill "$xvfb_pid"
```

The script renders `JourneyStage.tscn` directly. After the hero type, HP and absolute PNG
path, pass an optional elapsed time in milliseconds to freeze both the forest and the walk
cycle. For example, at `--resolution 360x800`, `-- ninja 5 /tmp/ninja.png 47000` shows
the final-to-first tile join. `python3 tools/verify_journey_seams.py --output /tmp/joins`
checks the source pixels and writes a native strip and a 2× ground detail for every join.
This checks layout and software rendering only;
status/navigation bar insets under Android target SDK 36, device GPU compatibility, and
on-device performance still require a real Android device.
